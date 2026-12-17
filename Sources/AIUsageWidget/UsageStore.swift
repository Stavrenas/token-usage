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
    @Published var isCursorLoggingIn = false
    @Published var cursorLoginMessage: String?

    var onChange: (() -> Void)?
    let showsLoginItem: Bool

    private var refreshTask: Task<Void, Never>?
    private var refreshAgain = false
    private var refreshWaiters: [CheckedContinuation<Void, Never>] = []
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
            self?.finishRefresh()
        }
    }

    func loginToCursor() {
        guard !isCursorLoggingIn else { return }
        isCursorLoggingIn = true
        cursorLoginMessage = "Renewing the Cursor session…"
        Task {
            let outcome = await Task.detached {
                await CursorAuth.login { message in
                    Task { @MainActor in
                        UsageStore.shared.cursorLoginMessage = message
                    }
                }
            }.value
            switch outcome {
            case .signedIn:
                cursorLoginMessage = "Signed in. Checking usage…"
                await refreshAndWait()
                cursorLoginMessage = nil
            case .failed(let message):
                cursorLoginMessage = message
            }
            isCursorLoggingIn = false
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
                ? "Approve Token Usage in System Settings → General → Login Items."
                : nil
        } catch {
            loginItemMessage = "Couldn't change the login item."
        }
        openAtLogin = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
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

    private func finishRefresh() {
        refreshTask = nil
        if refreshAgain {
            refreshAgain = false
            refresh()
            return
        }
        let waiters = refreshWaiters
        refreshWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func refreshAndWait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            refreshWaiters.append(continuation)
            if refreshTask != nil {
                refreshAgain = true
            } else {
                refresh()
            }
        }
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
