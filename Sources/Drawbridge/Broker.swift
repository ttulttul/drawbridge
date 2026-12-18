import AppKit
import DrawbridgeCore
import DrawbridgeUI
import LocalAuthentication

@main @MainActor
struct Drawbridge {
    static func main() {
        var coreLimit = rlimit(rlim_cur: 0, rlim_max: 0)
        guard setrlimit(RLIMIT_CORE, &coreLimit) == 0 else { exit(1) }
        signal(SIGPIPE, SIG_IGN)
        alarm(8)
        do {
            try Trust.requireChrome()
            let request = try NativeMessage.read()
            try NativeMessage.requireOpenPort()
            alarm(130)  // Last resort if the GUI thread or an OS service stalls.
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let broker = Broker(request)
            Task { broker.start() }
            withExtendedLifetime(broker) { app.run() }
        } catch {
            // Untrusted processes and malformed frames receive nothing, including no UI.
            exit(1)
        }
    }
}

@MainActor
private final class Broker: Consent {
    let request: FillRequest
    let model: PickerModel
    let panel: PickerPanel
    var pending: CheckedContinuation<Int, any Error>?
    var context: LAContext?
    var work: Task<Void, Never>?
    let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
    let timeout = DispatchSource.makeTimerSource(queue: .main)
    let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)

    init(_ request: FillRequest) {
        self.request = request
        model = PickerModel(origin: request.origin)
        panel = PickerPanel(model: model)
    }

    func start() {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getppid()
        else { finish(nil) }
        model.cancel = { [weak self] in self?.cancel() }
        model.pick = { [weak self] index in
            guard let self, let choice = self.pending else { return }
            self.pending = nil
            choice.resume(returning: index)
        }
        // Chrome keeps the port open. EOF or any second request invalidates this transaction.
        input.setEventHandler { [weak self] in self?.cancel() }
        input.resume()
        signal(SIGTERM, SIG_IGN)
        termination.setEventHandler { [weak self] in self?.cancel() }
        termination.resume()
        timeout.schedule(deadline: .now() + 120)
        timeout.setEventHandler { [weak self] in self?.cancel() }
        timeout.resume()
        panel.show(.finding)
        work = Task {
            do {
                let account = Bundle.main.object(forInfoDictionaryKey: "OPAccountID") as? String
                let vault = try OnePassword(accountID: account)
                let result = try await vault.fill(request, consent: self)
                try Task.checkCancellation()
                try Trust.requireChrome()
                try NativeMessage.requireOpenPort()
                finish(FillResponse(request: request, credential: result))
            } catch {
                if Task.isCancelled { finish(nil) }
                switch error {
                case DrawbridgeError.denied, DrawbridgeError.untrusted, DrawbridgeError.invalidRequest:
                    finish(nil)
                case DrawbridgeError.noMatch:
                    message(
                        "No matching logins",
                        "Add this exact HTTPS website to a Login in 1Password, then try again.")
                case DrawbridgeError.changed:
                    message(
                        "Login unavailable",
                        "Check the website, username and password in 1Password, then try again.")
                case DrawbridgeError.biometrics:
                    message(
                        "Touch ID unavailable",
                        "Set up or re-enable Touch ID in System Settings, then try again.")
                default:
                    message(
                        "Couldn’t get logins",
                        "Open 1Password and check that the 1Password CLI is installed and connected under Settings → Developer."
                    )
                }
            }
        }
    }

    func choose(_ accounts: [Account]) async throws -> Int {
        if accounts.count == 1 { return 0 }
        panel.show(.choosing(accounts))
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    func authorize(_ origin: Origin, account: Account) async throws {
        panel.show(.authorizing(account))
        let auth = LAContext()
        context = auth
        defer {
            auth.invalidate()
            context = nil
        }
        auth.localizedFallbackTitle = ""
        auth.touchIDAuthenticationAllowableReuseDuration = 0
        guard auth.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
            auth.biometryType == .touchID
        else { throw DrawbridgeError.biometrics }
        let approved = try? await auth.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: "Fill the selected login for \(origin.value)"
        )
        guard approved == true else { throw DrawbridgeError.denied }
        try Trust.requireChrome()
    }

    func retrieving() {
        guard case .authorizing(let account) = model.stage else { finish(nil) }
        panel.show(.retrieving(account))
    }

    private func message(_ title: String, _ details: String) {
        work = nil
        panel.show(.message(title, details))
        timeout.schedule(deadline: .now() + 15)
    }

    private func cancel() {
        guard let work else { finish(nil) }
        input.cancel()
        timeout.cancel()
        work.cancel()
        context?.invalidate()
        pending?.resume(throwing: DrawbridgeError.denied)
        pending = nil
        panel.orderOut(nil)
    }

    private func finish(_ response: FillResponse?) -> Never {
        panel.orderOut(nil)
        if NSApp.isActive { NSApp.hide(nil) }
        try? NativeMessage.write(response)
        exit(0)
    }
}
