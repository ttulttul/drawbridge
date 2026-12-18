import Testing

@testable import DrawbridgeCore

struct OriginTests {
    @Test(arguments: [
        "https://example.com", "https://example.com:8443", "https://foo-bar.example",
        "https://127.0.0.1:8000", "https://[::1]", "https://[2001:db8::1]:123",
        "https://xn--bcher-kva.example", "https://localhost", "https://example.com:65535",
    ])
    func canonical(_ origin: String) {
        #expect(Origin(origin)?.value == origin)
    }

    @Test(arguments: [
        "https://example.com/", "HTTPS://EXAMPLE.COM:443/login?foo=bar#more",
        "https://example.com/folder/é", "https://example.com?to=www.evil.org",
        "https://example.com#/login", "https://example.com:443",
    ])
    func normalizeOnlySavedWebsites(_ website: String) {
        #expect(Origin(website) == nil)
        #expect(Origin.fromWebsite(website) == Origin("https://example.com"))
    }

    @Test(arguments: [
        "https://www.example.com", "https://evil.example.com", "https://example.com:8443",
        "https://example.com.evil.org", "https://bad.org/?to=https://example.com",
        "https://bad.org#example.com", "https://bad.org/example.com", "https://ex-ample.com",
        "https://example.com@evil.org", "https://evil.org@example.com", "http://example.com",
    ])
    func noDomainHeuristics(_ website: String) {
        #expect(Origin.fromWebsite(website) != Origin("https://example.com"))
    }

    @Test(arguments: [
        "", "https:", "https://", "http://example.com", "ftp://example.com", "example.com",
        "https://example.com.", "https://.example.com", "https://example..com",
        "https://*.example.com", "https://-example.com", "https://example-.com",
        "https://a_b.com", "https://exa%mple.com", "https://example%2ecom",
        "https://example.com:0", "https://example.com:", "https://example.com:65536",
        "https://example.com:0443", "https://example.com:+443", "https://example.com:4:4",
        "https://🦊.com", "https://ｅxample.com", "https://example.com\n",
        "https://example.com\0.evil", "https://bad.org\\@example.com", "https:// bad.org",
        "https://[::1]example.com", "https://[::1%25lo0]", "https://::1", "https://[:::]",
        "https://127.1", "https://0177.0.0.1", "https://0x7f000001", "https://192.168.0.256",
        "https://2130706433", "https://1.1.1.001",
        "https://" + String(repeating: "a", count: 64) + ".com",
        "https://" + String(repeating: "a.", count: 128) + "test",
    ])
    func rejectAmbiguousHosts(_ website: String) {
        #expect(Origin.fromWebsite(website) == nil)
    }
}
