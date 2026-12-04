import AppKit
import SwiftUI
import PerlustraCore
import Quartz

/// The grid's questions and clicks, and what a new selection does to the formula bar.
extension SpreadsheetRenderer {
    // MARK: GridViewOwner

    var gridLayout: GridLayout { layout }
    var gridGutterDigits: Int { String(max(1, sheet.rows.count)).count }

    func gridSelection() -> (rects: [GridRect], active: GridPoint, anchor: GridPoint) { (rects, active, anchor) }

    func gridSelect(_ r: [GridRect], active a: GridPoint, anchor an: GridPoint) {
        commitPendingFormulaInput()
        // Only selections made in the cells grow to include merged areas. A header
        // selection keeps its exact rows or columns, even through a merged title.
        let r = r.map { $0.kind == .cells ? expandedToMerges($0) : $0 }
        let cellRange = r.last?.kind == .cells
        let a = cellRange ? (mergeArea(row: a.row, col: a.col)?.topLeft ?? a) : a
        let an = cellRange ? (mergeArea(row: an.row, col: an.col)?.topLeft ?? an) : an
        var dirtyRect = NSRect.null
        for g in rects + r { if let rr = layout.rect(g) { dirtyRect = dirtyRect.union(rr) } }
        if let old = activeOutline(at: active, kind: rects.last?.kind) { dirtyRect = dirtyRect.union(old) }
        if let new = activeOutline(at: a, kind: r.last?.kind) { dirtyRect = dirtyRect.union(new) }
        rects = r
        active = a
        anchor = an
        if !dirtyRect.isNull { grid.invalidate(dirtyRect) }
        selectionChanged()
    }

    func activeOutline(at point: GridPoint, kind: GridRect.Kind?) -> NSRect? {
        if kind == .cells { return cellArea(row: point.row, col: point.col) }
        return layout.rect(row: point.row, col: point.col)
    }

    func gridVisibleColumns() -> [Int] { layout.cols }

    func gridColumnHeader(_ c: Int) -> (mark: String, selected: Bool) {
        let q = query
        var mark = ""
        if q.sortColumn == c { mark = q.ascending ? "↑" : "↓" }
        if q.filters[c] != nil { mark += "⏷" }
        return (mark, rects.contains { $0.kind != .rows && $0.c0 <= c && c <= $0.c1 })
    }

    func gridRowLabel(_ row: Int) -> (text: String, selected: Bool, pinned: Bool) {
        guard row < visible.count else { return ("", false, false) }
        let sr = visible[row]
        return ("\(sr + 1)", rects.contains { $0.kind != .columns && $0.r0 <= row && row <= $0.r1 }, row < layout.frozenRows)
    }

    func gridHeaderClicked(column c: Int, extend: Bool) {
        guard !visible.isEmpty else { return }
        let start = extend ? anchor.col : c
        let a = GridPoint(row: 0, col: start), b = GridPoint(row: visible.count - 1, col: c)
        gridSelect([GridRect(a, b, kind: .columns)], active: GridPoint(row: 0, col: c), anchor: GridPoint(row: 0, col: start))
    }

    func gridHeaderPanel(column c: Int, rect: NSRect, in view: NSView) {
        popover?.close()
        let p = NSPopover()
        p.behavior = .transient
        let host = NSHostingController(rootView: ColumnPanel(r: self, column: c, close: { [weak p] in p?.close() }))
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        p.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        popover = p
    }

    func openColumnPanel(_ c: Int) {
        guard let i = layout.position(of: c) else { return }
        grid.scrollTo(row: max(0, min(active.row, visible.count - 1)), col: c)
        let x = layout.xs[i] - grid.scrollOffset.x
        gridHeaderPanel(column: c, rect: NSRect(x: x, y: 0, width: layout.xs[i + 1] - layout.xs[i], height: GridView.headerHeight), in: grid.header)
    }

    // MARK: Selection → formula bar & statistics

    func selectionChanged() {
        address = Sheet.columnName(max(0, active.col)) + (active.row < visible.count ? "\(visible[active.row] + 1)" : "")
        if active.row < visible.count {
            let sr = visible[active.row]
            formulaText = sheet.formulas[Sheet.key(sr, active.col)] ?? sheet.cell(sr, active.col).editText
        } else {
            formulaText = ""
        }
        resultText = ""
        let ranges = statisticRanges()
        let deferStats = grid.isTrackingSelection && isLargeSelection(ranges)
        stats = deferStats ? SelectionStats() : selectionStats(in: ranges)
        host?.rendererDidUpdate()
    }

    func gridSelectionTrackingEnded() {
        let ranges = statisticRanges()
        guard isLargeSelection(ranges) else { return }
        stats = selectionStats(in: ranges)
        host?.rendererDidUpdate()
    }

    private struct StatisticRange {
        let rect: GridRect
        let rows: Range<Int>
        let columns: Range<Int>
    }

    private func statisticRanges() -> [StatisticRange] {
        // A selected merged area counts as the one cell it shows.
        let counted = rects.count == 1 && mergeArea(row: active.row, col: active.col)?.area == rects[0] ? [GridRect(active, active)] : rects
        return counted.map { rect in
            StatisticRange(
                rect: rect, rows: (rect.r0..<(rect.r1 + 1)).clamped(to: visible.indices),
                columns: layout.columnPositions(from: rect.c0, through: rect.c1))
        }
    }

    private func isLargeSelection(_ ranges: [StatisticRange]) -> Bool {
        // Keep live summaries for small selections. A full column can contain up to one
        // million cells, so scanning it on every mouse move would stall drag and autoscroll.
        ranges.reduce(0) { $0 + $1.rows.count * $1.columns.count } > 10_000
    }

    private func selectionStats(in ranges: [StatisticRange]) -> SelectionStats {
        let sheet = self.sheet
        let columns = layout.cols
        let hasMerges = !mergeViews.isEmpty
        let hasMultipleRanges = ranges.count > 1
        var stats = SelectionStats()
        var seen = Set<Int>()
        for range in ranges where !range.columns.isEmpty {
            let skipsPartialMerges = hasMerges && range.rect.kind != .cells
            for viewRow in range.rows {
                let row = visible[viewRow]
                let values = sheet.rows.indices.contains(row) ? sheet.rows[row] : []
                for i in range.columns {
                    let col = columns[i]
                    if skipsPartialMerges && !selectionContainsCell(row: viewRow, col: col, in: range.rect) { continue }
                    if hasMultipleRanges && !seen.insert(Sheet.key(row, col)).inserted { continue }
                    stats.append(col < values.count ? values[col] : .empty)
                    if stats.cells == 2_000_000 { return stats }
                }
            }
        }
        return stats
    }

    func fmt(_ d: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = abs(d) >= 1000 ? 2 : 4
        return f.string(from: NSNumber(value: d)) ?? CellValue.format(d)
    }

    func copyStats() {
        var parts = ["计数 \(stats.nonEmpty)"]
        if stats.numeric > 0 {
            parts += ["求和 \(fmt(stats.sum))", "平均 \(fmt(stats.average ?? 0))", "最小 \(fmt(stats.min ?? 0))", "最大 \(fmt(stats.max ?? 0))"]
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.joined(separator: "  "), forType: .string)
    }
}
