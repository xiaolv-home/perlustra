import SwiftUI
import PerlustraCore

struct SpreadsheetEditBar: View {
    @ObservedObject var r: SpreadsheetRenderer
    @State private var showReplace = false
    @State private var replacement = ""
    @State private var addSheet = false
    @State private var name = ""

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Button(r.saving ? "正在保存…" : "保存") { r.save() }.disabled(r.saving || !r.hasUnsavedChanges)
                Button("撤销") { r.history.undo() }.disabled(!r.history.canUndo)
                Button("重做") { r.history.redo() }.disabled(!r.history.canRedo)
            }.fixedSize()
            Divider().frame(height: 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu("粘贴选项") {
                        Button("仅粘贴值（⌘⇧V）") { r.gridPasteFromClipboard(.values) }
                        if r.canFormat {
                            Button("仅粘贴格式") { r.gridPasteFromClipboard(.formats) }
                        }
                    }.fixedSize()
                    if r.canFormat {
                        Divider()
                        Button("单元格格式") { r.showCellFormat.toggle() }
                            .help("设置所选单元格的格式（⌘1）")
                            .popover(isPresented: $r.showCellFormat) { CellFormatPanel(renderer: r) }
                        Menu("合并") {
                            Button("合并单元格") { r.mergeSelection() }.disabled(!r.canMergeSelection)
                            Button("取消合并") { r.unmergeSelection() }.disabled(!r.canUnmergeSelection)
                        }.fixedSize()
                        Button("自动求和") { r.autoSum() }
                            .help("汇总上方或左侧连续数字，也可选中一行或一列再求和")
                    }
                    Menu("选区排序") {
                        Button("按活动列升序") { r.sortSelection(ascending: true) }
                        Button("按活动列降序") { r.sortSelection(ascending: false) }
                    }.fixedSize().help("按活动列对选区内容排序；只选一格时对当前表的数据行排序")
                    Menu("填充") {
                        Button("向下填充（⌘D）") { r.fillSelection(down: true) }
                        Button("向右填充（⌘R）") { r.fillSelection(down: false) }
                    }.fixedSize()
                    if r.canFormat {
                        Menu("冻结行") {
                            Button("冻结首行") { r.freezeTopRow() }
                            Button("冻结活动单元格上方的行") { r.freezeRowsAboveActiveCell() }.disabled(!r.canFreezeRowsAboveActiveCell)
                            Button("取消冻结行") { r.unfreezeRows() }.disabled(!r.hasFrozenRows)
                        }.fixedSize()
                    }
                    Button("查找替换") { showReplace.toggle() }
                        .popover(isPresented: $showReplace) {
                            VStack(alignment: .leading, spacing: 10) {
                                TextField("查找内容", text: $r.searchText)
                                TextField("替换为", text: $replacement)
                                HStack {
                                    Button("查找下一个") { r.runSearch() }
                                    Button("替换当前格") { r.replaceText(with: replacement, all: false) }
                                    Button("替换全部") { r.replaceText(with: replacement, all: true) }
                                }.disabled(r.searchText.isEmpty)
                            }.padding().frame(width: 320)
                        }
                    if r.canFormat && !r.workbook.structureLocked {
                        Button("新建工作表") {
                            var n = r.workbook.sheets.count + 1
                            while r.workbook.sheetIndex(named: "Sheet\(n)") != nil { n += 1 }
                            name = "Sheet\(n)"
                            addSheet = true
                        }.popover(isPresented: $addSheet) {
                            HStack {
                                TextField("工作表名称", text: $name).onSubmit { createSheet() }
                                Button("创建") { createSheet() }
                            }.padding().frame(width: 270)
                        }
                    }
                }
                .padding(.trailing, 10).padding(.vertical, 4)
            }
        }
        .padding(.leading, 12)
        .controlSize(.small)
        .background(Color(nsColor: Theme.sheet))
    }

    private func createSheet() { if r.addWorksheet(named: name) { addSheet = false } }
}

extension SpreadsheetRenderer {
    @discardableResult
    func addWorksheet(named name: String) -> Bool {
        guard canFormat else { return false }
        endEditing(commit: true)
        let before = snapshot()
        do {
            let i = try doc.addWorksheet(named: name)
            var q = SheetQuery()
            q.headerRow = false
            queries.append(q)
            sheetIndex = i
            finishSelectionEdit(before, name: "新建工作表")
            reloadSheet(resetSelection: true)
            grid.scrollOrigin(to: .zero)
            return true
        } catch {
            editNotice(error.localizedDescription)
            return false
        }
    }

    /// Search the editable text (including the formula itself) in the visible part of this sheet.
    func replaceText(with replacement: String, all: Bool) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard gridEditable, !query.isEmpty else { return }
        endEditing(commit: true)
        var changes: [CellChange] = []
        let rows = all ? visible : (visible.indices.contains(active.row) ? [visible[active.row]] : [])
        let cols = all ? layout.cols : [active.col]
        for row in rows where row < sheet.rows.count {
            for col in cols where col < sheet.rows[row].count {
                let key = Sheet.key(row, col)
                let cell = sheet.cell(row, col), oldFormula = sheet.formulas[key]
                let old = oldFormula ?? cell.editText
                let new = old.replacingOccurrences(of: query, with: replacement, options: .caseInsensitive)
                guard old != new else { continue }
                let value: CellValue, formula: String?
                if oldFormula == nil, case .text = cell {
                    value = new.isEmpty ? .empty : .text(new)
                    formula = nil
                } else {
                    (value, formula) = doc.parseInput(new, sheet: sheetIndex, row: row, col: col)
                }
                changes.append(CellChange(sheet: sheetIndex, row: row, col: col, value: value, formula: formula))
            }
        }
        apply(changes, name: "替换内容")
        flash("已替换 \(changes.count) 个单元格")
    }
}
