import Foundation
import Testing
@testable import PerlustraCore

@Suite("Excel 冻结行")
struct SpreadsheetFrozenRowsTests {
    @Test("无视图的文件冻结后可重开，解冻保留显式空视图")
    func addAndRemovePane() throws {
        let file = TestTemp.dir("freeze").appendingPathComponent("freeze.xlsx")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rows: [[CellValue]] = [[.text("项目")], [.number(2)], [.number(3)]]
        try XLSXWriter.write(sheets: [(name: "数据", rows: rows, formulas: [:])], to: file)

        var doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: file))
        #expect(!doc.workbook.sheets[0].hasSheetView)
        let changed = doc.setFrozenRows(1, sheet: 0)
        #expect(changed && doc.hasChanges)
        try doc.write(to: file, base: file, sheet: 0)

        doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: file))
        #expect(doc.workbook.sheets[0].hasSheetView)
        #expect(doc.workbook.sheets[0].frozenRows == 1)
        #expect(doc.workbook.sheets[0].rows == rows)
        let unchanged = doc.setFrozenRows(1, sheet: 0)
        #expect(!unchanged && !doc.hasChanges)

        doc.setFrozenRows(0, sheet: 0)
        try doc.write(to: file, base: file, sheet: 0)
        let result = try SpreadsheetReader.readXLSX(url: file).sheets[0]
        #expect(result.hasSheetView)
        #expect(result.frozenRows == 0)
        #expect(result.rows == rows)
    }

    @Test("取消冻结行保留文件原有的冻结列")
    func preserveColumns() throws {
        let source = StructureTests.fixture.deletingLastPathComponent().appendingPathComponent("from-numbers.xlsx")
        let output = TestTemp.dir("unfreeze").appendingPathComponent("unfreeze.xlsx")
        defer { try? FileManager.default.removeItem(at: output.deletingLastPathComponent()) }
        var doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: source))
        try #require(doc.workbook.sheets[0].frozenRows == 2)
        try #require(doc.workbook.sheets[0].frozenColumns == 1)
        doc.setFrozenRows(0, sheet: 0)
        try doc.write(to: output, base: source, sheet: 0)

        let result = try SpreadsheetReader.readXLSX(url: output).sheets[0]
        #expect(result.frozenRows == 0)
        #expect(result.frozenColumns == 1)
        #expect(result.rows == doc.workbook.sheets[0].rows)
        try StructureTests().openpyxlCheck(output)
    }

    @Test("修改带命名空间前缀的主视图时保留其他视图和数据")
    func prefixedWorksheet() throws {
        let xml = """
            <x:worksheet xmlns:x="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
            <x:sheetViews><x:sheetView workbookViewId="0" zoomScale="90"/><x:sheetView workbookViewId="1">
            <x:pane ySplit="5" topLeftCell="A6" state="frozen"/>
            </x:sheetView></x:sheetViews>
            <x:sheetData><x:row r="1"><x:c r="A1"><x:v>42</x:v></x:c></x:row></x:sheetData>
            </x:worksheet>
            """
        let patched = try XLSXPaneWriter.freezeRows(2, in: xml, prefix: "x:")
        #expect(patched.contains(#"zoomScale="90""#))
        #expect(patched.contains(#"ySplit="5""#))
        #expect(patched.contains(#"<x:sheetData><x:row r="1"><x:c r="A1"><x:v>42</x:v></x:c></x:row></x:sheetData>"#))
        let parser = SheetXMLParser(shared: [], dateStyles: [])
        parser.run(Data(patched.replacingOccurrences(of: "x:", with: "").utf8))
        let sheet = parser.makeSheet(name: "数据")
        #expect(sheet.frozenRows == 2)
        #expect(sheet.zoomScale == 90)
    }
}
