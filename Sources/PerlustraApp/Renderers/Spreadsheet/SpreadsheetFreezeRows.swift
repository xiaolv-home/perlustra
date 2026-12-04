import AppKit
import PerlustraCore

extension SpreadsheetRenderer {
    var requestedFrozenViewRows: Int {
        let s = sheet
        if !s.hasSheetView, s.frozenRows == 0 {
            return query.headerRowIndex.map { header in visible.prefix { $0 <= header }.count } ?? 0
        }
        let boundary = s.frozenRows
        if boundary == 0 { return 0 }
        if query.sortColumn == nil { return visible.prefix { $0 < boundary }.count }
        // Sorting changes the order on screen without moving the rows in the document.
        return visible.lazy.filter { $0 < boundary }.count
    }

    var maximumFrozenHeight: CGFloat {
        let height = grid.bounds.height > 0 ? grid.bounds.height : 500
        let room = max(0, height - GridView.headerHeight)
        return room - min(100, room / 3)
    }

    var hasFrozenRows: Bool { sheet.frozenRows > 0 || requestedFrozenViewRows > 0 }

    var canFreezeRowsAboveActiveCell: Bool {
        gridEditable && active.row > 0 && visible.indices.contains(active.row) && query.sortColumn == nil
            && layout.ys[active.row] <= maximumFrozenHeight
    }

    func freezeTopRow() { setFrozenRows(1, action: "冻结首行") }

    func freezeRowsAboveActiveCell() {
        guard canFreezeRowsAboveActiveCell else { return }
        setFrozenRows(visible[active.row], action: "冻结活动单元格上方")
    }

    func unfreezeRows() {
        guard hasFrozenRows else { return }
        setFrozenRows(0, action: "取消冻结行")
    }

    private func setFrozenRows(_ rows: Int, action: String) {
        guard gridEditable else { return }
        endEditing(commit: true)
        let before = snapshot()
        let persist = canFormat
        guard doc.setFrozenRows(rows, sheet: sheetIndex, persist: persist) else { return }
        registerUndo(restoring: before, name: action)
        if persist { markDirty() }
        let x = grid.scrollOffset.x
        relayout()
        grid.scrollOrigin(to: NSPoint(x: x, y: layout.frozenHeight))
        host?.rendererDidUpdate()
    }
}
