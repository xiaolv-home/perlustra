import AppKit
import PerlustraCore

/// Context menus for cells, column headers and row numbers.
extension SpreadsheetRenderer {
    // MARK: Menus

    private func menu(_ build: (_ item: (String, @escaping () -> Void) -> Void, _ sep: () -> Void) -> Void) -> NSMenu {
        let m = NSMenu()
        build(
            { t, f in
                let i = NSMenuItem(title: t, action: #selector(MenuAction.fire), keyEquivalent: "")
                let a = MenuAction(f)
                i.target = a
                i.representedObject = a
                m.addItem(i)
            }, { m.addItem(.separator()) })
        return m
    }

    private func addStructureItems(_ item: (String, @escaping () -> Void) -> Void, rows: Bool, cols: Bool) {
        let n = max(1, selectedRows.count), k = max(1, selectedColumns.count)
        if rows {
            item("在上方插入 \(n) 行") { [weak self] in self?.insertRows(below: false) }
            item("在下方插入 \(n) 行") { [weak self] in self?.insertRows(below: true) }
        }
        if cols {
            item("在左侧插入 \(k) 列") { [weak self] in self?.insertColumns(right: false) }
            item("在右侧插入 \(k) 列") { [weak self] in self?.insertColumns(right: true) }
        }
        if rows { item("删除所选的 \(n) 行") { [weak self] in self?.deleteSelectedRows() } }
        if cols { item("删除所选的 \(k) 列") { [weak self] in self?.deleteSelectedColumns() } }
    }

    func gridMenu(at point: GridPoint?) -> NSMenu? {
        menu { item, sep in
            if let p = point, fullText(row: p.row, col: p.col) != nil {
                item("查看完整内容") { [weak self] in self?.gridShowFullText(p) }
            }
            item("拷贝") { [weak self] in self?.gridCopy() }
            item("拷贝统计结果") { [weak self] in self?.copyStats() }
            item("把选区填进计算框") { [weak self] in self?.insertSelectionReference() }
            if gridEditable {
                if canFormat {
                    item("单元格格式…") { [weak self] in self?.showCellFormat = true }
                    item("自动求和") { [weak self] in self?.autoSum() }
                }
                item("剪切") { [weak self] in self?.gridCut() }
                item("向下填充") { [weak self] in self?.fillSelection(down: true) }
                item("向右填充") { [weak self] in self?.fillSelection(down: false) }
                item("粘贴") { [weak self] in self?.gridPasteFromClipboard() }
                if canPasteValues { item("仅粘贴值") { [weak self] in self?.gridPasteFromClipboard(.values) } }
                if canPasteFormats { item("仅粘贴格式") { [weak self] in self?.gridPasteFromClipboard(.formats) } }
                item("清除内容") { [weak self] in self?.gridClearSelection() }
                sep()
                if canMergeSelection { item("合并单元格") { [weak self] in self?.mergeSelection() } }
                if canUnmergeSelection { item("取消合并") { [weak self] in self?.unmergeSelection() } }
                if canMergeSelection || canUnmergeSelection { sep() }
                addStructureItems(item, rows: true, cols: true)
            }
            if let p = point, p.col >= 0, p.row < visible.count {
                let value = sheet.cell(visible[p.row], p.col).display
                let short = value.count > 16 ? String(value.prefix(16)) + "…" : value
                sep()
                item("只显示「\(short)」") { [weak self] in self?.setFilter(.values([value]), column: p.col) }
                item("排除「\(short)」") { [weak self] in
                    guard let self else { return }
                    let all = Set(self.query.distinctValues(in: self.sheet, column: p.col, limit: 100_000).map(\.0))
                    self.setFilter(.values(all.subtracting([value])), column: p.col)
                }
                item("升序排序") { [weak self] in self?.sort(column: p.col, ascending: true) }
                item("降序排序") { [weak self] in self?.sort(column: p.col, ascending: false) }
                item("筛选此列…") { [weak self] in self?.openColumnPanel(p.col) }
                let row = visible[p.row]
                if row != query.firstDataRow || query.sortColumn == nil {
                    sep()
                    item("从第 \(row + 1) 行往下升序排序") { [weak self] in self?.sort(fromSheetRow: row, column: p.col, ascending: true) }
                    item("从第 \(row + 1) 行往下降序排序") { [weak self] in self?.sort(fromSheetRow: row, column: p.col, ascending: false) }
                    item("从第 \(row + 1) 行往下筛选此列…") { [weak self] in self?.openFilter(fromSheetRow: row, column: p.col) }
                }
            }
            sep()
            item("隐藏所选行") { [weak self] in self?.hideSelectedRows() }
            item("隐藏所选列") { [weak self] in
                guard let self else { return }
                self.hideColumns(Array(self.selectedColumns))
            }
            if hiddenCount.rows + hiddenCount.cols > 0 { item("显示全部隐藏的行和列") { [weak self] in self?.unhideAll() } }
            if isFiltered { item("清除筛选和排序") { [weak self] in self?.clearFilters() } }
        }
    }

    func gridColumnMenu(column c: Int) -> NSMenu? {
        menu { item, sep in
            item("排序与筛选…") { [weak self] in self?.openColumnPanel(c) }
            item("升序排序") { [weak self] in self?.sort(column: c, ascending: true) }
            item("降序排序") { [weak self] in self?.sort(column: c, ascending: false) }
            if gridEditable {
                sep()
                addStructureItems(item, rows: false, cols: true)
            }
            sep()
            item(headerRow ? "取消表头" : "自动识别表头") { [weak self] in
                guard let self else { return }
                self.setHeaderRow(!self.headerRow)
            }
            item("自动调整列宽") { [weak self] in self?.gridAutoFitColumn(c) }
            item("隐藏所选列") { [weak self] in
                guard let self else { return }
                self.hideColumns(Array(self.selectedColumns))
            }
            if hiddenCount.cols > 0 { item("显示全部隐藏的列") { [weak self] in self?.unhideAll(rows: false) } }
        }
    }

    func gridRowMenu(row: Int) -> NSMenu? {
        menu { item, sep in
            if gridEditable {
                addStructureItems(item, rows: true, cols: false)
                sep()
            }
            if visible.indices.contains(row) {
                let sheetRow = visible[row]
                item("从第 \(sheetRow + 1) 行开始排序和筛选") { [weak self] in self?.startData(atSheetRow: sheetRow) }
                if sheetRow + 1 < sheet.rows.count {
                    item("把第 \(sheetRow + 1) 行当表头") { [weak self] in self?.startData(atSheetRow: sheetRow + 1) }
                }
                sep()
            }
            item("隐藏所选行") { [weak self] in self?.hideSelectedRows() }
            if hiddenCount.rows > 0 { item("显示全部隐藏的行") { [weak self] in self?.unhideAll(columns: false) } }
        }
    }

}
