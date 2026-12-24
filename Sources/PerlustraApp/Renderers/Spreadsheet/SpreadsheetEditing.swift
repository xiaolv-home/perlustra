import AppKit
import PerlustraCore
import UniformTypeIdentifiers

/// In-place editing, undo of cell edits, and writing the document to disk.
extension SpreadsheetRenderer {
    // MARK: Editing

    func gridBeginEdit(_ p: GridPoint, typed: String?) {
        guard gridEditable, p != active || canEditActiveCell else { return }
        let target = mergeArea(row: p.row, col: p.col)?.topLeft ?? p
        guard visible.indices.contains(target.row), layout.position(of: target.col) != nil else { return }
        let sheetRow = visible[target.row]
        endEditing(commit: true)
        guard let row = viewRow(ofSheetRow: sheetRow) else { return }
        let p = GridPoint(row: row, col: target.col)
        gridSelect([GridRect(p, p)], active: p, anchor: p)
        grid.scrollTo(row: p.row, col: p.col)
        grid.layoutSubtreeIfNeeded()
        guard let area = cellArea(row: p.row, col: p.col), grid.window != nil else { return }
        let sr = visible[p.row]
        let value = sheet.cell(sr, p.col)
        let original = cellInput(row: sr, col: p.col)
        let color = workbook.formatted(sheetIndex, sr, p.col).color
        let style = look(sr, p.col, value: value, colorOverride: color)
        let e = CellEditor(text: typed ?? original, original: original, look: style, zoom: zoom)
        e.onChange = { [weak self] in self?.refreshUnsavedState() }
        let startSheet = sheetIndex
        e.onFinish = { [weak self] text, move in
            guard let self else { return }
            self.grid.hideEditor()
            self.editor = nil
            guard self.sheetIndex == startSheet else { return }
            if let text { self.writeCell(row: sr, col: p.col, input: text) }
            self.refreshUnsavedState()
            guard let move else { return }
            let L = self.layout
            guard !L.cols.isEmpty, !self.visible.isEmpty else { return }
            var row = self.viewRow(ofSheetRow: sr) ?? p.row
            var column = p.col
            if let merge = self.gridMergeArea(row: row, col: column) {
                if move.row > 0 { row = merge.r1 }
                if move.col > 0 { column = merge.c1 }
            }
            let columnPosition = L.position(of: column) ?? L.position(of: p.col) ?? 0
            let pos = max(0, min(L.cols.count - 1, columnPosition + move.col))
            let next = GridPoint(row: max(0, min(self.visible.count - 1, row + move.row)), col: L.cols[pos])
            self.gridSelect([GridRect(next, next)], active: next, anchor: next)
            self.grid.scrollTo(row: next.row, col: next.col)
            self.grid.window?.makeFirstResponder(self.grid)
        }
        editor = e
        grid.showEditor(e, in: area, row: p.row)
        if editor === e { e.begin() }
        refreshUnsavedState()
    }

    func endEditing(commit: Bool) {
        if commit { commitPendingFormulaInput() } else { formulaDraft = nil }
        editor?.finish(commit: commit)
        refreshUnsavedState()
    }

    private func cellInput(row: Int, col: Int) -> String {
        sheet.cellInput(row: row, column: col)
    }

    func writeCell(row: Int, col: Int, input: String) {
        guard input != cellInput(row: row, col: col) else { return }
        apply([doc.inputChange(input, sheet: sheetIndex, row: row, col: col)], name: "编辑单元格")
    }

    func gridClearSelection() {
        guard gridEditable else { return }
        guard let keys = selectionKeys() else { editNotice("一次最多可修改 100 万个单元格"); return }
        let changes = keys.compactMap { key -> CellChange? in
            let row = key / 16384, col = key % 16384
            guard !sheet.cell(row, col).isEmpty || sheet.formulas[key] != nil else { return nil }
            return CellChange(sheet: sheetIndex, row: row, col: col, value: .empty, formula: nil)
        }
        apply(changes, name: "清除内容")
    }

    /// Applies changes, records undo and refreshes the grid.
    func apply(_ changes: [CellChange], name: String) {
        guard !changes.isEmpty else { return }
        let before = snapshot()
        doc.apply(changes)
        finishSelectionEdit(before, name: name)
    }

    func markDirty() {
        documentRevision += 1
        refreshUnsavedState()
    }

    func refreshUnsavedState() {
        let unsaved = hasUnsavedChanges
        guard reportedUnsavedChanges != unsaved else { return }
        reportedUnsavedChanges = unsaved
        objectWillChange.send()
        host?.rendererDidUpdate()
    }

    func markSaved() {
        doc.markSaved()
        history.removeAllActions()
        markDirty()
    }

    func updateFormulaInput(_ input: String) {
        guard canEditActiveCell else { return }
        let row = visible[active.row], col = active.col
        formulaDraft = input == cellInput(row: row, col: col) ? nil : (row, col, input)
        formulaText = input
        refreshUnsavedState()
    }

    func commitPendingFormulaInput() {
        guard let draft = formulaDraft else { return }
        formulaDraft = nil
        writeCell(row: draft.row, col: draft.col, input: draft.input)
        refreshUnsavedState()
    }

    /// Formula bar Return: write into the active cell (Excel behaviour) and show the result.
    func commitFormulaBar() {
        guard active.row < visible.count else { return }
        let sr = visible[active.row]
        commitPendingFormulaInput()
        let v = sheet.cell(sr, active.col)
        if formulaText.hasPrefix("=") {
            resultIsError = {
                if case .error = v { return true }; return false
            }()
            resultText = workbook.formatted(sheetIndex, sr, active.col).text
        }
        grid.window?.makeFirstResponder(grid)
    }

    /// Exports what is on screen: visible rows in their current order and visible columns.
    func export(asCSV: Bool) {
        guard let f = file, let window = grid.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [asCSV ? .commaSeparatedText : UTType(filenameExtension: "xlsx")!]
        panel.directoryURL = f.url.deletingLastPathComponent()
        panel.nameFieldStringValue = f.url.deletingPathExtension().lastPathComponent + " 导出." + (asCSV ? "csv" : "xlsx")
        panel.message = "导出当前视图（已应用的筛选、排序、隐藏和计算列）"
        let cols = gridVisibleColumns().filter { $0 < sheet.columnCount }
        let rows: [[CellValue]] = visible.filter { $0 < sheet.rows.count }.map { r in cols.map { sheet.cell(r, $0) } }
        let name = sheet.name
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let dest = panel.url else { return }
            do {
                if asCSV {
                    try CSVWriter.write(rows: rows, format: CSVFormat(delimiter: 44, encoding: .utf8, bom: true, crlf: true), to: dest)
                } else {
                    try XLSXWriter.write(sheets: [(name: name, rows: rows, formulas: [:])], to: dest)
                }
                self?.host?.showNotice(
                    "已导出 \(Fmt.number(rows.count)) 行：\(dest.lastPathComponent)", style: .success,
                    action: NoticeAction(title: "在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([dest]) })
            } catch {
                self?.host?.showNotice("导出失败：\(error.localizedDescription)", style: .warning, action: nil)
            }
        }
    }

    func flash(_ text: String) {
        host?.showNotice(text, style: .success, action: nil)
    }
}
