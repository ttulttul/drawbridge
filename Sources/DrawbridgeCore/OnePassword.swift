import Foundation

/// The picker sees only the list's non-secret display fields.
package struct Account: Equatable, Sendable {
    package let title: String
    package let subtitle: String
    package let vault: String

    package init(title: String, subtitle: String, vault: String) {
        self.title = title
        self.subtitle = subtitle
        self.vault = vault
    }
}

@MainActor
package protocol Consent: AnyObject {
    func choose(_ accounts: [Account]) async throws -> Int
    func authorize(_ origin: Origin, account: Account) async throws
    func retrieving()
}

private struct Login: Decodable {
    struct Vault: Decodable {
        let id: String
        let name: String
    }
    struct Website: Decodable { let href: String? }

    let id: String
    let vault: Vault
    let title: String
    let category: String
    let version: Int
    let urls: [Website]?
    let additionalInformation: String?
    let state: String?
    let trashed: Bool?

    var account: Account {
        Account(title: title, subtitle: additionalInformation ?? "", vault: vault.name)
    }

    func matches(_ origin: Origin) -> Bool {
        category == "LOGIN" && (state == nil || state == "ACTIVE") && trashed != true
            && OnePassword.validID(id) && OnePassword.validID(vault.id)
            && urls?.contains { $0.href.flatMap(Origin.fromWebsite) == origin } == true
    }
}

private struct Details: Decodable {
    struct Field: Decodable {
        let purpose: String?
        let type: String
        let value: String?

        private enum CodingKeys: CodingKey { case purpose, type, value }

        init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: CodingKeys.self)
            purpose = try data.decodeIfPresent(String.self, forKey: .purpose)
            type = try data.decode(String.self, forKey: .type)
            if purpose == "USERNAME" || purpose == "PASSWORD" {
                value = try data.decodeIfPresent(String.self, forKey: .value)
            } else {
                value = nil
            }
        }
    }
    let fields: [Field]

    func value(_ purpose: String, types: [String], limit: Int) throws -> String {
        let matching = fields.filter { $0.purpose == purpose }
        guard matching.count == 1, let field = matching.first, types.contains(field.type),
            let value = field.value, (1...limit).contains(value.utf8.count),
            !value.contains(where: { $0.isNewline || $0 == "\0" })
        else { throw DrawbridgeError.changed }
        return value
    }
}

package struct OnePassword: Sendable {
    typealias Runner = @Sendable ([String], Int) throws -> Data
    private let run: Runner
    private let options: [String]

    package init(accountID: String? = nil) throws {
        try self.init(accountID: accountID, run: Command.run)
    }

    init(accountID: String? = nil, run: @escaping Runner) throws {
        var options = ["--format=json", "--no-color", "--cache=false"]
        if let accountID {
            guard Self.validID(accountID) else { throw DrawbridgeError.unavailable }
            options.append("--account=\(accountID)")
        }
        self.options = options
        self.run = run
    }

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 26
            && value.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0)
            }
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    @MainActor
    package func fill(_ request: FillRequest, consent: any Consent) async throws -> Credential {
        let candidates = try await logins(for: request.origin)
        try Task.checkCancellation()
        guard !candidates.isEmpty else { throw DrawbridgeError.noMatch }
        let index = try await consent.choose(candidates.map(\.account))
        guard candidates.indices.contains(index) else { throw DrawbridgeError.denied }
        let selected = candidates[index]
        try Task.checkCancellation()
        try await consent.authorize(request.origin, account: selected.account)
        try Task.checkCancellation()
        consent.retrieving()
        let credential = try await retrieve(selected, for: request.origin)
        try Task.checkCancellation()
        return credential
    }

    private func logins(for origin: Origin) async throws -> [Login] {
        var data = try run(["item", "list", "--categories", "Login"] + options, 16 * 1024 * 1024)
        defer { data.resetBytes(in: data.indices) }
        return try decoder.decode([Login].self, from: data)
            .filter { $0.matches(origin) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func retrieve(_ selected: Login, for origin: Origin) async throws -> Credential {
        let args = ["item", "get", selected.id, "--vault", selected.vault.id, "--reveal"]
        var data = try run(args + options, 1024 * 1024)
        defer { data.resetBytes(in: data.indices) }

        // Keep URL, version and secret in one snapshot. --fields alone omits this binding.
        let current = try decoder.decode(Login.self, from: data)
        guard current.id == selected.id, current.vault.id == selected.vault.id,
            current.version == selected.version, current.account == selected.account,
            current.matches(origin)
        else { throw DrawbridgeError.changed }
        let details = try decoder.decode(Details.self, from: data)
        let username = try details.value("USERNAME", types: ["STRING", "EMAIL"], limit: 1024)
        guard selected.account.subtitle.isEmpty || selected.account.subtitle == username else {
            throw DrawbridgeError.changed
        }
        return try Credential(
            username: username,
            password: details.value("PASSWORD", types: ["CONCEALED"], limit: 8192)
        )
    }
}
