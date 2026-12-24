import AppKit
import Testing
@testable import PerlustraApp
import PerlustraCore

@MainActor
@Suite("表格编辑器")
struct SpreadsheetSelectionEditingTests {
    @Test("从空工作表输入，跳过隐藏行列批量改格式，粘贴与填充可整步撤销")
    func selectionRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("表格.xlsx")
        try XLSXWriter.write(sheets: [(name: "数据", rows: [], formulas: [:])], to: url)
        let r = SpreadsheetRenderer(), host = EditTestHost()
        r.clipboard = NSPasteboard.withUniqueName()
        defer { r.clipboard.releaseGlobally(); r.cleanup() }
        _ = try await r.makeView(for: FileContext(url: url), host: host)
        #expect(r.gridEditable)
        #expect(!r.hasUnsavedChanges)
        r.history.groupsByEvent = false
        func edit(_ action: () -> Void) { r.history.beginUndoGrouping(); action(); r.history.endUndoGrouping() }
        func point(_ row: Int, _ col: Int) -> GridPoint { GridPoint(row: row, col: col) }
        func select(_ a: GridPoint, _ b: GridPoint) { r.gridSelect([GridRect(a, b)], active: a, anchor: a) }
        let a = point(0, 0)
        select(a, a)
        edit { r.gridPaste("门店,备注\t占比\t备注\n甲\t0.25\t\"第一行\n第二行\"\n乙\t0.5\t测试") }
        #expect(r.sheet.cell(0, 0) == .text("门店,备注"))
        #expect(r.sheet.cell(1, 2) == .text("第一行\n第二行"))
        select(point(1, 1), point(1, 1))
        edit { r.sortSelection(ascending: false) }
        #expect(r.sheet.cell(0, 1) == .number(0.5))
        r.history.undo()
        #expect(r.sheet.cell(1, 1) == .number(0.25))
        edit { r.hideColumns([1]) }
        r.gridSelect([GridRect(a, point(1, 2)), GridRect(point(1, 2), point(1, 2))], active: a, anchor: a)
        edit { r.applyFormat(.bold(true)) }
        #expect(r.workbook.style(0, 1, 2)?.bold == true)
        #expect(r.workbook.style(0, 1, 1)?.bold != true)
        #expect(r.stats.nonEmpty == 4)
        r.history.undo()
        #expect(r.workbook.style(0, 1, 2)?.bold != true)
        r.history.redo()
        edit { r.writeCell(row: 1, col: 2, input: "=B2*$B$2") }
        select(point(1, 2), point(2, 2))
        edit { r.fillSelection(down: true) }
        #expect(r.sheet.formulas[Sheet.key(2, 2)] == "=B3*$B$2")
        #expect(r.workbook.style(0, 2, 2)?.bold == true)
        select(point(1, 2), point(1, 2))
        r.gridCopy()
        edit { _ = r.addWorksheet(named: "核对") }
        select(point(2, 2), point(2, 2))
        edit { r.gridPaste(r.clipboard.string(forType: .string) ?? "") }
        #expect(r.sheet.formulas[Sheet.key(2, 2)] == "=B3*$B$2")
        edit { r.writeCell(row: 1, col: 1, input: "4") }
        select(point(2, 1), point(2, 1))
        r.updateFormulaInput("")
        #expect(r.formulaDraft == nil)
        r.updateFormulaInput("3")
        #expect(r.formulaDraft != nil)
        r.history.beginUndoGrouping()
        let saved = await withCheckedContinuation { continuation in
            r.save { continuation.resume(returning: $0) }
            r.history.endUndoGrouping()
        }
        #expect(saved)
        #expect(!r.dirty)
        let wb = try SpreadsheetReader.readXLSX(url: url)
        #expect(wb.sheets.map(\.name) == ["数据", "核对"])
        #expect(wb.sheets[1].cell(2, 2) == .number(12))
        #expect(wb.style(1, 2, 2)?.bold == true)
        #expect(wb.sheets[0].hiddenColumns.contains(1))
        select(point(2, 2), point(2, 2))
        edit { r.applyFormat(.italic(true)) }
        let again = await withCheckedContinuation { continuation in r.save { continuation.resume(returning: $0) } }
        #expect(again)
        #expect(try SpreadsheetReader.readXLSX(url: url).style(1, 2, 2)?.italic == true)
    }

    @Test("自动求和可保存公式，不覆盖有内容的结果单元格")
    func autoSumRoundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("xlsx")
        defer { try? FileManager.default.removeItem(at: url) }
        try XLSXWriter.write(
            sheets: [
                (
                    name: "明细", rows: [[.text("数量")], [.number(3), .number(8), .number(2)], [.number(4)], [], [.number(50)]],
                    formulas: [:]
                )
            ], to: url
        )
        let r = SpreadsheetRenderer(), host = EditTestHost()
        _ = try await r.makeView(for: FileContext(url: url), host: host)
        defer { r.cleanup() }
        r.history.groupsByEvent = false
        func sum(_ address: String) {
            #expect(r.goToAddress(address))
            r.history.beginUndoGrouping()
            r.autoSum()
            r.history.endUndoGrouping()
        }
        sum("A4")
        #expect(r.sheet.formulas[Sheet.key(3, 0)] == "=SUM(A2:A3)")
        #expect(r.sheet.cell(3, 0) == .number(7))
        r.history.undo()
        #expect(r.sheet.cell(3, 0).isEmpty)
        sum("A2:A3")
        #expect(r.address == "A4")
        sum("B2:C2")
        #expect(r.address == "D2")
        #expect(r.sheet.cell(1, 3) == .number(10))
        sum("A3")
        #expect(host.notice?.text.contains("空") == true)
        #expect(r.sheet.cell(2, 0) == .number(4))
        sum("A4")
        #expect(r.sheet.formulas[Sheet.key(3, 0)] == "=SUM(A2:A3)")
        let saved = await withCheckedContinuation { continuation in r.save { continuation.resume(returning: $0) } }
        #expect(saved)
        let savedSheet = try SpreadsheetReader.readXLSX(url: url).sheets[0]
        #expect(savedSheet.formulas[Sheet.key(1, 3)] == "=SUM(B2:C2)")
        #expect(savedSheet.formulas[Sheet.key(3, 0)] == "=SUM(A2:A3)")
        #expect(savedSheet.cell(1, 3) == .number(10))
        #expect(savedSheet.cell(3, 0) == .number(7))
    }

    @Test("低缩放下按原尺寸编辑普通与合并单元格，退出编辑时保存或取消")
    func editMultilineMergedCellAtLowZoom() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("多行.xlsx")
        let original = "第一行\n第二行\n第三行📊"
        try XLSXWriter.write(
            sheets: [(name: "说明", rows: [[.text(original)], [.empty, .empty, .text("备注")], [.empty, .empty, .number(7)]], formulas: [:])],
            to: url)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 440), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = EditTestHost()
        host.window = window
        let r = SpreadsheetRenderer()
        window.contentView = try await r.makeView(for: FileContext(url: url), host: host)
        defer { r.cleanup(); window.close() }
        #expect(r.gridEditable)
        #expect(!r.hasUnsavedChanges)
        r.doc.workbook.sheets[0].merges = [MergeRange(r0: 0, c0: 0, r1: 1, c1: 1)]
        r.doc.setRowHeight(30, sheet: 0, row: 0, persist: false)
        r.doc.setRowHeight(28, sheet: 0, row: 1, persist: false)
        r.query.headerRowIndex = 0
        r.reloadSheet()
        r.setZoom(0.4)
        window.contentView?.layoutSubtreeIfNeeded()
        let (numberPane, numberCell) = try #require(r.grid.editorHost(row: 2, col: 2))
        r.gridBeginEdit(GridPoint(row: 2, col: 2), typed: nil)
        let numberEditor = try #require(r.editor)
        let numberLook = r.look(2, 2, value: .number(7), colorOverride: nil)
        #expect(r.grid.convert(numberEditor.bounds, from: numberEditor) == r.grid.convert(numberCell, from: numberPane))
        #expect(numberEditor.input.alignment == .right)
        #expect(numberEditor.input.selectedRange() == NSRange(location: 1, length: 0))
        #expect(numberEditor.input.font == numberLook.font)
        r.endEditing(commit: false)
        #expect(!r.hasUnsavedChanges)

        let merged = try #require(r.cellArea(row: 0, col: 0))
        let (mergePane, mergeAnchor) = try #require(r.grid.editorHost(row: 0, col: 0))
        r.gridBeginEdit(GridPoint(row: 1, col: 1), typed: nil)
        let editor = try #require(r.editor)
        let expected = r.grid.convert(NSRect(origin: mergeAnchor.origin, size: merged.size), from: mergePane)
        #expect(r.grid.convert(editor.bounds, from: editor) == expected)
        #expect(window.firstResponder === editor.input)
        #expect(editor.input.string == original)
        #expect(editor.input.selectedRange() == NSRange(location: original.utf16.count, length: 0))
        #expect(!r.hasUnsavedChanges)
        #expect(editor.input.font?.pointSize == r.look(0, 0, value: .text(original), colorOverride: nil).font.pointSize)
        #expect(expected.maxY > r.grid.frozen.frame.maxY)
        let layout = try #require(editor.input.layoutManager)
        let container = try #require(editor.input.textContainer)
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(for: container)
        var lines = 0
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, _ in lines += 1 }
        #expect(lines == 3)
        #expect(editor.input.visibleRect.height >= layout.usedRect(for: container).height)
        editor.input.string = "取消的修改"
        editor.textDidChange(Notification(name: NSText.didChangeNotification))
        #expect(r.hasUnsavedChanges)
        #expect(r.reportedUnsavedChanges)
        #expect(editor.textView(editor.input, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(r.editor == nil)
        #expect(r.sheet.cell(0, 0) == .text(original))
        #expect(!r.hasUnsavedChanges)

        r.gridBeginEdit(GridPoint(row: 0, col: 0), typed: nil)
        let next = try #require(r.editor)
        let updated = "新一行\n保留换行"
        next.input.string = updated
        #expect(next.textView(next.input, doCommandBy: #selector(NSResponder.insertTab(_:))))
        #expect(r.editor == nil)
        #expect(r.sheet.cell(0, 0) == .text(updated))
        #expect(r.active == GridPoint(row: 0, col: 2))

        r.gridBeginEdit(GridPoint(row: 0, col: 0), typed: nil)
        let last = try #require(r.editor)
        last.input.string = original
        window.makeFirstResponder(r.grid)
        #expect(r.editor == nil)
        #expect(r.sheet.cell(0, 0) == .text(original))
    }

    @Test("跨列合并标题下选 F 只选中 F，复制和批量编辑不改变合并标题")
    func columnSelectionThroughMergedTitles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("月报.xlsx")
        let headings: [CellValue] = [.text("开店数量明细")]
        let values = (1...17).map { CellValue.number(Double($0)) }
        let secondHeading: [CellValue] = Array(repeating: .empty, count: 5) + [.text("分区小计")]
        try XLSXWriter.write(sheets: [(name: "明细", rows: [headings, values, secondHeading], formulas: [:])], to: url)
        var doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: url))
        doc.merge(MergeRange(r0: 0, c0: 0, r1: 0, c1: 16), sheet: 0)
        doc.merge(MergeRange(r0: 2, c0: 5, r1: 2, c1: 7), sheet: 0)
        _ = try doc.write(to: url, base: url, sheet: 0)

        let r = SpreadsheetRenderer(), host = EditTestHost()
        r.clipboard = NSPasteboard.withUniqueName()
        defer { r.clipboard.releaseGlobally(); r.cleanup() }
        _ = try await r.makeView(for: FileContext(url: url), host: host)
        r.gridHeaderClicked(column: 5, extend: false)
        #expect(r.selectedColumns == [5])
        #expect(!r.gridColumnHeader(4).selected)
        #expect(r.gridColumnHeader(5).selected)
        #expect(r.active == GridPoint(row: 0, col: 5))
        #expect(!r.canEditActiveCell)
        #expect(r.stats.sum == 6)
        #expect(!r.canUnmergeSelection)

        r.gridCopy()
        let copied = try #require(r.clipboard.string(forType: .string))
        let fields = CSVParser.parse(copied, delimiter: "\t")
        #expect(fields.prefix(3).map { $0.first } == ["", "6", ""])
        #expect(!copied.contains("\t"))
        r.clipboard.clearContents()

        r.gridPaste("33\t44")
        #expect(!r.hasUnsavedChanges)
        #expect(r.sheet.cell(1, 5) == .number(6))
        r.applyFormat(.bold(true))
        #expect(r.workbook.style(0, 1, 5)?.bold == true)
        #expect(r.workbook.style(0, 1, 4)?.bold != true)
        #expect(r.workbook.style(0, 2, 5)?.bold != true)
        r.gridClearSelection()
        #expect(r.sheet.cell(1, 5).isEmpty)
        #expect(r.sheet.cell(1, 6) == .number(7))
        #expect(r.sheet.cell(2, 5) == .text("分区小计"))

        r.gridHeaderClicked(column: 6, extend: true)
        #expect(r.selectedColumns == [5, 6])
        let newCell = GridPoint(row: 1, col: 8)
        r.gridSelect(r.rects + [GridRect(newCell, newCell)], active: newCell, anchor: newCell)
        #expect(r.selectedColumns == [5, 6, 8])
        let titleCell = GridPoint(row: 0, col: 5)
        r.gridSelect([GridRect(titleCell, titleCell)], active: titleCell, anchor: titleCell)
        #expect(r.selectedColumns == Set(0...16))
        #expect(r.active == GridPoint(row: 0, col: 0))
    }

    @Test("换关键词后快捷键使用新结果，反向查找正确回绕，地址栏可定位范围")
    func searchAndGoTo() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("xlsx")
        defer { try? FileManager.default.removeItem(at: url) }
        try XLSXWriter.write(
            sheets: [(name: "明细", rows: [[.text("甲")], [.text("编号-乙")], [.text("甲")], [.text("乙")], [.text("编号-12345")]], formulas: [:])],
            to: url
        )
        let r = SpreadsheetRenderer(), host = EditTestHost()
        _ = try await r.makeView(for: FileContext(url: url), host: host)
        defer { r.cleanup() }
        #expect(r.goToAddress("$A$2:A3"))
        #expect(r.address == "A2")
        #expect(r.rects.first?.r1 == 2)
        r.searchText = "甲"
        r.runSearch(backwards: true)
        await r.searchTask?.value
        #expect(r.address == "A1")
        r.findNext(-1)
        #expect(r.address == "A3")
        r.searchText = "乙"
        #expect(r.matchList.isEmpty)
        r.findNext(1)
        await r.searchTask?.value
        #expect(r.address == "A4")
        #expect(!r.goToAddress("XFE1"))
        #expect(r.address == "A4")
        r.searchText = " 编号- "
        r.replaceText(with: "", all: true)
        #expect(r.sheet.cell(1, 0) == .text("乙"))
        #expect(r.sheet.cell(4, 0) == .text("12345"))
    }

    @Test("源工作簿被外部替换时拒绝覆盖，保留未保存的改动")
    func refusesToOverwriteExternallyModifiedWorkbook() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("工作簿.xlsx")
        try XLSXWriter.write(sheets: [(name: "表", rows: [[.text("原值")]], formulas: [:])], to: url)
        let r = SpreadsheetRenderer(), host = EditTestHost()
        _ = try await r.makeView(for: FileContext(url: url), host: host)
        defer { r.cleanup() }
        r.writeCell(row: 0, col: 0, input: "待保存")
        try XLSXWriter.write(sheets: [(name: "表", rows: [[.text("其他程序修改")]], formulas: [:])], to: url)
        let saved = await withCheckedContinuation { result in r.saveChanges { result.resume(returning: $0) } }
        #expect(!saved)
        #expect(r.hasUnsavedChanges)
        #expect(r.sheet.cell(0, 0) == .text("待保存"))
        #expect(try SpreadsheetReader.readXLSX(url: url).sheets[0].cell(0, 0) == .text("其他程序修改"))
        #expect(host.notice?.text.contains("原文件已被其他程序修改") == true)
    }
    @Test("公式栏提交导致重新排序时，点击仍然选中原来的工作表记录")
    func selectionSurvivesFormulaCommit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("排序.xlsx")
        let rows: [[CellValue]] = [[.text("名称"), .text("数量")], [.text("甲"), .number(10)], [.text("乙"), .number(20)], [.text("丙"), .number(30)]]
        try XLSXWriter.write(sheets: [(name: "数据", rows: rows, formulas: [:]), (name: "另一页", rows: rows, formulas: [:])], to: url)
        let r = SpreadsheetRenderer(), host = EditTestHost()
        _ = try await r.makeView(for: FileContext(url: url), host: host)
        defer { r.cleanup() }
        r.history.groupsByEvent = false
        func edit(_ action: () -> Void) {
            r.history.beginUndoGrouping()
            action()
            r.history.endUndoGrouping()
        }
        func select(_ row: Int) {
            let p = GridPoint(row: row, col: 1)
            r.gridSelect([GridRect(p, p)], active: p, anchor: p)
        }
        edit {
            r.setHeaderRow(true); r.sort(column: 1, ascending: true)
        }
        select(1)
        #expect(r.address == "B2")
        r.updateFormulaInput("100")
        edit { select(2) }
        #expect(r.address == "B3")
        #expect(r.formulaText == "20")
        #expect(r.sheet.cell(1, 1) == .number(100))
        r.updateFormulaInput("200")
        edit { r.switchSheet(1) }
        #expect(r.workbook.sheets[0].cell(2, 1) == .number(200))
        #expect(r.sheet.cell(2, 1) == .number(20))
        r.switchSheet(0)
        edit { r.clearFilters() }
        select(2)
        r.insertRows(below: true)
        #expect(r.sheet.rows.count == 5)
        r.history.undo()
        #expect(r.sheet.rows.count == 4)
        #expect(r.sheet.cell(1, 1) == .number(100))
        #expect(r.sheet.cell(2, 1) == .number(200))
        #expect(r.hasUnsavedChanges)
        r.history.redo()
        #expect(r.sheet.rows.count == 5)
        r.history.undo()
        r.history.removeAllActions()
        edit { r.sort(column: 1, ascending: false) }
        r.switchSheet(1)
        select(1)
        r.updateFormulaInput("未提交")
        r.history.undo()
        #expect(r.sheetIndex == 0)
        #expect(r.formulaDraft == nil)
        #expect(r.workbook.sheets[1].cell(1, 1) == .number(10))
        #expect(r.sheet.cell(1, 1) == .number(100))
    }

    @Test("公式提交后多行选择按实际行映射，筛选掉的行不会误选")
    func selectionRowMapping() {
        let start = GridPoint(row: 1, col: 2), end = GridPoint(row: 3, col: 4)
        let (rects, active, anchor) = SpreadsheetRenderer.selectionAfterRowChange(
            [GridRect(start, end)], active: end, anchor: start,
            before: [0, 1, 2, 3, 4], after: [0, 3, 4, 1])
        #expect(
            rects == [
                GridRect(GridPoint(row: 1, col: 2), GridPoint(row: 1, col: 4)),
                GridRect(GridPoint(row: 3, col: 2), GridPoint(row: 3, col: 4)),
            ])
        #expect(active == GridPoint(row: 1, col: 4))
        #expect(anchor == GridPoint(row: 3, col: 2))
    }

}

@MainActor
private final class EditTestHost: RenderHost {
    weak var window: NSWindow?
    var notice: Notice?
    func reportProgress(_ fraction: Double?, label: String?) {}
    func requestFallback(from renderer: Renderer, reason: String) {}
    func showNotice(_ text: String, style: NoticeStyle, action: NoticeAction?) { notice = Notice(text: text, style: style, action: action) }
    func rendererDidUpdate() {}
    func open(_ url: URL) {}
    func openInNewTab(_ url: URL) {}
}
