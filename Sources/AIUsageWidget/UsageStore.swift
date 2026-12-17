import Foundation
import ServiceManagement

@MainActor
final class UsageStore: ObservableObject {
    static let shared = UsageStore()

    @Published var snapshot: Snapshot?
    @Published var isRefreshing = false
    @Published var desktopVisible = true
    @Published var keepOnTop = true
    @Published var openAtLogin = false
    @Published var loginItemMessage: String?

    var onChange: (() -> Void)?
    let showsLoginItem: Bool

    private var refreshTask: Task<Void, Never>?
    private var refreshAgain = false
    private var timer: DispatchSourceTimer?
    private let cacheURL: URL

    private init() {
        showsLoginItem = Bundle.main.bundleURL.pathExtension == "app"
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AIUsageWidget")
        cacheURL = directory.appendingPathComponent("snapshot.json")
        desktopVisible = UserDefaults.standard.object(forKey: "desktopVisible") as? Bool ?? true
        keepOnTop = UserDefaults.standard.object(forKey: "keepOnTop") as? Bool ?? true
        if showsLoginItem {
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    func start() {
        loadCache()
        refresh()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 300, repeating: 300, leeway: .seconds(15))
        timer.setEventHandler { [weak self] in
            self?.refresh()
        }
        timer.resume()
        self.timer = timer
    }

    func refresh() {
        if refreshTask != nil {
            refreshAgain = true
            return
        }
        refreshTask = Task { [weak self] in
            await self?.performRefresh()
            self?.refreshTask = nil
            if self?.refreshAgain == true {
                self?.refreshAgain = false
                self?.refresh()
            }
        }
    }

    func setDesktopVisible(_ visible: Bool) {
        desktopVisible = visible
        UserDefaults.standard.set(visible, forKey: "desktopVisible")
        onChange?()
    }

    func setKeepOnTop(_ enabled: Bool) {
        keepOnTop = enabled
        UserDefaults.standard.set(enabled, forKey: "keepOnTop")
        onChange?()
    }

    func setOpenAtLogin(_ enabled: Bool) {
        guard showsLoginItem else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemMessage = SMAppService.mainApp.status == .requiresApproval
                ? "Approve AI Usage in System Settings → General → Login Items."
                : nil
        } catch {
            loginItemMessage = "Couldn't change the login item."
        }
        openAtLogin = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
    }

    var compactTitle: String {
        guard let snapshot else { return "Usage" }
        func number(_ id: String) -> String {
            guard let provider = snapshot.providers.first(where: { $0.id == id }) else { return "–" }
            let used = provider.groups.flatMap(\.limits).compactMap(\.usedFraction)
            guard let peak = used.max() else { return "–" }
            return "\(Int((peak * 100).rounded()))"
        }
        return "R\(number("cursor")) G\(number("gemini")) C\(number("claude"))"
    }

    func updatedText(now: Date) -> String {
        UsageText.updated(snapshot?.fetchedAt, now: now)
    }

    private func performRefresh() async {
        isRefreshing = true
        let previous = snapshot
        let fetched = await UsageFetcher.fetchAll()
        let merged = fetched.map { reading in
            merge(new: reading, previous: previous?.providers.first { $0.id == reading.id })
        }
        snapshot = Snapshot(providers: merged, fetchedAt: Date())
        saveCache()
        isRefreshing = false
        onChange?()
    }

    private func merge(new: ProviderReading, previous: ProviderReading?) -> ProviderReading {
        guard let previous, new.error != nil, !previous.groups.isEmpty else { return new }
        var kept = previous
        kept.error = new.error
        kept.stale = true
        return kept
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return
        }
        snapshot = cached
    }

    private func saveCache() {
        guard let snapshot else { return }
        let directory = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
