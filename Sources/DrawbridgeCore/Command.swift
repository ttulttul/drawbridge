import Darwin
import Foundation

enum Command {
    static var environment: [String: String] {
        [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": "/usr/bin:/bin",
            "LANG": "en_US.UTF-8",
            "OP_BIOMETRIC_UNLOCK_ENABLED": "true",
        ]
    }

    static func run(_ arguments: [String], limit: Int) throws -> Data {
        try capture(Trust.verifiedCLI(), arguments: arguments, limit: limit)
    }

    // Runs off the main actor. Drain while the process is alive, including output larger
    // than the pipe buffer. Never let stderr, stdin or inherited op sessions cross the pipe.
    static func capture(
        _ executable: URL, arguments: [String], limit: Int, timeout: Duration = .seconds(45)
    ) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        defer {
            try? reader.close()
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
        }

        let deadline = ContinuousClock.now + timeout
        var result = Data()
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 16_384)
        defer {
            _ = buffer.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) }
        }
        var ended = false
        while !ended || process.isRunning {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw DrawbridgeError.unavailable }
            if ended {
                usleep(10_000)
                continue
            }
            let ready = poll(&descriptor, 1, 50)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw DrawbridgeError.unavailable }
            // A single read returns available bytes without waiting for the buffer to fill.
            let count = Darwin.read(reader.fileDescriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0, result.count + count <= limit else { throw DrawbridgeError.unavailable }
            ended = count == 0
            result.append(buffer, count: count)
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw DrawbridgeError.unavailable
        }
        return result
    }
}
