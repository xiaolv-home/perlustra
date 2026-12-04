import AppKit
import Testing
@testable import PerlustraApp
import PerlustraCore

@MainActor
@Suite("表格粘贴")
struct SpreadsheetClipboardTests {
    @Test("矩形选区拒绝越界粘贴，单个单元格可作为多列粘贴的起点")
    func pasteRespectsExplicitRange() async throws {
        try await withSpreadsheet { renderer, host in
            let start = GridPoint(row: 0, col: 0)
            let end = GridPoint(row: 1, col: 1)
            let text = "10\t20\t30\n40\t50\t60"
            renderer.gridSelect([GridRect(start, end)], active: start, anchor: start)
            renderer.gridPaste(text)
            #expect(host.notice?.text.contains("超出选区") == true)
            #expect(renderer.sheet.cell(0, 0) == .number(1))
            #expect(renderer.sheet.cell(1, 2) == .number(6))
            #expect(!renderer.hasUnsavedChanges)

            renderer.gridSelect([GridRect(start, start)], active: start, anchor: start)
            renderer.gridPaste(text)
            #expect(renderer.sheet.cell(0, 0) == .number(10))
            #expect(renderer.sheet.cell(1, 2) == .number(60))
        }
    }

    @Test("批量粘贴遇到合并区域时保留全部原值，单值仍可填入合并格")
    func pasteDoesNotDropMergedCellPayload() async throws {
        try await withSpreadsheet { renderer, host in
            let first = GridPoint(row: 0, col: 0)
            let mergeAnchor = GridPoint(row: 0, col: 1)
            let merge = MergeRange(r0: 0, c0: 1, r1: 0, c1: 2)
            renderer.doc.merge(merge, sheet: 0)
            renderer.reloadSheet()

            renderer.gridSelect([GridRect(first, first)], active: first, anchor: first)
            renderer.gridPaste("10\t20\t30")
            #expect(host.notice?.text.contains("合并单元格") == true)
            #expect(renderer.sheet.cell(0, 0) == .number(1))
            #expect(renderer.sheet.cell(0, 1) == .number(2))
            #expect(renderer.sheet.merges.contains(merge))

            renderer.gridSelect([GridRect(mergeAnchor, mergeAnchor)], active: mergeAnchor, anchor: mergeAnchor)
            renderer.gridPaste("25")
            #expect(renderer.sheet.cell(0, 1) == .number(25))
            #expect(renderer.sheet.cell(0, 2) == .empty)
            #expect(renderer.sheet.merges.contains(merge))
        }
    }

    @Test("同尺寸合并区域之间粘贴时保留合并")
    func pasteBetweenMatchingMerges() async throws {
        try await withSpreadsheet { renderer, _ in
            let source = GridPoint(row: 0, col: 1), destination = GridPoint(row: 1, col: 1)
            let first = MergeRange(r0: 0, c0: 1, r1: 0, c1: 2)
            let second = MergeRange(r0: 1, c0: 1, r1: 1, c1: 2)
            renderer.doc.merge(first, sheet: 0)
            renderer.doc.merge(second, sheet: 0)
            renderer.doc.format([Sheet.key(0, 2)], sheet: 0, change: .bold(true))
            renderer.reloadSheet()

            renderer.gridSelect([GridRect(source, source)], active: source, anchor: source)
            renderer.gridCopy()
            let text = try #require(renderer.clipboard.string(forType: .string))
            renderer.gridSelect([GridRect(destination, destination)], active: destination, anchor: destination)
            renderer.gridPaste(text)

            #expect(renderer.sheet.cell(1, 1) == .number(2))
            #expect(renderer.sheet.cell(1, 2) == .empty)
            #expect(renderer.sheet.merges.contains(first))
            #expect(renderer.sheet.merges.contains(second))
        }
    }

    @Test("仅粘贴值使用公式结果并保留目标格式")
    func pasteValuesKeepsDestinationFormat() async throws {
        try await withSpreadsheet { renderer, _ in
            let source = GridPoint(row: 0, col: 0), destination = GridPoint(row: 0, col: 1)
            let target = Sheet.key(destination.row, destination.col)
            renderer.doc.format([Sheet.key(source.row, source.col)], sheet: 0, change: .italic(true))
            renderer.doc.format([target], sheet: 0, change: .bold(true))
            renderer.writeCell(row: source.row, col: source.col, input: "=2+3")
            renderer.writeCell(row: destination.row, col: destination.col, input: "=8+1")
            let targetStyle = renderer.sheet.styleID(row: destination.row, column: destination.col)

            renderer.gridSelect([GridRect(source, source)], active: source, anchor: source)
            renderer.gridCopy()
            renderer.gridSelect([GridRect(destination, destination)], active: destination, anchor: destination)
            #expect(renderer.canPasteValues)
            renderer.gridPasteFromClipboard(.values)

            #expect(renderer.sheet.cell(destination.row, destination.col) == .number(5))
            #expect(renderer.sheet.formulas[target] == nil)
            #expect(renderer.sheet.styleID(row: destination.row, column: destination.col) == targetStyle)
            #expect(renderer.sheet.formulas[Sheet.key(source.row, source.col)] == "=2+3")

            var richSource = RichRun(text: "仅值")
            richSource.italic = true
            renderer.doc.apply([CellChange(sheet: 0, row: source.row, col: source.col, value: .text(richSource.text), formula: nil, richText: [richSource])])
            renderer.gridSelect([GridRect(source, source)], active: source, anchor: source)
            renderer.gridCopy()
            renderer.gridSelect([GridRect(destination, destination)], active: destination, anchor: destination)
            renderer.gridPasteFromClipboard(.values)

            #expect(renderer.sheet.cell(destination.row, destination.col) == .text(richSource.text))
            #expect(renderer.sheet.richText[target] == nil)
            #expect(renderer.sheet.styleID(row: destination.row, column: destination.col) == targetStyle)
        }
    }

    @Test("仅粘贴格式保留公式、富文本且可以写入常规格式")
    func pasteFormatsKeepsDestinationFormula() async throws {
        try await withSpreadsheet { renderer, _ in
            let source = GridPoint(row: 0, col: 0), plain = GridPoint(row: 1, col: 0), destination = GridPoint(row: 0, col: 1)
            let target = Sheet.key(destination.row, destination.col)
            renderer.doc.format([Sheet.key(source.row, source.col)], sheet: 0, change: .bold(true))
            renderer.writeCell(row: destination.row, col: destination.col, input: "=8+1")
            let sourceStyle = renderer.sheet.styleID(row: source.row, column: source.col)
            @MainActor func pasteFormat(from cell: GridPoint) {
                renderer.gridSelect([GridRect(cell, cell)], active: cell, anchor: cell)
                renderer.gridCopy()
                renderer.gridSelect([GridRect(destination, destination)], active: destination, anchor: destination)
                #expect(renderer.canPasteFormats)
                renderer.gridPasteFromClipboard(.formats)
            }

            pasteFormat(from: source)
            #expect(renderer.sheet.styleID(row: destination.row, column: destination.col) == sourceStyle)
            #expect(renderer.sheet.cell(destination.row, destination.col) == .number(9))
            #expect(renderer.sheet.formulas[target] == "=8+1")

            pasteFormat(from: plain)
            #expect(renderer.sheet.styleID(row: destination.row, column: destination.col) == 0)
            #expect(renderer.sheet.cell(destination.row, destination.col) == .number(9))
            #expect(renderer.sheet.formulas[target] == "=8+1")

            var richDestination = RichRun(text: "保留文字")
            richDestination.underline = true
            renderer.doc.apply([
                CellChange(sheet: 0, row: destination.row, col: destination.col, value: .text(richDestination.text), formula: nil, richText: [richDestination])
            ])
            pasteFormat(from: source)
            #expect(renderer.sheet.cell(destination.row, destination.col) == .text(richDestination.text))
            #expect(renderer.sheet.richText[target] == [richDestination])
            #expect(renderer.sheet.styleID(row: destination.row, column: destination.col) == sourceStyle)
        }
    }

    @Test("外部剪贴板可粘贴成值，公式文本不执行，旧格式不复用")
    func pasteExternalValuesAsLiterals() async throws {
        try await withSpreadsheet { renderer, _ in
            let source = GridPoint(row: 0, col: 0)
            let target = GridPoint(row: 1, col: 0)
            renderer.gridSelect([GridRect(source, source)], active: source, anchor: source)
            renderer.gridCopy()
            #expect(renderer.canPasteFormats)
            renderer.clipboard.clearContents()
            #expect(renderer.clipboard.setString("=2+3\t0042", forType: .string))

            renderer.gridSelect([GridRect(target, target)], active: target, anchor: target)
            #expect(!renderer.canPasteFormats)
            #expect(renderer.canPasteValues)
            renderer.gridPasteFromClipboard(.values)
            #expect(renderer.sheet.cell(1, 0) == .text("=2+3"))
            #expect(renderer.sheet.cell(1, 1) == .text("0042"))
            #expect(renderer.sheet.formulas[Sheet.key(1, 0)] == nil)
        }
    }

    private func withSpreadsheet(_ test: (SpreadsheetRenderer, ClipboardTestHost) throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("粘贴.xlsx")
        try XLSXWriter.write(
            sheets: [(name: "数据", rows: [[.number(1), .number(2), .number(3)], [.number(4), .number(5), .number(6)]], formulas: [:])], to: url)
        let renderer = SpreadsheetRenderer(), host = ClipboardTestHost()
        renderer.clipboard = NSPasteboard.withUniqueName()
        defer { renderer.clipboard.releaseGlobally(); renderer.cleanup() }
        _ = try await renderer.makeView(for: FileContext(url: url), host: host)
        try test(renderer, host)
    }
}

@MainActor
private final class ClipboardTestHost: RenderHost {
    var window: NSWindow? { nil }
    var notice: Notice?
    func reportProgress(_ fraction: Double?, label: String?) {}
    func requestFallback(from renderer: Renderer, reason: String) {}
    func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) { notice = Notice(text: text, style: style, action: action) }
    func rendererDidUpdate() {}
    func open(_ url: URL) {}
    func openInNewTab(_ url: URL) {}
}
