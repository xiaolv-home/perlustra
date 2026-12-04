import Foundation
import Testing
@testable import PerlustraCore

struct WorksheetRenameTests {
    @Test("重命名只修改表名限定符，保留外部链接、文本、结构化引用和原单元格地址")
    func rewritesQualifiersOnly() {
        let names = WorksheetNameReferences(renamed: ["Data": "新表 O'Brien"])
        let formula = "=SUM(data!$A$1,Data!A1:Data!A3,'Data'!LocalName,Data:June!A1,'July:Data'!A1)"
        let expected = "=SUM('新表 O''Brien'!$A$1,'新表 O''Brien'!A1:'新表 O''Brien'!A3,'新表 O''Brien'!LocalName,'新表 O''Brien:June'!A1,'July:新表 O''Brien'!A1)"
        #expect(names.rewrite(formula) == expected)
        let unaffected = "=IF(\"Data!A1\"=\"\"\"Data!B1\",[2]Data!A2,'[other.xlsx]Data'!A2)+Table1[[#Data],[Data!A2]]+#REF!"
        #expect(names.rewrite(unaffected) == unaffected)
    }

    @Test("工作表改名后保存，保留名称引用、单元格公式属性和后续编辑")
    func xlsxRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let base = folder.appendingPathComponent("工作簿.xlsx")
        try XLSXWriter.write(
            sheets: [
                (name: "Data", rows: [[.number(22)]], formulas: [:]),
                (name: "Report", rows: [[.number(22), .number(22)]], formulas: [0: "=Data!$A$1", 1: "=Data!A1"]),
            ], to: base)
        try addReferenceMetadata(to: base, in: folder)

        var document = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: base))
        #expect(throws: SaveError.self) { try document.renameWorksheet(at: 0, to: "REPORT") }
        #expect(throws: SaveError.self) { try document.renameWorksheet(at: 0, to: "错误:名称") }
        #expect(!document.hasChanges)

        let changed = try document.renameWorksheet(at: 0, to: "门店 O'Brien")
        #expect(changed)
        #expect(document.hasChanges)
        #expect(document.workbook.sheets[1].formulas[0] == "='门店 O''Brien'!$A$1")
        #expect(document.workbook.sheets[1].cell(0, 0) == .number(22))
        _ = try document.write(to: base, base: base, sheet: 0)
        let opened = try SpreadsheetReader.readXLSX(url: base)
        #expect(opened.sheets.map(\.name) == ["门店 O'Brien", "Report"])
        #expect(opened.sheets[1].formulas[0] == "='门店 O''Brien'!$A$1")
        let bookXML = try part("xl/workbook.xml", from: base)
        let range = try #require(bookXML.rootElement()?.child("definedNames")?.child("definedName"))
        #expect(range.attr("name") == "TotalRange")
        #expect(range.stringValue == "'门店 O''Brien'!$A$1")
        let reportXML = try part("xl/worksheets/sheet2.xml", from: base)
        let arrayFormula = try #require(reportXML.rootElement()?.child("sheetData")?.child("row")?.child("c")?.child("f"))
        #expect(arrayFormula.attr("t") == "array")
        #expect(arrayFormula.attr("ref") == "A1")

        document.markSaved()
        #expect(!document.hasChanges)
        _ = try document.renameWorksheet(at: 0, to: "最终")
        document.perform([.insertRows(at: 0, count: 1)], sheet: 0)
        _ = try document.write(to: base, base: base, sheet: 0)
        #expect(try SpreadsheetReader.readXLSX(url: base).sheets[1].formulas[1] == "='最终'!A2")
        let finalBook = try part("xl/workbook.xml", from: base)
        #expect(finalBook.rootElement()?.child("definedNames")?.child("definedName")?.stringValue == "'最终'!$A$2")
    }

    private func addReferenceMetadata(to book: URL, in folder: URL) throws {
        let work = folder.appendingPathComponent("parts", isDirectory: true)
        let data = try ArchiveReader.extractAll(url: book) { _ in true }
        for (path, part) in data where !path.hasSuffix("/") {
            let url = work.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if path == "xl/workbook.xml" {
                let xml = String(decoding: part, as: UTF8.self)
                let names = "<definedNames><definedName name=\"TotalRange\">Data!$A$1</definedName></definedNames>"
                try xml.replacingOccurrences(of: "<calcPr", with: names + "<calcPr").write(to: url, atomically: true, encoding: .utf8)
            } else if path == "xl/worksheets/sheet2.xml" {
                let xml = String(decoding: part, as: UTF8.self)
                try xml.replacingOccurrences(of: "<f>Data!$A$1</f>", with: "<f t=\"array\" ref=\"A1\">Data!$A$1</f>")
                    .write(to: url, atomically: true, encoding: .utf8)
            } else {
                try part.write(to: url)
            }
        }
        try Zip.pack(directory: work, to: book)
    }

    private func part(_ path: String, from workbook: URL) throws -> XMLDocument {
        let data = try ArchiveReader.extractAll(url: workbook) { $0 == path }
        return try XMLDocument(data: #require(data[path]), options: [.nodeLoadExternalEntitiesNever])
    }
}
