import AppKit
import PerlustraCore
import Quartz
import SwiftUI

/// The grid's questions and clicks, and what a new selection does to the formula bar.
extension SpreadsheetRenderer {
    // MARK: GridViewOwner

    var gridLayout: GridLayout { layout }
    var gridGutterDigits: Int { String(max(1, sheet.rows.count)).count }

    func gridSelection() -> (rects: [GridRect], active: GridPoint, anchor: GridPoint) { (rects, active, anchor) }

    func gridSelect(_ requested: [GridRect], active requestedActive: GridPoint, anchor requestedAnchor: GridPoint) {
        let previousRows = formulaDraft == nil ? nil : visible
        commitPendingFormulaInput()
        let (mappedRects, mappedActive, mappedAnchor) =
            previousRows.map {
                Self.selectionAfterRowChange(requested, active: requestedActive, anchor: requestedAnchor, before: $0, after: visible)
            } ?? (requested, requestedActive, requestedAnchor)
        // Only selections made in the cells grow to include merged areas. A header
        // selection keeps its exact rows or columns, even through a merged title.
        let r = mappedRects.map { $0.kind == .cells ? expandedToMerges($0) : $0 }
        let cellRange = r.last?.kind == .cells
        let a = cellRange ? (mergeArea(row: mappedActive.row, col: mappedActive.col)?.topLeft ?? mappedActive) : mappedActive
        let an = cellRange ? (mergeArea(row: mappedAnchor.row, col: mappedAnchor.col)?.topLeft ?? mappedAnchor) : mappedAnchor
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

    /// Committing a formula-bar edit may re-sort or filter the rows before
    /// a click is handled. Preserve the sheet rows that were actually clicked.
    static func selectionAfterRowChange(
        _ rects: [GridRect], active: GridPoint, anchor: GridPoint, before: [Int], after: [Int]
    ) -> ([GridRect], GridPoint, GridPoint) {
        guard before != after else { return (rects, active, anchor) }
        let fallback = GridPoint(row: max(0, min(active.row, after.count - 1)), col: active.col)
        guard !after.isEmpty else { return ([GridRect(fallback, fallback)], fallback, fallback) }
        let positions = Dictionary(uniqueKeysWithValues: after.enumerated().map { ($0.element, $0.offset) })
        func map(_ point: GridPoint) -> GridPoint? {
            guard before.indices.contains(point.row), let row = positions[before[point.row]] else { return nil }
            return GridPoint(row: row, col: point.col)
        }
        var mapped: [GridRect] = []
        for rect in rects {
            if rect.kind == .columns {
                mapped.append(GridRect(GridPoint(row: 0, col: rect.c0), GridPoint(row: after.count - 1, col: rect.c1), kind: .columns))
                continue
            }
            let rows = before.indices.clamped(to: rect.r0..<(rect.r1 + 1)).compactMap { positions[before[$0]] }
            for run in Self.runs(Set(rows)).reversed() {
                mapped.append(
                    GridRect(GridPoint(row: run.lowerBound, col: rect.c0), GridPoint(row: run.upperBound - 1, col: rect.c1), kind: rect.kind))
            }
        }
        guard let first = mapped.first else { return ([GridRect(fallback, fallback)], fallback, fallback) }
        let newActive = map(active) ?? GridPoint(row: first.r0, col: active.col)
        return (mapped, newActive, map(anchor) ?? newActive)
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
            formulaText = sheet.cellInput(row: sr, column: active.col)
        } else {
            formulaText = ""
        }
        resultText = ""
        updateStatistics(tracking: grid.isTrackingSelection)
        host?.rendererDidUpdate()
    }

    func fmt(_ d: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = abs(d) >= 1000 ? 2 : 4
        return f.string(from: NSNumber(value: d)) ?? CellValue.format(d)
    }

    func copyStats() {
        guard statsJob == nil else { return }
        var parts = ["计数 \(stats.nonEmpty)"]
        if stats.numeric > 0 {
            parts += ["求和 \(fmt(stats.sum))", "平均 \(fmt(stats.average ?? 0))", "最小 \(fmt(stats.min ?? 0))", "最大 \(fmt(stats.max ?? 0))"]
        }
        if statsLimited { parts.insert("仅统计前 200 万格", at: 0) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.joined(separator: "  "), forType: .string)
    }
}
