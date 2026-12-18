import Foundation
import Testing

@testable import DrawbridgeCore

let requestID = "d9a41b72-4c39-4854-b380-b1be7211f619"
let documentID = "2A4002C0EA59AEC41A21F1DA7B371BC8"
let requestJSON = """
    {"operation":"requestFill","requestId":"\(requestID)","documentId":"\(documentID)","origin":"https://example.com"}
    """

struct ProtocolTests {
    @Test func chromeRequest() throws {
        let request = try FillRequest(json: Data(requestJSON.utf8))
        #expect(request.requestId == requestID)
        #expect(request.documentId == documentID)
        #expect(request.origin.value == "https://example.com")
        let uuid = requestJSON.replacingOccurrences(of: documentID, with: UUID().uuidString)
        #expect(try FillRequest(json: Data(uuid.utf8)).documentId.count == 36)
    }

    @Test func strictRequest() throws {
        let bad = [
            "", "{}", "null", "[]", "[\(requestJSON)]", requestJSON + requestJSON,
            requestJSON.replacingOccurrences(of: "requestFill", with: "list"),
            requestJSON.replacingOccurrences(of: "requestFill", with: "requestFILL"),
            requestJSON.replacingOccurrences(of: requestID, with: "not-a-uuid"),
            requestJSON.replacingOccurrences(of: documentID, with: "doc"),
            requestJSON.replacingOccurrences(
                of: documentID, with: String(repeating: "G", count: 32)),
            requestJSON.replacingOccurrences(of: "https:", with: "http:"),
            requestJSON.replacingOccurrences(of: "example.com", with: "example.com/path"),
            requestJSON.replacingOccurrences(of: "example.com", with: "user@example.com"),
            requestJSON.replacingOccurrences(of: "example.com", with: "example.com:443"),
            requestJSON.replacingOccurrences(of: "example.com", with: "Example.com"),
            requestJSON.replacingOccurrences(of: "documentId", with: "vault"),
            requestJSON.replacingOccurrences(of: "}", with: #","secret":"op://test"}"#),
            requestJSON.replacingOccurrences(of: "}", with: #","origin":"https://evil.org"}"#),
            requestJSON.replacingOccurrences(of: "}", with: #","\u006frigin":"https://evil.org"}"#),
            requestJSON.replacingOccurrences(of: "}", with: ",}"),
            requestJSON + String(repeating: " ", count: 2048),
        ]
        for value in bad {
            #expect(throws: DrawbridgeError.invalidRequest) { try FillRequest(json: Data(value.utf8)) }
        }
        #expect(throws: DrawbridgeError.invalidRequest) { try FillRequest(json: Data([0xff, 0])) }
        let utf16 = try #require(requestJSON.data(using: .utf16LittleEndian))
        #expect(throws: DrawbridgeError.invalidRequest) { try FillRequest(json: utf16) }
    }

    @Test func portMustBeLiveAndEmpty() throws {
        let pipe = Pipe()
        try NativeMessage.requireOpenPort(pipe.fileHandleForReading)
        try pipe.fileHandleForWriting.write(contentsOf: Data([42]))
        #expect(throws: DrawbridgeError.invalidRequest) {
            try NativeMessage.requireOpenPort(pipe.fileHandleForReading)
        }
        _ = try pipe.fileHandleForReading.read(upToCount: 1)
        try pipe.fileHandleForWriting.close()
        #expect(throws: DrawbridgeError.invalidRequest) {
            try NativeMessage.requireOpenPort(pipe.fileHandleForReading)
        }
    }

    @Test func framing() throws {
        func read(_ size: UInt32, body: Data, count: Int = 4) throws -> FillRequest {
            let pipe = Pipe()
            let header = withUnsafeBytes(of: size) { Data($0.prefix(count)) }
            try pipe.fileHandleForWriting.write(contentsOf: header + body)
            try pipe.fileHandleForWriting.close()
            return try NativeMessage.read(from: pipe.fileHandleForReading)
        }
        let body = Data(requestJSON.utf8)
        #expect(try read(UInt32(body.count), body: body).requestId == requestID)
        #expect(throws: DrawbridgeError.invalidRequest) { try read(0, body: Data()) }
        #expect(throws: DrawbridgeError.invalidRequest) { try read(2049, body: body) }
        #expect(throws: DrawbridgeError.invalidRequest) { try read(.max, body: Data()) }
        #expect(throws: DrawbridgeError.invalidRequest) { try read(4, body: Data(), count: 3) }
        #expect(throws: DrawbridgeError.invalidRequest) { try read(400, body: body) }
    }

    @Test func boundedSingleReply() throws {
        let login = Credential(username: "dave", password: "🔑 é 失")
        let request = try FillRequest(json: Data(requestJSON.utf8))
        let now = Date(timeIntervalSince1970: 1234.5)
        let pipe = Pipe()
        let out = pipe.fileHandleForWriting
        let reader = pipe.fileHandleForReading
        try NativeMessage.write(
            FillResponse(request: request, credential: login, now: now), to: out)
        try out.close()
        let frame = try #require(try reader.readToEnd())
        let size = frame.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(frame.count == Int(size) + 4)
        let object = try JSONSerialization.jsonObject(with: frame.dropFirst(4))
        let fields = try #require(object as? [String: Any])
        #expect(
            fields.keys.sorted() == [
                "documentId", "expiresInSeconds", "issuedAtMs", "origin",
                "password", "requestId", "username",
            ])
        #expect(fields["expiresInSeconds"] as? Int == 3)
        #expect(fields["issuedAtMs"] as? Int == 1_234_500)
        #expect(fields["password"] as? String == login.password)
        #expect(fields["origin"] as? String == request.origin.value)
        #expect(fields["documentId"] as? String == documentID)
        #expect(fields["requestId"] as? String == requestID)
    }

    @Test func denialDoesNotDiscloseReason() throws {
        let pipe = Pipe()
        try NativeMessage.write(nil, to: pipe.fileHandleForWriting)
        try pipe.fileHandleForWriting.close()
        #expect(try pipe.fileHandleForReading.readToEnd() == Data([2, 0, 0, 0, 123, 125]))
    }
}
