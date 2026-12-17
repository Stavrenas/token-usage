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
                        ProviderBlock(store: store, provider: provider)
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
                Text("Token usage")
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
                    .help("Open Token Usage when you log in")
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
    @ObservedObject var store: UsageStore
    var provider: ProviderReading

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                ProviderIcon(providerID: provider.id)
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
                cursorLogin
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
                cursorLogin
            }
        }
    }

    private var cursorNeedsLogin: Bool {
        guard provider.id == "cursor", let error = provider.error?.lowercased() else { return false }
        return error.contains("expired") || error.contains("not signed in") || error.contains("sign in")
    }

    @ViewBuilder
    private var cursorLogin: some View {
        if cursorNeedsLogin {
            VStack(alignment: .leading, spacing: 8) {
                if let message = store.cursorLoginMessage, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(store.isCursorLoggingIn ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    store.loginToCursor()
                } label: {
                    HStack(spacing: 5) {
                        if store.isCursorLoggingIn {
                            ProgressView().controlSize(.small)
                        }
                        Text(store.isCursorLoggingIn ? "Waiting for login" : "Log in")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .disabled(store.isCursorLoggingIn)
                .help("Sign in to Cursor again")
                .accessibilityLabel("Log in to Cursor")
            }
        }
    }
}

struct StatusBarLabel: View {
    @ObservedObject var store: UsageStore

    private let providerIDs = ["cursor", "gemini", "claude"]

    var body: some View {
        HStack(spacing: 6) {
            Text("Token Usage:")
            ForEach(providerIDs, id: \.self) { providerID in
                HStack(spacing: 3) {
                    ProviderIcon(providerID: providerID, side: 13)
                    Circle()
                        .fill(color(for: providerID))
                        .frame(width: 7, height: 7)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityName(providerID))
            }
        }
        .font(.system(size: 13, weight: .medium))
        .fixedSize(horizontal: true, vertical: true)
    }

    private func color(for providerID: String) -> Color {
        guard let used = peakUsage(providerID) else {
            return Color.primary.opacity(0.28)
        }
        return UsageLevel.color(for: used)
    }

    private func peakUsage(_ providerID: String) -> Double? {
        guard let provider = store.snapshot?.providers.first(where: { $0.id == providerID }) else {
            return nil
        }
        let used = provider.groups.flatMap(\.limits).compactMap(\.usedFraction)
        return used.max()
    }

    private func accessibilityName(_ providerID: String) -> String {
        let name = providerID.prefix(1).uppercased() + providerID.dropFirst()
        guard let used = peakUsage(providerID) else { return "\(name), no reading" }
        return "\(name), \(UsageText.percent(used))"
    }
}

struct ProviderIcon: View {
    var providerID: String
    var side: CGFloat = 16

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.25, style: .continuous)
                .fill(tile)
            mark
        }
        .frame(width: side, height: side)
        .accessibilityLabel(providerID)
    }

    @ViewBuilder
    private var mark: some View {
        switch providerID {
        case "cursor":
            PointerMark()
                .fill(Color.white)
                .frame(width: side * 0.62, height: side * 0.7)
        case "gemini":
            SparkleMark()
                .fill(Color(red: 0.27, green: 0.45, blue: 0.98))
                .frame(width: side * 0.7, height: side * 0.7)
        case "claude":
            ClaudeMark()
                .frame(width: side * 0.75, height: side * 0.75)
        default:
            Circle().fill(Color.secondary).frame(width: 6, height: 6)
        }
    }

    private var tile: Color {
        switch providerID {
        case "cursor":
            return Color(red: 0.12, green: 0.12, blue: 0.13)
        case "gemini":
            return Color(red: 0.90, green: 0.93, blue: 1.0)
        case "claude":
            return Color(red: 0.85, green: 0.47, blue: 0.32)
        default:
            return Color.secondary.opacity(0.2)
        }
    }
}

private struct PointerMark: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.12, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.96))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.40, y: rect.minY + h * 0.70))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.58, y: rect.minY + h))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.76, y: rect.minY + h * 0.90))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.56, y: rect.minY + h * 0.60))
        path.addLine(to: CGPoint(x: rect.minX + w, y: rect.minY + h * 0.60))
        path.closeSubpath()
        return path
    }
}

private struct SparkleMark: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerX = rect.width / 2
        let outerY = rect.height / 2
        let waist = min(outerX, outerY) * 0.16
        var path = Path()
        path.move(to: CGPoint(x: center.x, y: center.y - outerY))
        path.addQuadCurve(
            to: CGPoint(x: center.x + outerX, y: center.y),
            control: CGPoint(x: center.x + waist, y: center.y - waist)
        )
        path.addQuadCurve(
            to: CGPoint(x: center.x, y: center.y + outerY),
            control: CGPoint(x: center.x + waist, y: center.y + waist)
        )
        path.addQuadCurve(
            to: CGPoint(x: center.x - outerX, y: center.y),
            control: CGPoint(x: center.x - waist, y: center.y + waist)
        )
        path.addQuadCurve(
            to: CGPoint(x: center.x, y: center.y - outerY),
            control: CGPoint(x: center.x - waist, y: center.y - waist)
        )
        return path
    }
}

private struct ClaudeMark: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(0..<6, id: \.self) { index in
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(1.4, geo.size.width * 0.16), height: geo.size.height)
                        .rotationEffect(.degrees(Double(index) * 30))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

private enum UsageLevel {
    static func color(for used: Double) -> Color {
        let percent = Int((used * 100).rounded())
        if percent >= 100 {
            return Color(red: 0.86, green: 0.27, blue: 0.24)
        }
        if percent >= 75 {
            return Color(red: 0.92, green: 0.72, blue: 0.16)
        }
        return Color(red: 0.18, green: 0.62, blue: 0.40)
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
                    .foregroundStyle(limit.usedFraction.map { AnyShapeStyle(UsageLevel.color(for: $0)) } ?? AnyShapeStyle(.tertiary))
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
                            .fill(UsageLevel.color(for: used))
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
}
