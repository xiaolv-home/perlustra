import AppKit
import Testing
import PerlustraCore
@testable import PerlustraApp

@MainActor
struct SpreadsheetSavingSafetyTests {
    @Test("退出前另存副本后继续编辑，下次保存仍包含此前的修改")
    func saveCopyKeepsEditsForTheOpenDocument() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("工作簿.xlsx")
        let firstCopy = folder.appendingPathComponent("关闭前副本.xlsx")
        let secondCopy = folder.appendingPathComponent("继续编辑副本.xlsx")
        try XLSXWriter.write(sheets: [(name: "表", rows: [[.text("原值"), .text("初值")]], formulas: [:])], to: original)
        let renderer = SpreadsheetRenderer()
        let host = SaveSafetyHost()
        _ = try await renderer.makeView(for: FileContext(url: original), host: host)
        defer { renderer.cleanup() }

        renderer.writeCell(row: 0, col: 0, input: "第一处改动")
        let firstSaved = await withCheckedContinuation { result in
            renderer.write(to: firstCopy, reopen: false) { result.resume(returning: $0) }
        }
        #expect(firstSaved)
        #expect(host.opened.isEmpty)
        #expect(renderer.hasUnsavedChanges)
        #expect(try SpreadsheetReader.readXLSX(url: firstCopy).sheets[0].cell(0, 0) == .text("第一处改动"))

        renderer.writeCell(row: 0, col: 1, input: "第二处改动")
        let secondSaved = await withCheckedContinuation { result in
            renderer.write(to: secondCopy, reopen: false) { result.resume(returning: $0) }
        }
        #expect(secondSaved)
        let reopened = try SpreadsheetReader.readXLSX(url: secondCopy)
        #expect(reopened.sheets[0].cell(0, 0) == .text("第一处改动"))
        #expect(reopened.sheets[0].cell(0, 1) == .text("第二处改动"))
        #expect(try SpreadsheetReader.readXLSX(url: original).sheets[0].cell(0, 0) == .text("原值"))
    }

    @Test("从有扩展名的符号链接原位保存，更新实际文件并保留链接与 CSV 格式")
    func savesThroughLinkUsingThePresentedFormat() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("数据")
        let link = folder.appendingPathComponent("数据.csv")
        try Data("编号,名称\n1,旧值\n".utf8).write(to: original)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        let renderer = SpreadsheetRenderer()
        let host = SaveSafetyHost()
        _ = try await renderer.makeView(for: FileContext(url: link), host: host)
        defer { renderer.cleanup() }

        renderer.writeCell(row: 1, col: 1, input: "新值")
        let saved = await withCheckedContinuation { result in renderer.save { result.resume(returning: $0) } }
        #expect(saved)
        #expect(!renderer.hasUnsavedChanges)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == original.path)
        #expect(try SpreadsheetReader.readDelimited(url: original, delimiter: 44).sheets[0].cell(1, 1) == .text("新值"))
    }

    @Test("外部保留原修改日期与长度时也拒绝覆盖")
    func refusesExternalRewriteWithUnchangedModificationDate() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("数据.csv")
        let preservedDate = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("key,value\na,old\n".utf8).write(to: original)
        try FileManager.default.setAttributes([.modificationDate: preservedDate], ofItemAtPath: original.path)
        let renderer = SpreadsheetRenderer()
        let host = SaveSafetyHost()
        _ = try await renderer.makeView(for: FileContext(url: original), host: host)
        defer { renderer.cleanup() }
        renderer.writeCell(row: 1, col: 1, input: "editor")

        let external = Data("key,value\na,new\n".utf8)
        let handle = try FileHandle(forWritingTo: original)
        try handle.write(contentsOf: external)
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: preservedDate], ofItemAtPath: original.path)

        let saved = await withCheckedContinuation { result in renderer.save { result.resume(returning: $0) } }
        #expect(!saved)
        #expect(renderer.hasUnsavedChanges)
        #expect(renderer.sheet.cell(1, 1) == .text("editor"))
        #expect(try Data(contentsOf: original) == external)
    }

    @Test("按内容识别的文本表格原位保存保持原格式，明确另存 Excel 时生成工作簿")
    func detectedDelimitedFile() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("数据")
        let originalText = "id,name,rate\r\n001,old,12.50%\r\n002,next,5.5%"
        try Data(originalText.utf8).write(to: original)
        let renderer = SpreadsheetRenderer()
        let host = SaveSafetyHost()
        _ = try await renderer.makeView(for: FileContext(url: original), host: host)
        defer { renderer.cleanup() }
        renderer.searchText = "12.50%"
        renderer.runSearch()
        await renderer.searchTask?.value
        #expect(renderer.address == "C2")
        renderer.writeCell(row: 1, col: 1, input: "新值")
        let saved = await withCheckedContinuation { result in renderer.save { result.resume(returning: $0) } }
        #expect(saved)
        #expect(try Data(contentsOf: original) == Data(originalText.replacingOccurrences(of: "old", with: "新值").utf8))
        let copy = folder.appendingPathComponent("副本.xlsx")
        let exported = await withCheckedContinuation { result in renderer.write(to: copy, reopen: false) { result.resume(returning: $0) } }
        #expect(exported)
        #expect(try SpreadsheetReader.readXLSX(url: copy).sheets[0].cell(1, 2) == .number(0.125))
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

@MainActor
private final class SaveSafetyHost: RenderHost {
    var window: NSWindow? { nil }
    var notice: Notice?
    var opened: [URL] = []
    func reportProgress(_ fraction: Double?, label: String?) {}
    func requestFallback(from renderer: Renderer, reason: String) {}
    func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) {}
    func rendererDidUpdate() {}
    func open(_ url: URL) { opened.append(url) }
    func openInNewTab(_ url: URL) {}
}
