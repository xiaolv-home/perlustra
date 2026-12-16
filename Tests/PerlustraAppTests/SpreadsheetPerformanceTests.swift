import Foundation
import Testing
@testable import PerlustraApp
import PerlustraCore

@Suite("表格滚动与大选区")
struct SpreadsheetPerformanceTests {
    @Test("跨视口的高合并区域仍可定位，锚点单独处理")
    func index() {
        let entries = (0..<5000).map { i in
            MergeView(m: MergeRange(r0: i, c0: 3, r1: i, c1: 8), vr0: i, vr1: i)
        }
        let tall = MergeView(m: MergeRange(r0: 1, c0: 0, r1: 1500, c1: 2), vr0: 1, vr1: 1500)
        let index = MergeIndex(entries.reversed() + [tall])
        #expect(index.at(row: 1499, col: 1)?.m == tall.m)
        #expect(index.at(row: 1501, col: 1) == nil)
        #expect(!index.contains(Sheet.key(1, 0)))
        #expect(index.contains(Sheet.key(1, 2)))
        #expect(index.candidates(4000..<4020).count == 20)
        #expect(index.candidates(5000..<5001).isEmpty)
    }

    @Test("大选区后台求和去重，旧任务不覆盖后续单格选择")
    @MainActor func selection() async throws {
        let renderer = SpreadsheetRenderer()
        defer { renderer.cleanup() }
        let rows = Array(repeating: [CellValue.number(1), .number(2)], count: 15_000)
        let sheet = Sheet(name: "测试", rows: rows)
        renderer.doc = SpreadsheetDocument(workbook: Workbook(sheets: [sheet], source: ""))
        renderer.reloadSheet(resetSelection: true)
        let start = GridPoint(row: 0, col: 0)
        let all = GridRect(start, GridPoint(row: rows.count - 1, col: 1))
        renderer.gridSelect([all, all], active: start, anchor: start)
        let first = try #require(renderer.statsJob)
        await first.value
        #expect(renderer.stats.cells == 30_000)
        #expect(renderer.stats.sum == 45_000)
        renderer.gridSelect([all], active: start, anchor: start)
        let stale = try #require(renderer.statsJob)
        renderer.gridSelect([GridRect(start, start)], active: start, anchor: start)
        await stale.value
        #expect(renderer.stats.cells == 1)
        #expect(renderer.stats.sum == 1)
    }
}
