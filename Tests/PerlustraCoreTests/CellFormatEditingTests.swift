import Foundation
import Testing
@testable import PerlustraCore

@Suite("Excel 格式编辑")
struct CellFormatEditingTests {
    @Test("多选单元格分属性修改、插行移动、原位连续保存")
    func editAndReopen() throws {
        let source = WriterTests.fixtures.appendingPathComponent("office/report-styled.xlsx")
        let url = WriterTests().temp("formats.xlsx")
        try FileManager.default.copyItem(at: source, to: url)
        var document = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: url))
        let cells: Set<Int> = [Sheet.key(2, 3), Sheet.key(3, 3), Sheet.key(2, 0)]
        let old = document.workbook.style(0, 2, 3)
        let applied = document.format(cells, sheet: 0, change: .italic(true))
        #expect(applied)
        let count = document.workbook.styles.count
        let repeated = document.format(cells, sheet: 0, change: .italic(true))
        #expect(!repeated)
        #expect(document.workbook.styles.count == count)
        document.format(cells, sheet: 0, change: .wrap(true))
        document.perform([.insertRows(at: 2, count: 1)], sheet: 0)
        _ = try document.write(to: url, base: url, sheet: 0)
        var read = try SpreadsheetReader.readXLSX(url: url)
        #expect(read.style(0, 3, 3)?.italic == true)
        #expect(read.style(0, 3, 3)?.wrap == true)
        #expect(read.style(0, 3, 3)?.numberFormat == old?.numberFormat)
        #expect(read.style(0, 3, 3)?.fill == old?.fill)
        document.markSaved()
        #expect(!document.hasChanges)
        let k = Sheet.key(3, 3)
        document.format([k], sheet: 0, change: .numberFormat("#,##0.000"))
        document.format([k], sheet: 0, change: .borders([.bottom]))
        _ = try document.write(to: url, base: url, sheet: 0)
        read = try SpreadsheetReader.readXLSX(url: url)
        #expect(read.style(0, 3, 3)?.borders == [.bottom])
        #expect(read.style(0, 3, 3)?.numberFormat == "#,##0.000")
        #expect(read.style(0, 3, 0)?.wrap == true)
        #expect(read.style(0, 4, 3)?.numberFormat == old?.numberFormat)
    }

    @Test("只改格式保留图表、富文本和公式节点，可给空单元格设置文本格式")
    func preservePackage() throws {
        for name in ["rich-text", "charts"] {
            let src = WriterTests.fixtures.appendingPathComponent("office/\(name).xlsx")
            let dest = WriterTests().temp("\(name).xlsx")
            var doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: src))
            let sh = doc.workbook.sheets[0]
            let keys = Set(sh.richText.keys).union(sh.formulas.keys).union([0])
            doc.format(keys, sheet: 0, change: .fill(RGBA(hex: "DDEEFF")))
            let blank = Sheet.key(sh.rows.count + 2, 2)
            doc.format([blank], sheet: 0, change: .numberFormat("@"))
            #expect(doc.parseInput("=A1", sheet: 0, row: blank / 16384, col: 2).0 == .text("=A1"))
            _ = try doc.write(to: dest, base: src, sheet: 0)
            let back = try SpreadsheetReader.readXLSX(url: dest)
            #expect(sh.richText == back.sheets[0].richText)
            #expect(sh.formulas == back.sheets[0].formulas)
            #expect(back.style(0, blank / 16384, 2)?.numberFormat == "@")
            let before = try ArchiveReader.extractAll(url: src) { _ in true }
            let after = try ArchiveReader.extractAll(url: dest) { _ in true }
            for (path, data) in before where !path.hasSuffix("/") && path != "xl/styles.xml" && path != sh.sourcePart {
                #expect(after[path] == data, "部件被修改 \(path)")
            }
            let original = try #require(before[sh.sourcePart!])
            let saved = try #require(after[sh.sourcePart!])
            func formulas(_ data: Data) throws -> [String] {
                let xml = try XMLDocument(data: data)
                return try xml.nodes(forXPath: "//*[local-name()='f']").map(\.xmlString)
            }
            #expect(try formulas(original) == formulas(saved))
        }
    }

    @Test("更改共享公式主单元格后，从格公式与跨表缓存都能回读")
    func sharedFormulaMaster() throws {
        let src = WriterTests.fixtures.appendingPathComponent("office/structure.xlsx")
        let dest = WriterTests().temp("共享公式.xlsx")
        var doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readXLSX(url: src))
        let old = doc.workbook.sheets[0].formulas[Sheet.key(3, 3)]
        doc.apply([CellChange(sheet: 0, row: 2, col: 3, value: .number(27), formula: nil)])
        _ = try doc.write(to: dest, base: src, sheet: 0)
        let back = try SpreadsheetReader.readXLSX(url: dest)
        #expect(back.sheets[0].formulas[Sheet.key(2, 3)] == nil)
        #expect(back.sheets[0].formulas[Sheet.key(3, 3)] == old)
        #expect(old != nil)
        for si in back.sheets.indices {
            for key in back.sheets[si].formulas.keys {
                #expect(back.sheets[si].cell(key / 16384, key % 16384) == doc.workbook.sheets[si].cell(key / 16384, key % 16384))
            }
        }
    }
}
