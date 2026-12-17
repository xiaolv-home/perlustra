import Foundation
import Testing
@testable import PerlustraCore

@Suite("分隔文本无损回读")
struct DelimitedRoundTripTests {
    private func read(_ data: Data, limit: Int = 100) throws -> Workbook {
        try SpreadsheetReader.delimitedWorkbook(data, name: "data", encoding: .utf8, parser: CSVParser(delimiter: 44), rowLimit: limit)
    }

    @Test("改一格保留百分数、精度、空字段、空行和末尾的空引号")
    func untouchedFields() throws {
        let text = "名称,进度,金额,代码,,\r\n甲,12.50%,\"1,203.00\",001,,\r\n乙,1e03, 333 ,+888,,\r\n\r\n\"\""
        var document = SpreadsheetDocument(workbook: try read(Data(text.utf8)))
        #expect(document.workbook.sheets[0].cell(1, 1).strictNumber == 0.125)
        #expect(document.workbook.formatted(0, 1, 1).text == "12.50%")
        #expect(document.workbook.sheets[0].columnCount == 6)
        document.apply([document.inputChange("新名称", sheet: 0, row: 1, col: 0)])
        let url = WriterTests().temp("out.csv")
        _ = try document.write(to: url, base: nil, sheet: 0)
        #expect(try Data(contentsOf: url) == Data(text.replacingOccurrences(of: "甲", with: "新名称").utf8))
    }

    @Test("输入、撤销、增删行列和再次保存不串用旧数字")
    func editedNumbers() throws {
        var d = SpreadsheetDocument(workbook: try read(Data("key,rate\nabc,50.0%".utf8)))
        let undo = d.apply([d.inputChange("0.5", sheet: 0, row: 1, col: 1)])
        #expect(d.workbook.formatted(0, 1, 1).text == "0.5")
        d.apply(undo)
        d.perform([.insertRows(at: 1, count: 1), .insertColumns(at: 1, count: 1)], sheet: 0)
        d.apply([d.inputChange("2.00%", sheet: 0, row: 1, col: 1)])
        let url = WriterTests().temp("repeated.csv")
        _ = try d.write(to: url, base: nil, sheet: 0)
        d.markSaved()
        d.apply([d.inputChange("def", sheet: 0, row: 2, col: 0)])
        _ = try d.write(to: url, base: nil, sheet: 0)
        #expect(try String(contentsOf: url, encoding: .utf8) == "key,,rate\n,2.00%\ndef,,50.0%")
    }

    @Test("超过编辑限制、未闭合引号和无效编码不能作为完整表格写回")
    func unsafeInput() throws {
        #expect(try read(Data("A\nB".utf8), limit: 2).sheets[0].rows.count == 2)
        #expect(throws: SpreadsheetError.self) { try read(Data("A\nB\nC".utf8), limit: 2) }
        #expect(throws: SpreadsheetError.self) { try read(Data(repeating: 44, count: 16384)) }
        #expect(throws: SpreadsheetError.self) { try read(Data("A,\"B\nC".utf8)) }
        #expect(throws: SpreadsheetError.self) { try read(Data([0xFF, 0x2C, 0x30])) }
    }

    @Test("引号内换行不影响记录分隔符，跨块 CRLF 及 UTF-16/32 保留原始编码")
    func recordBoundaries() throws {
        let text = "名称\t备注\r\n甲\t\"中\r\n文\"\r\n乙\t\r\n"
        #expect(CSVSniffer.sniffDelimiter(text) == 9)
        #expect(CSVSniffer.sniffDelimiter("Hello, world\r\nAnother sentence") == nil)
        #expect(CSVSniffer.sniffDelimiter("a,b\r\n1,2") == 44)
        let boundary = String(repeating: "a", count: 65535) + "\r\nb\r\n"
        #expect(try read(Data(boundary.utf8)).csv?.crlf == true)
        let formats: [(String.Encoding, [UInt8])] = [
            (.utf16LittleEndian, [255, 254]), (.utf16BigEndian, [254, 255]), (.utf32LittleEndian, [255, 254, 0, 0]), (.utf32BigEndian, [0, 0, 254, 255]),
        ]
        for (encoding, bom) in formats {
            let url = WriterTests().temp("data.tsv")
            let bytes = Data(bom) + (try #require(text.data(using: encoding)))
            try bytes.write(to: url)
            let doc = SpreadsheetDocument(workbook: try SpreadsheetReader.readDelimited(url: url, delimiter: 9))
            _ = try doc.write(to: url, base: nil, sheet: 0)
            #expect(try Data(contentsOf: url) == bytes)
        }
    }
}
