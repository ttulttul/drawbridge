import Foundation
import Testing
import os

@testable import DrawbridgeCore

private let id = String(repeating: "a", count: 26)
private let otherID = String(repeating: "b", count: 26)
private let vaultID = String(repeating: "c", count: 26)
private let accountID = String(repeating: "d", count: 26)
private let summary = """
    {"id":"\(id)","title":"Work","version":4,"category":"LOGIN",
     "vault":{"id":"\(vaultID)","name":"My Vault"},"additional_information":"tester",
     "urls":[{"href":"https://other.org"},{"href":"https://example.com:443/signin"}]}
    """
private let details =
    String(summary.dropLast()) + """
        ,"fields":[{"purpose":"USERNAME","type":"STRING","value":"tester"},
        {"purpose":"PASSWORD","type":"CONCEALED","value":"synthetic-credential"},
        {"type":"CONCEALED","label":"password","value":"unrelated"},
        {"type":"OTP","value":"ignored"}]}
        """

private final class Trace: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())

    func log(_ entry: String) { storage.withLock { $0.append(entry) } }
    var entries: [String] { storage.withLock { $0 } }
}

@MainActor
private final class Interaction: Consent {
    let trace: Trace
    var pick = 0
    var reject = false
    var accounts = [Account]()

    init(_ trace: Trace) { self.trace = trace }

    func choose(_ accounts: [Account]) async throws -> Int {
        trace.log("choose")
        self.accounts = accounts
        return pick
    }

    func authorize(_ origin: Origin, account: Account) async throws {
        trace.log("authorize \(account.title) \(origin.value)")
        if reject { throw DrawbridgeError.denied }
    }

    func retrieving() { trace.log("retrieving") }
}

@MainActor
struct ConsentTests {
    private let trace = Trace()
    private var request: FillRequest {
        get throws { try FillRequest(json: Data(requestJSON.utf8)) }
    }

    private func provider(_ results: [String], item: String = details) throws -> OnePassword {
        try OnePassword(accountID: accountID) { [trace] arguments, limit in
            let flags = ["--format=json", "--no-color", "--cache=false", "--account=" + accountID]
            if arguments == ["item", "list", "--categories", "Login"] + flags {
                trace.log("list")
                #expect(limit == 16 * 1024 * 1024)
                return Data(("[" + results.joined(separator: ",") + "]").utf8)
            }
            if arguments == ["item", "get", id, "--vault", vaultID, "--reveal"] + flags {
                trace.log("get")
                #expect(limit == 1024 * 1024)
                return Data(item.utf8)
            }
            Issue.record("Unexpected CLI invocation")
            throw DrawbridgeError.denied
        }
    }

    @Test func oneLoginStillRequiresConsent() async throws {
        let ui = Interaction(trace)
        let result = try await provider([summary]).fill(request, consent: ui)
        #expect(result.username == "tester")
        #expect(result.password == "synthetic-credential")
        #expect(ui.accounts == [Account(title: "Work", subtitle: "tester", vault: "My Vault")])
        #expect(
            trace.entries == [
                "list", "choose", "authorize Work https://example.com", "retrieving", "get",
            ])
    }

    @Test func onlySelectedIDIsRead() async throws {
        let ui = Interaction(trace)
        ui.pick = 1
        let other = summary.replacingOccurrences(of: id, with: otherID)
            .replacingOccurrences(of: "Work", with: "Development")
        let skipped = summary.replacingOccurrences(of: "example.com", with: "www.example.com")
        let result = try await provider([skipped, summary, other]).fill(request, consent: ui)
        #expect(ui.accounts.map(\.title) == ["Development", "Work"])
        #expect(result.username == "tester")
        #expect(
            trace.entries == [
                "list", "choose", "authorize Work https://example.com", "retrieving", "get",
            ])
    }

    @Test func biometricDenialNeverReadsItem() async throws {
        let ui = Interaction(trace)
        ui.reject = true
        await #expect(throws: DrawbridgeError.denied) {
            try await provider([summary]).fill(request, consent: ui)
        }
        #expect(trace.entries == ["list", "choose", "authorize Work https://example.com"])
    }

    @Test func invalidSelectionNeverReadsItem() async throws {
        let ui = Interaction(trace)
        ui.pick = 42
        await #expect(throws: DrawbridgeError.denied) {
            try await provider([summary]).fill(request, consent: ui)
        }
        #expect(trace.entries == ["list", "choose"])
    }

    @Test func onlyMatchingActiveLoginSummariesAreOffered() async throws {
        let excluded = [
            summary.replacingOccurrences(of: "https:", with: "http:"),
            summary.replacingOccurrences(of: "example.com", with: "bad.example.com"),
            summary.replacingOccurrences(of: "443", with: "8443"),
            summary.replacingOccurrences(of: "LOGIN", with: "CREDIT_CARD"),
            summary.replacingOccurrences(of: vaultID, with: "--vault=arbitrary"),
            summary.replacingOccurrences(of: id, with: "op://not/an/id"),
            summary.replacingOccurrences(of: "443", with: "0"),
            String(summary.dropLast()) + #","state":"ARCHIVED"}"#,
            String(summary.dropLast()) + #","trashed":true}"#,
        ]
        let ui = Interaction(trace)
        await #expect(throws: DrawbridgeError.noMatch) {
            try await provider(excluded).fill(request, consent: ui)
        }
        #expect(trace.entries == ["list"])
    }

    @Test func changedItemOrAmbiguousFieldIsNeverReleased() async throws {
        for (old, new) in [
            (id, otherID), (vaultID, otherID), ("Work", "Personal"), ("LOGIN", "DOCUMENT"),
            ("example.com", "evil.example.com"), ("443", "8443"), ("version\":4", "version\":5"),
            ("PASSWORD", "NOTES"), ("USERNAME", "OTHER"), ("CONCEALED", "STRING"),
            (#""value":"tester""#, #""value":"other""#),
            ("synthetic-credential", ""), ("synthetic-credential", "bad\\nvalue"),
            ("synthetic-credential", String(repeating: "x", count: 8193)),
            ("{\"type\":\"CONCEALED\"", "{\"purpose\":\"PASSWORD\",\"type\":\"CONCEALED\""),
        ] {
            let ui = Interaction(trace)
            let item = details.replacingOccurrences(of: old, with: new)
            await #expect(throws: DrawbridgeError.changed) {
                try await provider([summary], item: item).fill(request, consent: ui)
            }
        }
    }

    @Test func accountFlagMustBeAnID() {
        #expect(throws: DrawbridgeError.unavailable) { try OnePassword(accountID: "--debug") }
    }
}
