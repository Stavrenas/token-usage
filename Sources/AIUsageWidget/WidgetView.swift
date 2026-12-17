import SwiftUI

struct WidgetView: View {
    @ObservedObject var store: UsageStore
    var style: Style

    enum Style {
        case desktop
        case menu
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let snapshot = store.snapshot {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(snapshot.providers.enumerated()), id: \.element.id) { index, provider in
                        if index > 0 {
                            Divider().padding(.vertical, 11)
                        }
                        ProviderBlock(provider: provider)
                    }
                }
                .padding(.top, 14)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking Cursor, Gemini, and Claude…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 28)
            }
            footer
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 312)
        .background { chrome }
        .fixedSize(horizontal: true, vertical: true)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Usage")
                    .font(.system(size: 16, weight: .semibold))
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(store.updatedText(now: context.date))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button {
                store.refresh()
            } label: {
                HStack(spacing: 5) {
                    if store.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text("Refresh")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
            .help("Check Cursor, Gemini, and Claude now")
            .accessibilityLabel("Refresh")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Refreshes every 5 minutes")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            if let message = store.loginItemMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(store.desktopVisible ? "Hide" : "Show") {
                    store.setDesktopVisible(!store.desktopVisible)
                }
                .buttonStyle(.plain)
                .help(store.desktopVisible ? "Hide the desktop widget" : "Show the desktop widget")
                Button(store.keepOnTop ? "Behind windows" : "Above windows") {
                    store.setKeepOnTop(!store.keepOnTop)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                if store.showsLoginItem {
                    Toggle("Login", isOn: Binding(
                        get: { store.openAtLogin },
                        set: { store.setOpenAtLogin($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Open AI Usage when you log in")
                }
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.top, 14)
    }

    @ViewBuilder
    private var chrome: some View {
        if style == .desktop {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                )
        }
    }
}

private struct ProviderBlock: View {
    var provider: ProviderReading

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, 1)
                Text(provider.name)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                if let detail = provider.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if provider.groups.isEmpty, let error = provider.error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(provider.groups) { group in
                    VStack(alignment: .leading, spacing: 7) {
                        if let title = group.title {
                            Text(title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                                .padding(.top, 2)
                        }
                        ForEach(group.limits) { limit in
                            LimitRow(limit: limit)
                        }
                    }
                }
                if let error = provider.error {
                    Text(provider.stale ? "\(error) Showing the last reading." : error)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var accent: Color {
        switch provider.id {
        case "cursor":
            return Color(red: 0.36, green: 0.62, blue: 0.98)
        case "gemini":
            return Color(red: 0.45, green: 0.38, blue: 0.95)
        case "claude":
            return Color(red: 0.86, green: 0.48, blue: 0.32)
        default:
            return .secondary
        }
    }
}

private struct LimitRow: View {
    var limit: LimitReading

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(limit.title)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(valueText)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(limit.usedFraction == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                if let reset = UsageText.reset(at: limit.resetsAt) {
                    Text(reset)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let used = limit.usedFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.08))
                        Capsule()
                            .fill(barColor(used))
                            .frame(width: max(4, geo.size.width * min(1, max(0, used))))
                    }
                }
                .frame(height: 5)
                .help(limit.resetsAt.map { "Resets \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
            }
        }
    }

    private var valueText: String {
        if let used = limit.usedFraction {
            return UsageText.percent(used)
        }
        return limit.unavailableReason ?? "—"
    }

    private func barColor(_ used: Double) -> Color {
        if used >= 0.9 {
            return Color(red: 0.86, green: 0.27, blue: 0.24)
        }
        if used >= 0.75 {
            return Color(red: 0.93, green: 0.58, blue: 0.16)
        }
        return Color(red: 0.18, green: 0.62, blue: 0.40)
    }
}
