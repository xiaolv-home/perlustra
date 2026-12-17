import Foundation
import Testing
@testable import PerlustraCore

struct SpreadsheetInputReliabilityTests {
    @Test func numericInputAndWritePreservePrecision() throws {
        let value = 1234.123456789
        #expect(CellValue.parseNumber(CellValue.number(value).editText) == value)
        #expect(CellValue.infer("1,2") == .text("1,2"))
        #expect(CellValue.parseNumber("¥ 1,234.50") == 1234.5)
        #expect(CellValue.parseNumber("1.00,0") == nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("csv")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try CSVWriter.write(rows: [[.number(value)]], format: .init(delimiter: 44, encoding: .utf8, bom: false, crlf: false), to: file)
        let reloaded = try SpreadsheetReader.readDelimited(url: file, delimiter: 44)
        #expect(reloaded.sheets[0].cell(0, 0) == .number(value))
    }

    @Test func timeOnlyAndDateTimesKeepSeconds() throws {
        let serial = try #require(CellValue.parseDate("2026-12-04 14:52:33"))
        #expect(CellValue.date(serial).editText == "2026-12-04 14:52:33")
        #expect(CellValue.parseDate("14:52:33") == Double(14 * 3600 + 52 * 60 + 33) / 86400)
        #expect(CellValue.parseDate("14:70") == nil)
    }

    @Test("工作表、共享文本、样式、关系及工作簿目录被截断时拒绝编辑")
    func truncatedParts() throws {
        let folder = TestTemp.dir("truncated-parts")
        let pkg = folder.appendingPathComponent("package")
        let parts = [
            "xl/workbook.xml": #"<workbook><sheets><sheet name="表" id="1"/></sheets></workbook>"#,
            "xl/_rels/workbook.xml.rels": #"<Relationships><Relationship Id="1" Target="worksheets/sheet1.xml"/></Relationships>"#,
            "xl/worksheets/sheet1.xml": #"<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c></row></sheetData></worksheet>"#,
            "xl/sharedStrings.xml": "<sst><si><t>文字</t></si></sst>",
            "xl/styles.xml": "<styleSheet><cellXfs/></styleSheet>",
        ]
        for (path, xml) in parts {
            let file = pkg.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(xml.utf8).write(to: file)
        }
        let valid = folder.appendingPathComponent("valid.xlsx")
        try Zip.pack(directory: pkg, to: valid)
        let book = try SpreadsheetReader.readXLSX(url: valid)
        try book.requireCompleteContent()
        #expect(book.sheets[0].cell(0, 0) == .text("文字"))
        for (path, xml) in parts {
            let file = pkg.appendingPathComponent(path)
            try Data(xml.utf8.dropLast(3)).write(to: file)
            let invalid = folder.appendingPathComponent(file.lastPathComponent + ".xlsx")
            try Zip.pack(directory: pkg, to: invalid)
            #expect(throws: SpreadsheetError.self) { try SpreadsheetReader.readXLSX(url: invalid) }
            try Data(xml.utf8).write(to: file)
        }
    }

    @Test func boundsAndMalformedWorksheets() throws {
        #expect(MergeRange.cellRef("$XFD$1048576")?.col == 16383)
        #expect(MergeRange.cellRef("XFE1") == nil)
        #expect(MergeRange.parse("A0:B2") == nil)
        #expect(Sheet.columnIndex(String(repeating: "Z", count: 150)) == nil)
        let parser = SheetXMLParser(shared: ["有效"], dateStyles: [])
        parser.run(
            Data(
                """
                <worksheet><sheetViews><sheetView><pane state="frozen" ySplit="nan"/></sheetView></sheetViews>
                <sheetData><row r="1"><c r="A1" t="s"><v>-1</v></c><c r="B1" t="s"><v>0</v></c></row></sheetData></worksheet>
                """.utf8))
        let sheet = parser.makeSheet(name: "表")
        #expect(sheet.cell(0, 0).isEmpty)
        #expect(sheet.cell(0, 1) == .text("有效"))
        #expect(sheet.frozenRows == 0)
    }
}
