import Foundation
import PerlustraCore

/// API keys, in a file only this Mac account can read (~/Library/Application Support/Perlustra/
/// ai-keys.json, mode 600), read once and kept in memory.
///
/// Not the keychain: Perlustra is signed locally, so every new build looks like a different app
/// to the keychain and macOS asked for the login password again and again.
@MainActor
final class AIKeyStore {
    static let shared = AIKeyStore(file: defaultFile)
    private var keys: [String: String] = [:]

    private static var defaultFile: URL {
        let base =
            AppEnvironment.isScripted
            ? FileManager.default.temporaryDirectory.appendingPathComponent("perlustra-harness-keys")
            : AppPaths.applicationSupport
        return base.appendingPathComponent("ai-keys.json")
    }

    private let file: URL
    private var version: DocumentFileVersion?
    private var unreadable = false

    init(file: URL) {
        self.file = file
        do {
            version = try DocumentFileVersion.read(at: file)
            if version != nil {
                keys = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
            }
        } catch {
            unreadable = true
        }
    }

    func key(_ id: String, legacy: String? = nil) -> String? {
        let value = keys[id] ?? legacy.flatMap { keys[$0] }
        return value.flatMap { $0.isEmpty ? nil : $0 }
    }

    func setChecked(_ raw: String, for id: String, legacy: String? = nil) throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AIError("API Key 格式无效") }
        guard !unreadable else { throw AIError("无法读取原有密钥，已停止保存以免覆盖") }
        var next = keys
        if let legacy { next[legacy] = nil }
        next[id] = key.isEmpty ? nil : key
        try save(next)
        keys = next
    }

    private func save(_ next: [String: String]) throws {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let d = try JSONEncoder().encode(next)
        // Create the inode with mode 0600 before writing bytes so keys are never world-readable.
        let tmp = dir.appendingPathComponent(".ai-keys-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: tmp.path, contents: d, attributes: [.posixPermissions: 0o600]) else { throw AIError("无法保存 API Key") }
        defer { try? fm.removeItem(at: tmp) }
        guard try DocumentFileVersion.read(at: file) == version else { throw AIError("密钥文件已变更，请重新打开应用") }
        let flags = version == nil ? UInt32(RENAME_EXCL) : 0
        guard renamex_np(tmp.path, file.path, flags) == 0 else { throw AIError("无法保存 API Key") }
        version = try DocumentFileVersion.read(at: file)
    }
}
