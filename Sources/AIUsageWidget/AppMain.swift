import AppKit
import SwiftUI

final class WidgetPanel: NSPanel {
    var isFitting = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct AIUsageWidgetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = UsageStore.shared

    var body: some Scene {
        MenuBarExtra {
            WidgetView(store: store, style: .menu)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "gauge.medium")
                Text(store.compactTitle)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var panel: WidgetPanel?
    private let store = UsageStore.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let bundleID = Bundle.main.bundleIdentifier {
            let duplicates = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !duplicates.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }
        store.onChange = { [weak self] in
            DispatchQueue.main.async {
                self?.applyPanel()
            }
        }
        store.start()
        makePanel()
        DispatchQueue.main.async {
            self.applyPanel()
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel, !panel.isFitting else { return }
        UserDefaults.standard.set(Double(panel.frame.origin.x), forKey: "panelX")
        UserDefaults.standard.set(Double(panel.frame.origin.y), forKey: "panelY")
    }

    private func makePanel() {
        let host = NSHostingView(rootView: WidgetView(store: store, style: .desktop))
        host.sizingOptions = [.preferredContentSize]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        let panel = WidgetPanel(
            contentRect: NSRect(x: 0, y: 0, width: 312, height: 520),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.contentView = host
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        self.panel = panel
    }

    private func applyPanel() {
        guard let panel else { return }
        panel.level = store.keepOnTop
            ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
        guard store.desktopVisible else {
            panel.orderOut(nil)
            return
        }
        fit(panel)
        if !panel.isVisible {
            placeInitially(panel)
            panel.orderFrontRegardless()
        }
    }

    private func fit(_ panel: WidgetPanel) {
        guard let host = panel.contentView as? NSHostingView<WidgetView> else { return }
        let size = host.fittingSize
        guard size.width > 80, size.height > 80 else { return }
        panel.isFitting = true
        var frame = panel.frame
        let top = frame.maxY
        frame.size = size
        frame.origin.y = top - size.height
        panel.setFrame(frame, display: true)
        panel.isFitting = false
    }

    private func placeInitially(_ panel: WidgetPanel) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "panelX") != nil, defaults.object(forKey: "panelY") != nil {
            panel.setFrameOrigin(NSPoint(
                x: defaults.double(forKey: "panelX"),
                y: defaults.double(forKey: "panelY")
            ))
        } else if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: visible.maxX - panel.frame.width - 18,
                y: visible.maxY - panel.frame.height - 18
            ))
        }
        clamp(panel)
    }

    private func clamp(_ panel: WidgetPanel) {
        let screen = panel.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var frame = panel.frame
        if frame.maxX > visible.maxX - 8 {
            frame.origin.x = visible.maxX - frame.width - 8
        }
        if frame.minX < visible.minX + 8 {
            frame.origin.x = visible.minX + 8
        }
        if frame.maxY > visible.maxY - 8 {
            frame.origin.y = visible.maxY - frame.height - 8
        }
        if frame.minY < visible.minY + 8 {
            frame.origin.y = visible.minY + 8
        }
        panel.setFrameOrigin(frame.origin)
    }
}
