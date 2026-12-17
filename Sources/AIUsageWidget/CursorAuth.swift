import AppKit
import CryptoKit
import Foundation
import Security

enum CursorAuth {
    enum Credential: Sendable {
        case usable(String)
        case expired
        case missing
    }

    enum Outcome: Sendable {
        case signedIn
        case failed(String)
    }

    static let ideClientID = "KbZUR41cY7W6zRSdpSUJ7I7mLYBKOCmB"
    static let cliClientID = "cli"

    static func credential() async -> Credential {
        if let saved = loadSession(), tokenUsable(saved.accessToken) {
            return .usable(saved.accessToken)
        }
        let ide = await readIDE(.access)
        if let ide, tokenUsable(ide) {
            return .usable(ide)
        }
        if loadSession() != nil || ide != nil {
            return .expired
        }
        return .missing
    }

    static func login(progress: @escaping @Sendable (String) -> Void) async -> Outcome {
        progress("Renewing the Cursor session…")
        if let saved = loadSession() {
            let clientType = saved.clientId == ideClientID ? "ide" : "cli"
            switch await refresh(refreshToken: saved.refreshToken, clientId: saved.clientId, clientType: clientType) {
            case let .tokens(accessToken, refreshToken):
                if saved.clientId == ideClientID {
                    guard await storeRenewedIDE(
                        accessToken: accessToken,
                        refreshToken: refreshToken,
                        previousRefresh: saved.refreshToken
                    ) else {
                        return .failed("Couldn't save the Cursor sign-in.")
                    }
                    return .signedIn
                }
                guard saveSession(accessToken: accessToken, refreshToken: refreshToken, clientId: saved.clientId) else {
                    return .failed("Couldn't save the Cursor sign-in.")
                }
                return .signedIn
            case .signedOut, .failed:
                break
            }
        }

        if let existing = await readIDE(.refresh) {
            switch await refresh(refreshToken: existing, clientId: ideClientID, clientType: "ide") {
            case let .tokens(accessToken, refreshToken):
                guard await storeRenewedIDE(
                    accessToken: accessToken,
                    refreshToken: refreshToken,
                    previousRefresh: existing
                ) else {
                    return .failed("Couldn't save the Cursor sign-in.")
                }
                return .signedIn
            case .signedOut, .failed:
                break
            }
        }

        progress("Approve Cursor in the browser…")
        return await browserLogin(progress: progress)
    }

    private struct SavedSession {
        var accessToken: String
        var refreshToken: String
        var clientId: String
    }

    private enum StoredKey {
        case access
        case refresh

        var query: String {
            switch self {
            case .access:
                return "SELECT value FROM ItemTable WHERE key='cursorAuth/accessToken' LIMIT 1;"
            case .refresh:
                return "SELECT value FROM ItemTable WHERE key='cursorAuth/refreshToken' LIMIT 1;"
            }
        }
    }

    private enum RefreshOutcome {
        case tokens(accessToken: String, refreshToken: String)
        case signedOut
        case failed
    }

    private enum PollOutcome {
        case pending
        case tokens(accessToken: String, refreshToken: String)
        case denied
        case unreachable
        case rejected
    }

    private static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    }

    private static var sessionURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AIUsageWidget/cursor-session.json")
    }

    private static func tokenUsable(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        guard let expiry = jwtExpiry(token) else { return true }
        return expiry.timeIntervalSinceNow >= 60
    }

    private static func storeRenewedIDE(accessToken: String, refreshToken: String, previousRefresh: String) async -> Bool {
        let rotated = refreshToken == previousRefresh ? nil : refreshToken
        if await writeIDE(accessToken: accessToken, refreshToken: rotated) {
            try? FileManager.default.removeItem(at: sessionURL)
            return true
        }
        return saveSession(accessToken: accessToken, refreshToken: refreshToken, clientId: ideClientID)
    }

    private static func browserLogin(progress: @escaping @Sendable (String) -> Void) async -> Outcome {
        let verifier = randomVerifier()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        let uuid = UUID().uuidString.lowercased()
        var components = URLComponents(string: "https://cursor.com/loginDeepControl")
        components?.queryItems = [
            URLQueryItem(name: "challenge", value: challenge),
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "mode", value: "login"),
            URLQueryItem(name: "supportsSelectedTeamLogin", value: "true"),
            URLQueryItem(name: "redirectTarget", value: "cli")
        ]
        guard let url = components?.url else {
            return .failed("Couldn't open the Cursor sign-in page.")
        }
        let opened = await MainActor.run {
            NSWorkspace.shared.open(url)
        }
        guard opened else {
            return .failed("Couldn't open the browser for Cursor sign-in.")
        }
        progress("Waiting for login…")

        let deadline = Date().addingTimeInterval(180)
        var failures = 0
        while Date() < deadline {
            switch await poll(uuid: uuid, verifier: verifier) {
            case .pending:
                failures = 0
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            case let .tokens(accessToken, refreshToken):
                guard saveSession(accessToken: accessToken, refreshToken: refreshToken, clientId: cliClientID) else {
                    return .failed("Couldn't save the Cursor sign-in.")
                }
                return .signedIn
            case .denied:
                return .failed("Cursor denied the sign-in.")
            case .unreachable:
                failures += 1
                if failures >= 3 {
                    return .failed("Couldn't reach Cursor. Try again.")
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            case .rejected:
                failures += 1
                if failures >= 3 {
                    return .failed("Cursor didn't finish signing in. Try again.")
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        return .failed("The sign-in timed out. Press Log in and try again.")
    }

    private static func refresh(refreshToken: String, clientId: String, clientType: String) async -> RefreshOutcome {
        if refreshToken.hasPrefix("session_rt_") {
            return .failed
        }
        guard let url = URL(string: "https://api2.cursor.sh/oauth/token"),
              let body = try? JSONSerialization.data(withJSONObject: [
                  "grant_type": "refresh_token",
                  "client_id": clientId,
                  "refresh_token": refreshToken
              ]) else {
            return .failed
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(clientType, forHTTPHeaderField: "x-cursor-client-type")
        guard let (data, http) = await HTTP.data(for: request),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failed
        }
        if (object["shouldLogout"] as? Bool) == true {
            return .signedOut
        }
        guard (200..<300).contains(http.statusCode),
              let accessToken = object["access_token"] as? String,
              !accessToken.isEmpty else {
            return .failed
        }
        let rotated = object["refresh_token"] as? String
        let nextRefresh = (rotated?.isEmpty == false ? rotated : nil) ?? refreshToken
        return .tokens(accessToken: accessToken, refreshToken: nextRefresh)
    }

    private static func poll(uuid: String, verifier: String) async -> PollOutcome {
        guard let url = URL(string: "https://api2.cursor.sh/auth/poll"),
              let body = try? JSONSerialization.data(withJSONObject: [
                  "uuid": uuid,
                  "verifier": verifier
              ]) else {
            return .rejected
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, http) = await HTTP.data(for: request) else {
            return .unreachable
        }
        if http.statusCode == 404 {
            return .pending
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            return .denied
        }
        guard (200..<300).contains(http.statusCode),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .rejected
        }
        let accessToken = (object["accessToken"] as? String) ?? (object["access_token"] as? String)
        let refreshToken = (object["refreshToken"] as? String) ?? (object["refresh_token"] as? String)
        guard let accessToken, !accessToken.isEmpty, let refreshToken, !refreshToken.isEmpty else {
            return .rejected
        }
        return .tokens(accessToken: accessToken, refreshToken: refreshToken)
    }

    private static func readIDE(_ key: StoredKey) async -> String? {
        let database = databaseURL
        guard FileManager.default.fileExists(atPath: database.path) else { return nil }
        var result = await Shell.run(
            executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
            arguments: ["-cmd", "PRAGMA query_only=ON;", database.path, key.query],
            timeout: 20
        )
        if result.code != 0 || result.stdout.isEmpty {
            result = await Shell.run(
                executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
                arguments: [database.absoluteString + "?mode=ro", key.query],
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

    private static func writeIDE(accessToken: String, refreshToken: String?) async -> Bool {
        guard FileManager.default.fileExists(atPath: databaseURL.path),
              let accessSQL = sqlText(accessToken) else {
            return false
        }
        var lines = [
            "PRAGMA busy_timeout=5000;",
            "BEGIN IMMEDIATE;",
            "INSERT OR REPLACE INTO ItemTable (key, value) VALUES ('cursorAuth/accessToken', \(accessSQL));"
        ]
        if let refreshToken, let refreshSQL = sqlText(refreshToken) {
            lines.append("INSERT OR REPLACE INTO ItemTable (key, value) VALUES ('cursorAuth/refreshToken', \(refreshSQL));")
        }
        lines.append("COMMIT;")
        lines.append("SELECT 'ok' FROM ItemTable WHERE key = 'cursorAuth/accessToken' AND value = \(accessSQL);")
        let result = await Shell.run(
            executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
            arguments: [databaseURL.path],
            timeout: 20,
            stdin: Data(lines.joined(separator: "\n").utf8)
        )
        let output = String(data: result.stdout, encoding: .utf8) ?? ""
        return result.code == 0 && output.contains("ok")
    }

    private static func sqlText(_ value: String) -> String? {
        guard let data = value.data(using: .utf8), !data.isEmpty else { return nil }
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return "CAST(X'\(hex)' AS TEXT)"
    }

    private static func loadSession() -> SavedSession? {
        guard let data = try? Data(contentsOf: sessionURL),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let accessToken = object["accessToken"] as? String, !accessToken.isEmpty,
              let refreshToken = object["refreshToken"] as? String, !refreshToken.isEmpty else {
            return nil
        }
        let clientId = (object["clientId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? cliClientID
        return SavedSession(accessToken: accessToken, refreshToken: refreshToken, clientId: clientId)
    }

    private static func saveSession(accessToken: String, refreshToken: String, clientId: String) -> Bool {
        let directory = sessionURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let data = try JSONSerialization.data(withJSONObject: [
                "accessToken": accessToken,
                "refreshToken": refreshToken,
                "clientId": clientId
            ])
            try data.write(to: sessionURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sessionURL.path)
            return true
        } catch {
            return false
        }
    }

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: UInt8.min...UInt8.max)
            }
        }
        return Data(bytes).base64URLEncodedString()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
