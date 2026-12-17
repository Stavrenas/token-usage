import Darwin
import Foundation

enum Shell {
    struct Result {
        var code: Int32
        var stdout: Data
        var stderr: Data
    }

    static func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval,
        environment: [String: String] = [:],
        currentDirectory: URL? = nil
    ) async -> Result {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = currentDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let prefix = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin"
            let currentPath = env["PATH"] ?? "/usr/bin:/bin"
            env["PATH"] = "\(prefix):\(currentPath)"
            for (key, value) in environment {
                env[key] = value
            }
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                let message = Data(error.localizedDescription.utf8)
                continuation.resume(returning: Result(code: 127, stdout: Data(), stderr: message))
                return
            }

            let deadline = DispatchTime.now() + timeout
            DispatchQueue.global(qos: .userInitiated).async {
                let stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
                let stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: Result(
                    code: process.terminationStatus,
                    stdout: stdout,
                    stderr: stderr
                ))
            }
            DispatchQueue.global().asyncAfter(deadline: deadline) {
                if process.isRunning {
                    process.terminate()
                }
            }
            DispatchQueue.global().asyncAfter(deadline: deadline + 2) {
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
        }
    }
}
