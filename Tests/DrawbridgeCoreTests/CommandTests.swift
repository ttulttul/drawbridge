import Foundation
import Testing

@testable import DrawbridgeCore

struct CommandTests {
    @Test func realToolIdentityIfInstalled() throws {
        let locations = ["/opt/homebrew/bin/op", "/usr/local/bin/op"]
        guard locations.contains(where: FileManager.default.isExecutableFile) else { return }
        let verified = try Trust.verifiedCLI()
        #expect(
            locations.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }.contains(verified))
        let version = try Command.run(["--version"], limit: 128)
        #expect(String(decoding: version, as: UTF8.self).hasPrefix("2."))
    }

    @Test func callerMustBeChrome() throws {
        #expect(try !Trust.isChrome(getpid()))
        #expect(throws: DrawbridgeError.untrusted) { try Trust.requireChrome() }
    }

    @Test func privateEnvironment() throws {
        #expect(
            Set(Command.environment.keys) == [
                "HOME", "PATH", "LANG", "OP_BIOMETRIC_UNLOCK_ENABLED",
            ])
        let executable = URL(fileURLWithPath: "/usr/bin/printenv")
        let data = try Command.capture(executable, arguments: [], limit: 8192)
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        #expect(lines.filter { $0.hasPrefix("OP_") } == ["OP_BIOMETRIC_UNLOCK_ENABLED=true"])
        #expect(lines.contains("PATH=/usr/bin:/bin"))
    }

    @Test func drainLargePipe() throws {
        let data = try Command.capture(
            URL(fileURLWithPath: "/usr/bin/head"),
            arguments: ["-c", "131072", "/dev/zero"], limit: 131072)
        #expect(data.count == 131072)
    }

    @Test func failOnOutputOverflowExitOrTimeout() {
        #expect(throws: DrawbridgeError.unavailable) {
            try Command.capture(URL(fileURLWithPath: "/usr/bin/yes"), arguments: [], limit: 32)
        }
        #expect(throws: DrawbridgeError.unavailable) {
            try Command.capture(URL(fileURLWithPath: "/usr/bin/false"), arguments: [], limit: 10)
        }
        #expect(throws: DrawbridgeError.unavailable) {
            try Command.capture(
                URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], limit: 10,
                timeout: .milliseconds(75))
        }
    }
}
