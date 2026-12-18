import Foundation
import Security

package enum Trust {
    package static let extensionOrigin = "chrome-extension://bhiijimlglfgfnpfmmdfillcfchomkjc/"
    private static let flags = SecCSFlags.noNetworkAccess

    static func requirement(_ identifier: String, team: String) throws -> SecRequirement {
        let rule = """
            identifier "\(identifier)" and anchor apple generic and
            certificate 1[field.1.2.840.113635.100.6.2.6] exists and
            certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
            certificate leaf[subject.OU] = "\(team)"
            """
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
            let requirement
        else { throw DrawbridgeError.untrusted }
        return requirement
    }

    // argv alone is forgeable. Also check the live direct parent against Chrome Stable's
    // signing requirement. If it exits macOS reparents us, so recheck before release.
    package static func requireChrome() throws {
        let pid = getppid()
        guard CommandLine.arguments.dropFirst() == [extensionOrigin], pid > 1,
            try isChrome(pid), getppid() == pid
        else { throw DrawbridgeError.untrusted }
    }

    static func isChrome(_ pid: pid_t) throws -> Bool {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        let chrome = try requirement("com.google.Chrome", team: "EQHXZ8M8AV")
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
            let code
        else { return false }
        return SecCodeCheckValidity(code, flags, chrome) == errSecSuccess
    }

    static func verifiedCLI() throws -> URL {
        let op = try requirement("com.1password.op", team: "2BUA8C4S2C")
        for path in ["/opt/homebrew/bin/op", "/usr/local/bin/op"] {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard FileManager.default.isExecutableFile(atPath: url.path) else { continue }
            var code: SecStaticCode?
            let checks = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
            if SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
                let code, SecStaticCodeCheckValidity(code, flags.union(checks), op) == errSecSuccess
            {
                return url
            }
        }
        throw DrawbridgeError.unavailable
    }
}
