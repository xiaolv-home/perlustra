import Darwin
import Foundation
import Testing
@testable import PerlustraApp
import PerlustraCore

@Suite("Markdown 保存与草稿")
struct MarkdownPersistenceTests {
    @Test("字数排除空白并保留末尾空行")
    func counts() {
        let text = String(repeating: "中文 abc\t \n", count: 10_000)
        #expect(MarkdownCounter.measure(text) == .init(lines: 10_001, chars: 50_000))
        #expect(MarkdownCounter.measure("") == .init(lines: 1, chars: 0))
    }

    @Test("带括号、空格和百分号的草稿图片随文档保存")
    func pictureName() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let draft = root.appendingPathComponent("draft")
        let dest = root.appendingPathComponent("dest")
        let name = "图 [一] (1)#?%20.png"
        let data = Data([1, 2, 3])
        try MarkdownFileStore.writePicture(data, named: name, under: draft)
        let link = try #require(MarkdownFileStore.pictureMarkdown(named: name, label: "图[一]\n1"))
        #expect(link.hasPrefix("![图\\[一\\] 1](assets/"))
        #expect(link.hasSuffix("%281%29%23%3F%2520.png)"))
        try MarkdownFileStore.copyAssets(in: link, from: draft, to: dest)
        #expect(try Data(contentsOf: dest.appendingPathComponent("assets").appendingPathComponent(name)) == data)
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("只保存编辑内容，保留 BOM、原始空格和换行。拒绝旧版本覆盖")
    func conflict() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("记录.md")
        let bom = Data([239, 187, 191])
        try (bom + Data("# 标题  \r\n\r\n原文\r\n".utf8)).write(to: file)
        let (original, format, version) = try MarkdownFileStore.read(file)
        let snap = MarkdownFileStore(original: original, baseline: "# 标题\n\n原文\n", edited: "# 标题\n\n新内容\n", format: format)
        let saved = try snap.save(to: file, expected: version)
        #expect(try Data(contentsOf: file) == bom + Data("# 标题  \r\n\r\n新内容\r\n".utf8))
        #expect(throws: SaveError.self) { try snap.save(to: file, expected: version) }
        try Data("外部修改".utf8).write(to: file, options: .atomic)
        #expect(throws: SaveError.self) { try snap.save(to: file, expected: saved.version) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "外部修改")
        try FileManager.default.removeItem(at: file)
        #expect(throws: SaveError.self) { try snap.save(to: file, expected: saved.version) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("纯文本只变更扩展属性或修改日期，连续保存仍能保留原编码")
    func metadataOnly() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("笔记 副本.md")
        let bom = Data([239, 187, 191])
        try (bom + Data("原文\r\n第二行\r\n".utf8)).write(to: file)
        let (original, format, version) = try MarkdownFileStore.read(file)
        let strict = try MarkdownFileStore.Version.destination(at: file)
        let metadataResult = setxattr(file.path, "org.perlustra.test", "x", 1, 0, 0)
        try #require(metadataResult == 0)
        #expect(version.file != DocumentFileVersion(at: file))
        let first = MarkdownFileStore(original: original, baseline: original, edited: original + "新增\n", format: format)
        #expect(throws: SaveError.self) { try first.save(to: file, expected: strict) }
        let saved = try first.save(to: file, expected: version)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path)
        let next = MarkdownFileStore(original: saved.text, baseline: saved.text, edited: saved.text + "再改\n", format: format)
        _ = try next.save(to: file, expected: saved.version)
        #expect(try Data(contentsOf: file) == bom + Data("原文\r\n第二行\r\n新增\r\n再改\r\n".utf8))
    }

    @Test("内容被等长改写并恢复修改日期，或原文件被同内容副本替换，仍拒绝覆盖")
    func externalChange() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("笔记.md")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let bytes = Data("磁盘原文\n".utf8)
        try bytes.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let (original, format, version) = try MarkdownFileStore.read(file)
        let snap = MarkdownFileStore(original: original, baseline: original, edited: "编辑内容\n", format: format)
        let external = Data("外部修改\n".utf8)
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: external)
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let current = try #require(DocumentFileVersion(at: file))
        #expect(version.file.hasSameIdentityAndSize(as: current))
        #expect(throws: SaveError.self) { try snap.save(to: file, expected: version) }
        #expect(try Data(contentsOf: file) == external)
        try bytes.write(to: file, options: .atomic)
        #expect(throws: SaveError.self) { try snap.save(to: file, expected: version) }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test("第二份草稿不能复用仍打开的空文件")
    @MainActor
    func twoDrafts() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try MarkdownDrafts.create(in: root, named: "草稿", content: "")
        let b = try MarkdownDrafts.create(in: root, named: "草稿", content: "新的")
        #expect(a != b)
        #expect(try Data(contentsOf: a).isEmpty)
        #expect(try String(contentsOf: b, encoding: .utf8) == "新的")
        let copy = root.appendingPathComponent("新副本.md")
        let snap = MarkdownFileStore(original: "", baseline: "", edited: "正文", format: .utf8LF)
        _ = try snap.save(to: copy, expected: nil)
        #expect(throws: SaveError.self) { try snap.save(to: copy, expected: nil) }
        #expect(try String(contentsOf: copy, encoding: .utf8) == "正文")
    }

    @Test("草稿图片跟随另存，拒绝同名冲突和越界链接")
    func assets() throws {
        let fm = FileManager.default
        let root = try directory()
        defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("drafts")
        let dst = root.appendingPathComponent("docs")
        try fm.createDirectory(at: src.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let source = src.appendingPathComponent("assets/a b.png")
        let target = dst.appendingPathComponent("assets/a b.png")
        try Data([1]).write(to: source)
        let text = "![image](assets/a%20b.png)"
        try MarkdownFileStore.copyAssets(in: text, from: src, to: dst)
        #expect(try Data(contentsOf: target) == Data([1]))
        try Data([2]).write(to: target)
        #expect(throws: SaveError.self) { try MarkdownFileStore.copyAssets(in: text, from: src, to: dst) }
        #expect(try Data(contentsOf: target) == Data([2]))
        try fm.removeItem(at: dst.appendingPathComponent("assets"))
        try fm.createSymbolicLink(at: dst.appendingPathComponent("assets"), withDestinationURL: root)
        #expect(throws: (any Error).self) {
            try MarkdownFileStore.writePicture(Data([1]), named: "copy.png", under: dst)
        }
        #expect(throws: SaveError.self) { try MarkdownFileStore.copyAssets(in: text, from: src, to: dst) }
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("a b.png").path))
    }
}
