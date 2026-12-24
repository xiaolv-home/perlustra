import AppKit
import PerlustraCore

/// What undo puts back for an insert/delete or resize: the whole document (a value, so
/// copies are cheap until something changes) plus the view settings that follow its cells.
struct Snapshot {
    var doc: SpreadsheetDocument
    var queries: [SheetQuery]
    var sheetIndex: Int
}

/// Inserting and deleting rows/columns, with undo.
extension SpreadsheetRenderer {
    func snapshot() -> Snapshot { Snapshot(doc: doc, queries: queries, sheetIndex: sheetIndex) }

    func registerUndo(restoring s: Snapshot, name: String) {
        registerHistoryAction(name: name) { r in r.restore(s, name: name) }
    }

    /// An independent operation gets its own undo record, regardless of
    /// the run-loop timing. Explicit compound operations may group records.
    func registerHistoryAction(name: String, _ handler: @escaping (SpreadsheetRenderer) -> Void) {
        let separate = history.groupingLevel == 0 && !history.isUndoing && !history.isRedoing
        if separate { history.beginUndoGrouping() }
        history.registerUndo(withTarget: self, handler: handler)
        history.setActionName(name)
        if separate { history.endUndoGrouping() }
    }

    /// Puts a snapshot back and registers the opposite step (undo ⇄ redo).
    func restore(_ s: Snapshot, name: String) {
        endEditing(commit: false)
        registerUndo(restoring: snapshot(), name: name)
        copiedCells = nil
        doc = s.doc
        queries = s.queries
        if sheetIndex != s.sheetIndex { sheetIndex = s.sheetIndex }
        autoWidthsFor = -1
        markDirty()
        reloadSheet()
    }

    // MARK: Insert / delete

    /// Inserts as many rows as are selected, above or below the selection (sheet order).
    func insertRows(below: Bool) {
        let ranges = Self.runs(selectedRows)
        guard let first = ranges.last else { return }
        perform(ranges.map { .insertRows(at: below ? $0.upperBound : $0.lowerBound, count: $0.count) }, name: "插入行")
        let at = below ? first.upperBound : first.lowerBound
        if let a = viewRow(ofSheetRow: at), let b = viewRow(ofSheetRow: at + first.count - 1), let left = layout.cols.first, let right = layout.cols.last {
            gridSelect(
                [GridRect(GridPoint(row: a, col: left), GridPoint(row: b, col: right), kind: .rows)], active: GridPoint(row: a, col: active.col),
                anchor: GridPoint(row: a, col: left))
        }
    }

    func insertColumns(right: Bool) {
        let ranges = Self.runs(selectedColumns)
        guard let first = ranges.last else { return }
        perform(ranges.map { .insertColumns(at: right ? $0.upperBound : $0.lowerBound, count: $0.count) }, name: "插入列")
        let at = right ? first.upperBound : first.lowerBound
        if !visible.isEmpty, layout.position(of: at) != nil {
            gridSelect(
                [GridRect(GridPoint(row: 0, col: at), GridPoint(row: visible.count - 1, col: at + first.count - 1), kind: .columns)],
                active: GridPoint(row: active.row, col: at), anchor: GridPoint(row: 0, col: at))
        }
    }

    var selectedRows: Set<Int> {
        var rows = Set<Int>()
        for g in rects { for r in visible.indices.clamped(to: g.r0..<(g.r1 + 1)) { rows.insert(visible[r]) } }
        return rows
    }

    var selectedColumns: Set<Int> {
        Set(layout.cols.filter { c in rects.contains { ($0.c0...$0.c1).contains(c) } })
    }

    func deleteSelectedRows() { perform(Self.runs(selectedRows).map { .deleteRows(at: $0.lowerBound, count: $0.count) }, name: "删除行") }

    func deleteSelectedColumns() { perform(Self.runs(selectedColumns).map { .deleteColumns(at: $0.lowerBound, count: $0.count) }, name: "删除列") }

    /// Consecutive runs, last first, so deleting one never shifts the next.
    static func runs(_ s: Set<Int>) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for v in s.sorted() {
            if let last = out.last, last.upperBound == v { out[out.count - 1] = last.lowerBound..<(v + 1) } else { out.append(v..<(v + 1)) }
        }
        return out.reversed()
    }

    // MARK: Merge / unmerge

    /// The selection as a sheet range, when its rows are consecutive in the sheet
    /// (not scattered by sorting or filtering).
    var selectedSheetRange: MergeRange? {
        guard rects.count == 1, let g = rects.first, g.kind == .cells, g.r0 >= 0, g.r1 < visible.count else { return nil }
        let rows = visible[g.r0...g.r1]
        guard let first = rows.first, let last = rows.last, rows.enumerated().allSatisfy({ $0.element == first + $0.offset }),
            layout.cols.filter({ (g.c0...g.c1).contains($0) }).count == g.c1 - g.c0 + 1
        else { return nil }
        return MergeRange(r0: first, c0: g.c0, r1: last, c1: g.c1)
    }

    var canMergeSelection: Bool {
        guard canFormat, let m = selectedSheetRange, m.r1 > m.r0 || m.c1 > m.c0 else { return false }
        return !sheet.merges.contains(m)
    }

    var canUnmergeSelection: Bool {
        guard canFormat, let m = selectedSheetRange else { return false }
        return sheet.merges.contains { $0.overlaps(m) }
    }

    func mergeSelection() {
        guard canFormat else { return }
        guard let m = selectedSheetRange, m.r1 > m.r0 || m.c1 > m.c0 else {
            host?.showNotice("筛选或排序打乱了行的顺序，无法合并；请先清除筛选和排序", style: .warning, action: nil)
            return
        }
        let lost = doc.cellsClearedByMerging(m, sheet: sheetIndex)
        if lost > 0, let window = grid.window {
            // Like Excel: only the top-left value survives, so ask first.
            let alert = NSAlert()
            alert.messageText = "合并后只保留左上角单元格的内容"
            alert.informativeText = "所选区域里另外 \(lost) 个单元格的内容会被清除（可以用 ⌘Z 撤销）。"
            alert.addButton(withTitle: "合并")
            alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: window) { [weak self] r in
                if r == .alertFirstButtonReturn { self?.commitMerge(m) }
            }
            return
        }
        commitMerge(m)
    }

    func commitMerge(_ m: MergeRange) {
        guard canFormat else { return }
        endEditing(commit: true)
        let before = snapshot()
        doc.merge(m, sheet: sheetIndex)
        registerUndo(restoring: before, name: "合并单元格")
        markDirty()
        reloadSheet()
        if let vr = viewRow(ofSheetRow: m.r0) {
            gridSelect(
                [GridRect(GridPoint(row: vr, col: m.c0), GridPoint(row: vr, col: m.c0))], active: GridPoint(row: vr, col: m.c0),
                anchor: GridPoint(row: vr, col: m.c0))
        }
    }

    func unmergeSelection() {
        guard canFormat, let m = selectedSheetRange else { return }
        endEditing(commit: true)
        let before = snapshot()
        guard doc.unmerge(m, sheet: sheetIndex) > 0 else { return }
        registerUndo(restoring: before, name: "取消合并")
        markDirty()
        let keep = rects, a = active, an = anchor
        reloadSheet()
        gridSelect(keep, active: a, anchor: an)
    }

    func perform(_ ops: [StructOp], name: String) {
        guard gridEditable, !ops.isEmpty else { return }
        endEditing(commit: true)
        let before = snapshot()
        doc.perform(ops, sheet: sheetIndex)
        for op in ops { query.apply(op) }
        registerUndo(restoring: before, name: name)
        autoWidthsFor = -1
        markDirty()
        reloadSheet()
        let broken = doc.brokenReferenceCount
        if broken > before.doc.brokenReferenceCount {
            host?.showNotice("有 \(broken - before.doc.brokenReferenceCount) 个公式引用了被删除的单元格，显示为 #REF!（⌘Z 可撤销）", style: .warning, action: nil)
        }
    }
}
