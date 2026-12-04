import PerlustraCore

extension SpreadsheetRenderer {
    func autoSum() {
        guard canFormat else { return }
        endEditing(commit: true)
        guard rects.count == 1, let range = rects.first, range.kind == .cells else {
            editNotice("请选择一个空单元格或连续的一行、一列数据")
            return
        }
        guard let sum = autoSumRange(range), visible.indices.contains(sum.target.row),
            layout.position(of: sum.target.col) != nil
        else {
            editNotice("未找到可求和的连续数字，或结果位置不可见")
            return
        }
        let row = visible[sum.target.row], col = sum.target.col
        guard !sheet.merges.contains(where: { $0.r0 <= row && row <= $0.r1 && $0.c0 <= col && col <= $0.c1 }), sheet.cell(row, col).isEmpty,
            sheet.formulas[Sheet.key(row, col)] == nil
        else {
            editNotice("请将求和结果放在空的普通单元格中")
            return
        }
        func address(_ p: GridPoint) -> String { Sheet.columnName(p.col) + String(visible[p.row] + 1) }
        let first = address(sum.first), last = address(sum.last)
        let input = "=SUM(\(first == last ? first : "\(first):\(last)"))"
        let (value, formula) = doc.parseInput(input, sheet: sheetIndex, row: row, col: col)
        apply([CellChange(sheet: sheetIndex, row: row, col: col, value: value, formula: formula)], name: "自动求和")
        let target = GridPoint(row: viewRow(ofSheetRow: row) ?? sum.target.row, col: col)
        gridSelect([GridRect(target, target)], active: target, anchor: target)
        grid.scrollTo(row: target.row, col: target.col)
    }

    private func autoSumRange(_ range: GridRect) -> (first: GridPoint, last: GridPoint, target: GridPoint)? {
        let start = GridPoint(row: range.r0, col: range.c0)
        let end = GridPoint(row: range.r1, col: range.c1)
        guard visible.indices.contains(start.row), visible.indices.contains(end.row) else { return nil }
        if start == end {
            let row = visible[start.row], col = start.col
            // Physical references must stay contiguous even when rows are filtered or reordered.
            var top = start.row
            while top > 0, visible[top - 1] == row - (start.row - top + 1),
                sheet.cell(visible[top - 1], col).strictNumber != nil
            { top -= 1 }
            if top < start.row {
                return (GridPoint(row: top, col: col), GridPoint(row: start.row - 1, col: col), start)
            }
            var left = col
            while left > 0, layout.position(of: left - 1) != nil, sheet.cell(row, left - 1).strictNumber != nil { left -= 1 }
            if left < col {
                return (GridPoint(row: start.row, col: left), GridPoint(row: start.row, col: col - 1), start)
            }
            return nil
        }
        if start.col == end.col, visible.indices.contains(end.row + 1) {
            let rows = visible[start.row...end.row + 1]
            guard rows.enumerated().allSatisfy({ $0.element == visible[start.row] + $0.offset }),
                rows.dropLast().contains(where: { sheet.cell($0, start.col).strictNumber != nil })
            else { return nil }
            return (start, end, GridPoint(row: end.row + 1, col: end.col))
        }
        if start.row == end.row {
            let cols = start.col...end.col + 1
            guard cols.allSatisfy({ layout.position(of: $0) != nil }),
                cols.dropLast().contains(where: { sheet.cell(visible[start.row], $0).strictNumber != nil })
            else { return nil }
            return (start, end, GridPoint(row: end.row, col: end.col + 1))
        }
        return nil
    }
}
