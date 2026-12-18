// Compiled separately with DrawbridgeCore by the browser test. Never bundled or registered
// outside the test's disposable profile. No UI, op invocation or saved login data.
import Foundation

@main
struct Fixture {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let marker = directory.appendingPathComponent("request")
        let release = directory.appendingPathComponent("release")
        try Data().write(to: directory.appendingPathComponent("launch"))
        guard CommandLine.arguments.dropFirst() == [Trust.extensionOrigin] else { exit(2) }
        let request = try NativeMessage.read()
        try NativeMessage.requireOpenPort()
        guard request.origin.value == "https://login.example.test" else { exit(3) }
        let trusted = (try? Trust.requireChrome()) != nil
        try Data((trusted ? "chrome" : "testing").utf8).write(to: marker, options: .atomic)
        for _ in 0..<500 {
            if let command = try? String(contentsOf: release, encoding: .utf8) {
                guard command != "cancel" else { return try NativeMessage.write(nil) }
                let issued = Date().addingTimeInterval(command == "expire" ? -5 : 0)
                let login = Credential(username: "dev@example.test", password: "fixture-only!")
                try NativeMessage.requireOpenPort()
                return try NativeMessage.write(
                    FillResponse(request: request, credential: login, now: issued)
                )
            }
            usleep(10_000)
        }
        exit(4)
    }
}
