import Foundation

private enum HTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 25
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: RedirectStopper(), delegateQueue: nil)
    }()

    static func data(for request: URLRequest) async -> (Data, HTTPURLResponse)? {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            return (data, http)
        } catch {
            return nil
        }
    }
}

private final class RedirectStopper: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private func scrub(_ text: String) -> String {
    let lowered = text.lowercased()
    if lowered.contains("eyj") || lowered.contains("bearer") || lowered.contains("token") || lowered.contains("sk-ant") {
        return ""
    }
    let line = text
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .first { !$0.isEmpty } ?? ""
    if line.count > 140 {
        return String(line.prefix(140))
    }
    return line
}

private func percentFraction(_ value: Double) -> Double {
    let fraction = value > 1.5 ? value / 100 : value
    return min(1.5, max(0, fraction))
}

enum UsageFetcher {
    static func fetchAll() async -> [ProviderReading] {
        await withTaskGroup(of: ProviderReading.self) { group in
            group.addTask { await CursorProvider.fetch() }
            group.addTask { await GeminiProvider.fetch() }
            group.addTask { await ClaudeProvider.fetch() }
            var readings: [ProviderReading] = []
            for await reading in group {
                readings.append(reading)
            }
            let order = ["cursor": 0, "gemini": 1, "claude": 2]
            return readings.sorted { (order[$0.id] ?? 9) < (order[$1.id] ?? 9) }
        }
    }
}

enum CursorProvider {
    static func fetch() async -> ProviderReading {
        guard let token = await accessToken() else {
            return .failed(id: "cursor", name: "Cursor", message: "Cursor is not signed in on this Mac.")
        }
        if let expiry = jwtExpiry(token), expiry.timeIntervalSinceNow < 60 {
            return .failed(id: "cursor", name: "Cursor", message: "Cursor session expired. Open Cursor, then refresh.")
        }

        async let usage = post(path: "/aiserver.v1.DashboardService/GetCurrentPeriodUsage", token: token)
        async let plan = post(path: "/aiserver.v1.DashboardService/GetPlanInfo", token: token)
        async let sand = post(path: "/aiserver.v1.DashboardService/GetSandUsageStatus", token: token)
        let usageResult = await usage
        let planResult = await plan
        let sandResult = await sand

        if let body = usageResult.body,
           let reading = interpret(usage: body, plan: planResult.body, sand: sandResult.body) {
            return reading
        }

        if let summary = await usageSummary(token: token),
           let reading = interpret(usage: summary, plan: planResult.body, sand: sandResult.body) {
            return reading
        }

        let status = usageResult.statusCode
        if status == 401 || status == 403 {
            return .failed(id: "cursor", name: "Cursor", message: "Cursor session expired. Open Cursor, then refresh.")
        }
        if status == 429 {
            return .failed(id: "cursor", name: "Cursor", message: "Cursor rate limited the check. It will retry in 5 minutes.")
        }
        if status == 0 {
            return .failed(id: "cursor", name: "Cursor", message: "Couldn't reach Cursor.")
        }
        return .failed(id: "cursor", name: "Cursor", message: "Couldn't read Cursor usage (HTTP \(status)).")
    }

    private static func interpret(
        usage: [String: Any],
        plan: [String: Any]?,
        sand: [String: Any]?
    ) -> ProviderReading? {
        let planUsage = usageDictionary(usage)
        let total = JSONValue.double(planUsage?["totalPercentUsed"])
        let auto = JSONValue.double(planUsage?["autoPercentUsed"])
        let api = JSONValue.double(planUsage?["apiPercentUsed"])
        let included = JSONValue.double(planUsage?["includedSpend"])
        let limit = JSONValue.double(planUsage?["limit"])
        var usedPercent = total
        if usedPercent == nil, let included, let limit, limit > 0 {
            usedPercent = included / limit * 100
        }

        let cycleStart = JSONValue.date(usage["billingCycleStart"])
            ?? JSONValue.date(JSONValue.child(usage, "billingCycle", "start"))
        let cycleEnd = JSONValue.date(usage["billingCycleEnd"])
            ?? JSONValue.date(JSONValue.child(usage, "billingCycle", "end"))

        var label = "Weekly"
        var resets = cycleEnd
        var detailParts: [String] = []

        if let plan {
            let info = (plan["planInfo"] as? [String: Any]) ?? plan
            if let name = JSONValue.string(info["planName"]) ?? JSONValue.string(plan["planName"]) {
                detailParts.append(name.replacingOccurrences(of: "_", with: " "))
            }
            let period = (JSONValue.string(info["includedUsagePeriod"]) ?? JSONValue.string(plan["includedUsagePeriod"]) ?? "").lowercased()
            if period.contains("week") || period == "2" {
                label = "Weekly"
            } else if period.contains("month") {
                label = "Monthly"
            }
            if let planReset = JSONValue.date(info["includedUsageResetsAt"]) ?? JSONValue.date(plan["includedUsageResetsAt"]) {
                resets = planReset
            }
        }

        if let cycleStart, let cycleEnd {
            let days = cycleEnd.timeIntervalSince(cycleStart) / 86_400
            if days >= 6, days <= 8.5 {
                label = "Weekly"
            } else if days >= 27, days <= 32, label != "Weekly" {
                label = "Monthly"
            } else if label == "Weekly", days > 20 {
                label = "Included"
            }
        }

        let unified = (sand?["isUnified"] as? Bool) == true
        let sandPercent = JSONValue.double(sand?["usagePercent"])
        if let sandPercent, usedPercent == nil || unified {
            usedPercent = sandPercent
            if unified {
                label = "Weekly"
            }
            if let sandReset = JSONValue.date(sand?["nextResetTimestampUtc"]) {
                resets = sandReset
            }
        }
        if (sand?["includedLimitZero"] as? Bool) == true, usedPercent == nil {
            return reading(label: label, usedFraction: nil, resets: resets, detail: detailParts, unavailable: "No included allowance")
        }

        guard usedPercent != nil || planUsage != nil || sandPercent != nil else {
            return nil
        }

        if let auto, let api {
            detailParts.append("Auto \(Int(auto.rounded()))% · API \(Int(api.rounded()))%")
        }

        return reading(
            label: label,
            usedFraction: usedPercent.map { min(1.5, max(0, $0 / 100)) },
            resets: resets,
            detail: detailParts,
            unavailable: usedPercent == nil ? "Not reported" : nil
        )
    }

    private static func reading(
        label: String,
        usedFraction: Double?,
        resets: Date?,
        detail: [String],
        unavailable: String?
    ) -> ProviderReading {
        let week = LimitReading(
            id: "cursor-period",
            title: label,
            usedFraction: usedFraction,
            resetsAt: resets,
            unavailableReason: unavailable
        )
        let session = LimitReading(
            id: "cursor-5h",
            title: "5 hours",
            usedFraction: nil,
            resetsAt: nil,
            unavailableReason: "No 5-hour window"
        )
        return ProviderReading(
            id: "cursor",
            name: "Cursor",
            groups: [LimitGroup(id: "cursor-main", title: nil, limits: [session, week])],
            detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
            error: nil,
            stale: false,
            fetchedAt: Date()
        )
    }

    private static func usageDictionary(_ root: [String: Any]) -> [String: Any]? {
        if let plan = root["planUsage"] as? [String: Any] {
            return plan
        }
        if let individual = root["individualUsage"] as? [String: Any] {
            if let plan = individual["plan"] as? [String: Any] {
                return plan
            }
            if let overall = individual["overall"] as? [String: Any] {
                return overall
            }
        }
        return nil
    }

    private static func accessToken() async -> String? {
        let database = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        guard FileManager.default.fileExists(atPath: database.path) else { return nil }
        let uri = database.absoluteString + "?mode=ro"
        let query = "SELECT value FROM ItemTable WHERE key='cursorAuth/accessToken' LIMIT 1;"
        var result = await Shell.run(
            executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
            arguments: ["-cmd", "PRAGMA query_only=ON;", database.path, query],
            timeout: 20
        )
        if result.code != 0 || result.stdout.isEmpty {
            result = await Shell.run(
                executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
                arguments: [uri, query],
                timeout: 20
            )
        }
        guard result.code == 0 else { return nil }
        var token = String(data: result.stdout, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if token.hasPrefix("\""), token.hasSuffix("\""), token.count >= 2 {
            token = String(token.dropFirst().dropLast())
        }
        return token.isEmpty ? nil : token
    }

    private static func post(path: String, token: String) async -> CursorCall {
        guard let url = URL(string: "https://api2.cursor.sh" + path) else {
            return CursorCall(statusCode: 0, body: nil)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        guard let (data, http) = await HTTP.data(for: request) else {
            return CursorCall(statusCode: 0, body: nil)
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let code = JSONValue.string(body?["code"])?.lowercased(), code.contains("unauth") {
            return CursorCall(statusCode: http.statusCode == 200 ? 401 : http.statusCode, body: nil)
        }
        return CursorCall(statusCode: http.statusCode, body: (200..<300).contains(http.statusCode) ? body : nil)
    }

    private static func usageSummary(token: String) async -> [String: Any]? {
        guard let payload = jwtPayload(token),
              let subject = JSONValue.string(payload["sub"]) else {
            return nil
        }
        let userID = subject.split(separator: "|").last.map(String.init) ?? subject
        guard let url = URL(string: "https://cursor.com/api/usage-summary") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("WorkosCursorSessionToken=\(userID)%3A%3A\(token)", forHTTPHeaderField: "Cookie")
        guard let (data, http) = await HTTP.data(for: request), (200..<300).contains(http.statusCode) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

private struct CursorCall {
    var statusCode: Int
    var body: [String: Any]?
}

enum GeminiProvider {
    static func fetch() async -> ProviderReading {
        guard let binary = locate() else {
            return .failed(
                id: "gemini",
                name: "Gemini",
                message: "Antigravity CLI (agy) is not installed. Gemini quotas are read from it."
            )
        }
        let result = await Shell.run(
            executable: binary,
            arguments: ["usage", "--json"],
            timeout: 45,
            environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
        )
        guard result.code == 0,
              let root = (try? JSONSerialization.jsonObject(with: result.stdout)) as? [String: Any] else {
            let hint = scrub(String(data: result.stderr, encoding: .utf8) ?? "")
            return .failed(
                id: "gemini",
                name: "Gemini",
                message: hint.isEmpty ? "Couldn't read Gemini usage." : hint
            )
        }
        let status = JSONValue.string(root["status"]) ?? ""
        guard status.isEmpty || status == "SUCCESS" else {
            return .failed(id: "gemini", name: "Gemini", message: "Gemini usage check returned \(status).")
        }
        guard let groups = JSONValue.child(root, "command", "data", "groups") as? [[String: Any]], !groups.isEmpty else {
            return .failed(id: "gemini", name: "Gemini", message: "Gemini didn't return any quota windows.")
        }

        var parsed: [LimitGroup] = []
        for (index, group) in groups.enumerated() {
            let name = JSONValue.string(group["name"]) ?? "Models"
            var limits: [LimitReading] = []
            let buckets = group["buckets"] as? [[String: Any]] ?? []
            for bucket in buckets {
                let window = (JSONValue.string(bucket["window"]) ?? "").lowercased()
                let title: String
                if window == "5h" || window.contains("5") {
                    title = "5 hours"
                } else if window.contains("week") {
                    title = "Weekly"
                } else {
                    title = JSONValue.string(bucket["name"]) ?? window
                }
                let bucketID = JSONValue.string(bucket["id"]) ?? "\(index)-\(title)"
                if let remaining = JSONValue.double(bucket["remaining_fraction"] ?? bucket["remainingFraction"]) {
                    limits.append(LimitReading(
                        id: bucketID,
                        title: title,
                        usedFraction: min(1.5, max(0, 1 - remaining)),
                        resetsAt: JSONValue.date(bucket["reset_time"] ?? bucket["resetTime"]),
                        unavailableReason: nil
                    ))
                } else {
                    limits.append(LimitReading(
                        id: bucketID,
                        title: title,
                        usedFraction: nil,
                        resetsAt: nil,
                        unavailableReason: "Not reported"
                    ))
                }
            }
            limits.sort { rank($0.title) < rank($1.title) }
            parsed.append(LimitGroup(
                id: "gemini-\(index)",
                title: groups.count > 1 ? geminiGroupTitle(name) : nil,
                limits: limits
            ))
        }

        return ProviderReading(
            id: "gemini",
            name: "Gemini",
            groups: parsed,
            detail: "Antigravity",
            error: nil,
            stale: false,
            fetchedAt: Date()
        )
    }

    private static func geminiGroupTitle(_ name: String) -> String {
        let lowered = name.lowercased()
        if lowered.contains("claude") || lowered.contains("gpt") {
            return "Claude & GPT"
        }
        if lowered.contains("gemini") {
            return "Gemini models"
        }
        return name
    }

    private static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".local/bin/agy"),
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

enum ClaudeProvider {
    static func fetch() async -> ProviderReading {
        switch await session() {
        case let .failed(message):
            return .failed(id: "claude", name: "Claude", message: message)
        case let .ready(session):
            return await usage(session)
        }
    }

    private static func usage(_ session: ClaudeSession) async -> ProviderReading {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            return .failed(id: "claude", name: "Claude", message: "Couldn't read Claude usage.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-code/2.1.331", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, http) = await HTTP.data(for: request) else {
            return .failed(id: "claude", name: "Claude", message: "Couldn't reach Claude.")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            return .failed(id: "claude", name: "Claude", message: "Claude session expired. Open Claude Code, then refresh.")
        }
        if http.statusCode == 429 {
            return .failed(id: "claude", name: "Claude", message: "Claude rate limited the check. It will retry in 5 minutes.")
        }
        guard (200..<300).contains(http.statusCode),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let message = apiMessage(data) ?? "Couldn't read Claude usage (HTTP \(http.statusCode))."
            return .failed(id: "claude", name: "Claude", message: message)
        }

        var limits = [
            window(json, key: "five_hour", id: "claude-5h", title: "5 hours"),
            window(json, key: "seven_day", id: "claude-week", title: "Weekly"),
        ]
        limits.append(contentsOf: extraWindows(json, weekly: limits.last))
        return ProviderReading(
            id: "claude",
            name: "Claude",
            groups: [LimitGroup(id: "claude-main", title: nil, limits: limits)],
            detail: session.plan,
            error: nil,
            stale: false,
            fetchedAt: Date()
        )
    }

    private static func window(_ json: [String: Any], key: String, id: String, title: String) -> LimitReading {
        guard let payload = json[key] as? [String: Any] else {
            return LimitReading(id: id, title: title, usedFraction: nil, resetsAt: nil, unavailableReason: "Not reported")
        }
        guard let utilization = JSONValue.double(payload["utilization"]) else {
            return LimitReading(id: id, title: title, usedFraction: nil, resetsAt: nil, unavailableReason: "Not reported")
        }
        return LimitReading(
            id: id,
            title: title,
            usedFraction: min(1.5, max(0, utilization / 100)),
            resetsAt: JSONValue.date(payload["resets_at"]),
            unavailableReason: nil
        )
    }

    private static func extraWindows(_ json: [String: Any], weekly: LimitReading?) -> [LimitReading] {
        if let limits = json["limits"] as? [[String: Any]], !limits.isEmpty {
            return limits.compactMap { item in
                if duplicatesWeekly(item, weekly: weekly) { return nil }
                let kind = (JSONValue.string(item["kind"]) ?? "").lowercased()
                let group = (JSONValue.string(item["group"]) ?? "").lowercased()
                guard kind.contains("week") || group.contains("week") else { return nil }
                guard let percent = JSONValue.double(item["percent"] ?? item["utilization"]) else { return nil }
                let model = JSONValue.string(
                    JSONValue.child(item, "scope", "model", "display_name")
                        ?? JSONValue.child(item, "scope", "model", "displayName")
                )
                let title = model.map { "\($0) weekly" } ?? "Model weekly"
                let identity = "claude-extra-\(title.lowercased())"
                return LimitReading(
                    id: identity,
                    title: title,
                    usedFraction: percentFraction(percent),
                    resetsAt: JSONValue.date(item["resets_at"] ?? item["resetsAt"]),
                    unavailableReason: nil
                )
            }
        }
        var extras: [LimitReading] = []
        for (key, title) in [("seven_day_sonnet", "Sonnet weekly"), ("seven_day_opus", "Opus weekly")] {
            if let payload = json[key] as? [String: Any], JSONValue.double(payload["utilization"]) != nil {
                let reading = window(json, key: key, id: "claude-\(key)", title: title)
                if !sameWindow(reading, weekly) {
                    extras.append(reading)
                }
            }
        }
        return extras
    }

    private static func duplicatesWeekly(_ item: [String: Any], weekly: LimitReading?) -> Bool {
        guard let weekly, let percent = JSONValue.double(item["percent"] ?? item["utilization"]) else { return false }
        let reading = LimitReading(
            id: "compare",
            title: "Model weekly",
            usedFraction: percentFraction(percent),
            resetsAt: JSONValue.date(item["resets_at"] ?? item["resetsAt"]),
            unavailableReason: nil
        )
        let model = JSONValue.string(
            JSONValue.child(item, "scope", "model", "display_name")
                ?? JSONValue.child(item, "scope", "model", "displayName")
        )
        if model == nil && sameAmount(reading, weekly) {
            return true
        }
        return sameWindow(reading, weekly)
    }

    private static func sameWindow(_ extra: LimitReading, _ weekly: LimitReading?) -> Bool {
        guard let weekly else { return false }
        guard sameAmount(extra, weekly) else { return false }
        switch (extra.resetsAt, weekly.resetsAt) {
        case let (left?, right?):
            return abs(left.timeIntervalSince(right)) < 120
        case (nil, nil):
            return true
        default:
            return false
        }
    }

    private static func sameAmount(_ extra: LimitReading, _ weekly: LimitReading) -> Bool {
        guard let left = extra.usedFraction, let right = weekly.usedFraction else { return false }
        return abs(left - right) < 0.005
    }

    private static func session() async -> ClaudeLogin {
        let result = await Shell.run(
            executable: URL(fileURLWithPath: "/usr/bin/security"),
            arguments: ["find-generic-password", "-s", "Claude Code-credentials", "-w"],
            timeout: 20
        )
        guard result.code == 0 else {
            let stderr = String(data: result.stderr, encoding: .utf8) ?? ""
            if stderr.localizedCaseInsensitiveContains("could not be found") {
                return .failed("Claude Code is not signed in on this Mac.")
            }
            return .failed("Couldn't read the Claude Code sign-in. If macOS asked, allow Keychain access and refresh.")
        }
        let raw = String(data: result.stdout, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let data = raw.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = JSONValue.string(oauth["accessToken"]) else {
            return .failed("Claude Code is not signed in on this Mac.")
        }
        if let expires = JSONValue.double(oauth["expiresAt"]) {
            let expiry = expires > 1_000_000_000_000
                ? Date(timeIntervalSince1970: expires / 1000)
                : Date(timeIntervalSince1970: expires)
            if expiry.timeIntervalSinceNow < 60 {
                return .failed("Claude session expired. Open Claude Code, then refresh.")
            }
        }
        let plan = JSONValue.string(oauth["subscriptionType"]).map { value in
            value.prefix(1).uppercased() + value.dropFirst()
        }
        return .ready(ClaudeSession(token: token, plan: plan))
    }

    private static func apiMessage(_ data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let message = JSONValue.string((root["error"] as? [String: Any])?["message"]) ?? JSONValue.string(root["message"])
        return message.flatMap { scrub($0) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}

private struct ClaudeSession {
    var token: String
    var plan: String?
}

private enum ClaudeLogin {
    case ready(ClaudeSession)
    case failed(String)
}

private func jwtPayload(_ token: String) -> [String: Any]? {
    let parts = token.split(separator: ".")
    guard parts.count >= 2 else { return nil }
    var base64 = parts[1]
        .replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 {
        base64.append("=")
    }
    guard let data = Data(base64Encoded: base64) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

private func jwtExpiry(_ token: String) -> Date? {
    guard let payload = jwtPayload(token) else { return nil }
    return JSONValue.date(payload["exp"])
}

private func rank(_ title: String) -> Int {
    let lowered = title.lowercased()
    if lowered.contains("5") { return 0 }
    if lowered.contains("week") { return 1 }
    return 2
}
