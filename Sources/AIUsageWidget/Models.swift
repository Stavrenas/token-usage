import Foundation

struct LimitReading: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var usedFraction: Double?
    var resetsAt: Date?
    var unavailableReason: String?
}

struct LimitGroup: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String?
    var limits: [LimitReading]
}

struct ProviderReading: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var groups: [LimitGroup]
    var detail: String?
    var error: String?
    var stale: Bool
    var fetchedAt: Date?

    static func failed(id: String, name: String, message: String) -> ProviderReading {
        ProviderReading(
            id: id,
            name: name,
            groups: [],
            detail: nil,
            error: message,
            stale: false,
            fetchedAt: nil
        )
    }
}

struct Snapshot: Codable, Equatable, Sendable {
    var providers: [ProviderReading]
    var fetchedAt: Date

    func printable() -> String {
        let formatter = ISO8601DateFormatter()
        var lines: [String] = []
        for provider in providers {
            lines.append(provider.stale ? "\(provider.name) (stale)" : provider.name)
            if let detail = provider.detail, !detail.isEmpty {
                lines.append("  \(detail)")
            }
            if let error = provider.error, !error.isEmpty {
                lines.append(provider.groups.isEmpty ? "  error: \(error)" : "  note: \(error)")
            }
            for group in provider.groups {
                if let title = group.title {
                    lines.append("  [\(title)]")
                }
                for limit in group.limits {
                    if let used = limit.usedFraction {
                        let percent = Int((used * 100).rounded())
                        let reset = limit.resetsAt.map { formatter.string(from: $0) } ?? "no reset"
                        lines.append("  \(limit.title): \(percent)% used, resets \(reset)")
                    } else {
                        lines.append("  \(limit.title): \(limit.unavailableReason ?? "unavailable")")
                    }
                }
            }
        }
        lines.append("fetched: \(formatter.string(from: fetchedAt))")
        return lines.joined(separator: "\n")
    }
}

enum UsageText {
    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    static func reset(at date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let remaining = date.timeIntervalSince(now)
        if remaining <= 30 {
            return "resets now"
        }
        if remaining < 3600 {
            return "resets \(Int((remaining / 60).rounded()))m"
        }
        if remaining < 86_400 {
            return "resets \(Int((remaining / 3600).rounded()))h"
        }
        let days = Int((remaining / 86_400).rounded())
        return "resets \(days)d"
    }

    static func updated(_ date: Date?, now: Date) -> String {
        guard let date else { return "Not checked yet" }
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 15 {
            return "Updated just now"
        }
        if elapsed < 60 {
            return "Updated \(Int(elapsed))s ago"
        }
        if elapsed < 3600 {
            return "Updated \(Int(elapsed / 60))m ago"
        }
        return "Updated \(Int(elapsed / 3600))h ago"
    }
}
