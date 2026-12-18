import Foundation

package enum DrawbridgeError: Error {
    case denied, invalidRequest, untrusted, unavailable, changed, noMatch, biometrics
}

package struct FillRequest: Sendable {
    package let requestId: String
    package let documentId: String
    package let origin: Origin

    package init(json: Data) throws {
        // Chrome sends a flat, ASCII-only string dictionary. Check the lexical shape too:
        // JSONDecoder alone accepts duplicate keys. No valid request needs an escape.
        guard (1...2048).contains(json.count),
            json.allSatisfy({ (32...126).contains($0) && $0 != 92 || [9, 10, 13].contains($0) }),
            json.count(where: { $0 == 34 }) == 16,
            json.count(where: { $0 == 44 }) == 3,
            let fields = try? JSONDecoder().decode([String: String].self, from: json),
            fields.count == 4, fields["operation"] == "requestFill",
            let request = fields["requestId"],
            let uuid = UUID(uuidString: request), uuid.uuidString.lowercased() == request,
            let document = fields["documentId"],
            (document.count == 32 && document.allSatisfy(\.isHexDigit))
                || UUID(uuidString: document) != nil,
            let website = fields["origin"], let origin = Origin(website)
        else { throw DrawbridgeError.invalidRequest }
        self.requestId = request
        self.documentId = document
        self.origin = origin
    }
}

package struct Credential: Sendable {
    let username: String
    let password: String
}

package struct FillResponse: Encodable {
    let requestId: String
    let documentId: String
    let origin: String
    let username: String
    let password: String
    let issuedAtMs: Int64
    let expiresInSeconds = 3

    package init(request: FillRequest, credential: Credential, now: Date = Date()) {
        requestId = request.requestId
        documentId = request.documentId
        origin = request.origin.value
        username = credential.username
        password = credential.password
        issuedAtMs = Int64(now.timeIntervalSince1970 * 1000)
    }
}

package enum NativeMessage {
    /// A live one-shot port has no more input. Reject pipelined requests and disconnects
    /// even if the main queue hasn't delivered the read-source event yet.
    package static func requireOpenPort(_ input: FileHandle = .standardInput) throws {
        var fd = pollfd(fd: input.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&fd, 1, 0) == 0 else { throw DrawbridgeError.invalidRequest }
    }

    package static func read(from input: FileHandle = .standardInput) throws -> FillRequest {
        func exact(_ count: Int) throws -> Data {
            var data = Data()
            while data.count < count {
                guard let part = try input.read(upToCount: count - data.count), !part.isEmpty
                else { throw DrawbridgeError.invalidRequest }
                data.append(part)
            }
            return data
        }
        let size = try exact(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard (1...2048).contains(size) else { throw DrawbridgeError.invalidRequest }
        return try FillRequest(json: exact(Int(size)))
    }

    // nil deliberately collapses every failure into the same empty object.
    package static func write(_ reply: FillResponse?, to output: FileHandle = .standardOutput)
        throws
    {
        var data = try reply.map { try JSONEncoder().encode($0) } ?? Data("{}".utf8)
        defer { data.resetBytes(in: data.indices) }
        guard data.count <= 64 * 1024 else { throw DrawbridgeError.denied }
        var size = UInt32(data.count)
        try withUnsafeBytes(of: &size) { try output.write(contentsOf: $0) }
        try output.write(contentsOf: data)
    }
}
