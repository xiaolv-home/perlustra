import PerlustraCore
import Foundation

/// New Markdown documents start as drafts in ~/Library/Application Support/Perlustra/Drafts: they
/// save themselves as you type, and move to a real place the first time you press ⌘S.
@MainActor
enum MarkdownDrafts {
    /// Worked out once: the tab strip checks whether a file is a draft on every redraw.
    static let root: URL = {
        let base =
            AppEnvironment.isScripted
            ? FileManager.default.temporaryDirectory.appendingPathComponent("perlustra-harness-drafts")
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.appendingPathComponent("Perlustra/Drafts")
        return base.standardizedFileURL
    }()

    static func contains(_ url: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent().path == root.path
    }

    /// A new draft: empty and called 未命名 N.md, or holding a template's text under its name.
    static func create(named name: String = "未命名", content: String = "") throws -> URL {
        try create(in: root, named: name, content: content)
    }

    static func create(in root: URL, named name: String, content: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // An empty draft can still be open in another tab. Only its owning tab may discard it.
        let stem = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined()
        guard !stem.isEmpty, stem != ".", stem != ".." else { throw SaveError("草稿名称无效") }
        let bytes = Data(content.utf8)
        var n = 1
        while true {
            let filename = n == 1 ? "\(stem).md" : "\(stem) \(n).md"
            let url = root.appendingPathComponent(filename)
            do {
                try bytes.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                n += 1
            }
        }
    }

    static func discard(_ url: URL) {
        guard contains(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// A file name from the document: its first heading or first line.
    static func suggestedName(for text: String) -> String {
        let first = text.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        var name = first.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        name = name.components(separatedBy: CharacterSet(charactersIn: "/:\\\\*?\"<>|")).joined()
        return name.isEmpty ? "未命名" : String(name.prefix(40))
    }
}
