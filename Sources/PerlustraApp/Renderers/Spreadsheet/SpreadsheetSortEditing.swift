import PerlustraCore

extension SpreadsheetRenderer {
    /// Sort the selection in the document. The existing header-menu sort is a reversible view.
    /// Source cells are read before any destination is written, including overlapping moves.
    func sortSelection(ascending: Bool) {
        guard gridEditable, rects.count == 1, let rect = rects.first else {
            editNotice("请选择一个连续区域进行排序")
            return
        }
        endEditing(commit: true)
        let wholeTable = rect.cellCount == 1
        let indexes = wholeTable ? visible.indices : visible.indices.clamped(to: rect.r0..<(rect.r1 + 1))
        let rows = indexes.map { visible[$0] }.filter { $0 >= query.firstDataRow && $0 < sheet.rows.count }.sorted()
        let cols = wholeTable ? Array(0..<sheet.columnCount) : layout.cols.filter { $0 < sheet.columnCount && (rect.c0...rect.c1).contains($0) }
        guard rows.count > 1, !cols.isEmpty, cols.contains(active.col) else { return }
        guard rows.count <= 1_000_000 / cols.count else { editNotice("一次最多可排序 100 万个单元格"); return }
        let intersectsMerge = sheet.merges.contains { merge in
            let hasRows = rows.contains { (merge.r0...merge.r1).contains($0) }
            return hasRows && cols.contains { (merge.c0...merge.c1).contains($0) }
        }
        if intersectsMerge {
            editNotice("排序区域包含合并单元格，请调整选区或先取消合并")
            return
        }
        let ordered = SheetQuery.sortedRows(rows, in: sheet, column: active.col, ascending: ascending)
        var changes: [Int: CellChange] = [:], styles: [Int: Int] = [:]
        for (sourceRow, row) in zip(ordered, rows) where sourceRow != row {
            for col in cols {
                let key = Sheet.key(row, col)
                let source = copiedCell(row: sourceRow, col: col)
                changes[key] = pasteCell(source, row: row, col: col, shift: true)
                styles[key] = source.style
            }
        }
        if query.sortColumn != nil { sort(column: active.col, ascending: nil) }
        applyTransfer(changes, styles: styles, name: "选区排序")
    }
}
