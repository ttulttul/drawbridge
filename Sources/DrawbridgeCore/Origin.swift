import Darwin
import Foundation

/// A Chrome-serialized HTTPS origin. Parse the authority before doing any URL normalization.
/// Accept a deliberately small subset of hosts shared by Chrome and the CLI.
package struct Origin: Equatable, Sendable {
    package let value: String
    package var destination: String { String(value.dropFirst(8)) }

    package init?(_ input: String) {
        guard let parsed = Self.fromWebsite(input), parsed.value == input else { return nil }
        self = parsed
    }

    private init(canonical: String) { value = canonical }

    static func fromWebsite(_ website: String) -> Self? {
        guard website.prefix(8).lowercased() == "https://",
            !website.contains("\\"),
            !website.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.value < 32 })
        else { return nil }

        let authority = website.dropFirst(8).prefix { !"/?#".contains($0) }
        guard authority.utf8.count <= 260, authority.utf8.allSatisfy({ $0 < 128 }) else {
            return nil
        }
        let host: String
        let suffix: Substring
        if authority.first == "[", let close = authority.firstIndex(of: "]") {
            let ip = String(authority[...close].dropFirst().dropLast())
            var address = in6_addr()
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            // Darwin's inet_pton also accepts and strips a zone suffix. Chrome doesn't.
            guard ip.allSatisfy({ $0.isHexDigit || $0 == ":" }),
                inet_pton(AF_INET6, ip, &address) == 1,
                inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil
            else { return nil }
            let bytes = buffer.prefix { $0 != 0 }.map(UInt8.init)
            host = "[" + String(decoding: bytes, as: UTF8.self) + "]"
            suffix = authority[authority.index(after: close)...]
        } else {
            let name = authority.prefix { $0 != ":" }
            guard Self.isHostname(name) else { return nil }
            host = name.lowercased()
            suffix = authority.dropFirst(name.count)
        }

        var port = ""
        if !suffix.isEmpty {
            let digits = suffix.dropFirst()
            guard suffix.first == ":", let number = UInt16(digits), number > 0,
                String(number) == digits
            else { return nil }
            if number != 443 { port = ":\(number)" }
        }
        return Self(canonical: "https://" + host + port)
    }

    private static func isHostname(_ name: Substring) -> Bool {
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard !name.isEmpty, name.count <= 253, let last = labels.last,
            labels.allSatisfy({ label in
                (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            })
        else { return false }
        // Avoid Chrome's legacy interpretation of short, hex, and octal IPv4 addresses.
        if last.allSatisfy(\.isNumber) || last.lowercased().hasPrefix("0x") {
            return labels.count == 4
                && labels.allSatisfy { part in
                    guard let byte = UInt8(part) else { return false }
                    return String(byte) == part
                }
        }
        return true
    }
}
