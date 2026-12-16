import Foundation
import Testing
@testable import PerlustraApp
import PerlustraCore

@Suite("AI 服务地址与密钥")
struct AIOriginTests {
    @Test func addresses() throws {
        let base = try #require(AIOrigin.baseURL("https://Example.com/v1"))
        let origin = try #require(AIOrigin(base))
        #expect(origin.permits(URL(string: "https://example.com:443/v2?limit=1")!))
        for target in ["https://example.com:444", "https://other.example", "http://example.com", "https://a@example.com"] {
            #expect(!origin.permits(URL(string: target)!))
        }
        for invalid in ["file:///a", "https://user:secret@example.com", "https://example.com?secret", "https://example.com:65536"] {
            #expect(AIOrigin.baseURL(invalid) == nil)
        }
        for p in CloudProvider.all where p.allowsCustomBaseURL {
            #expect(p.keyID(for: "https://a.example") != p.keyID(for: "https://b.example"))
        }
    }

    @Test @MainActor func storage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("test.json")
        let store = AIKeyStore(file: file)
        try store.setChecked("one", for: "custom")
        #expect(store.key("origin", legacy: "custom") == "one")
        #expect(store.key("other") == nil)
        try store.setChecked("two", for: "origin", legacy: "custom")
        #expect(store.key("custom") == nil)
        #expect(AIKeyStore(file: file).key("origin") == "two")
        #expect(throws: (any Error).self) { try store.setChecked("bad\nkey", for: "origin") }
        try Data("invalid".utf8).write(to: file, options: .atomic)
        #expect(throws: (any Error).self) { try store.setChecked("", for: "origin") }
        #expect(throws: (any Error).self) { try AIKeyStore(file: file).setChecked("", for: "origin") }
        #expect(try Data(contentsOf: file) == Data("invalid".utf8))
    }
}
