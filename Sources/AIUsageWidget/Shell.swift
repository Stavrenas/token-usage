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
        currentDirectory: URL? = nil,
        stdin: Data? = nil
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
            let inPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe

            do {
                try process.run()
            } catch {
                let message = Data(error.localizedDescription.utf8)
                continuation.resume(returning: Result(code: 127, stdout: Data(), stderr: message))
                return
            }

            if let stdin {
                let writer = inPipe.fileHandleForWriting
                DispatchQueue.global(qos: .userInitiated).async {
                    let previous = signal(SIGPIPE, SIG_IGN)
                    defer { signal(SIGPIPE, previous) }
                    let fd = writer.fileDescriptor
                    stdin.withUnsafeBytes { raw in
                        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                        var offset = 0
                        while offset < raw.count {
                            let wrote = Darwin.write(fd, base + offset, raw.count - offset)
                            if wrote < 0 {
                                if errno == EINTR { continue }
                                break
                            }
                            offset += wrote
                        }
                    }
                    try? writer.close()
                }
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
