import AppKit
import PerlustraCore

enum GridPasteMode {
    case all, values, formats

    var undoName: String {
        switch self {
        case .all: return "粘贴"
        case .values: return "仅粘贴值"
        case .formats: return "仅粘贴格式"
        }
    }
}

/// The public pasteboard carries Excel-compatible TSV. A local copy also retains the typed
/// value, style and formula origin, including across worksheets of this workbook.
struct GridClipboard {
    struct Cell {
        let row: Int, col: Int
        let value: CellValue
        let formula: String?
        let style: Int
        let runs: [RichRun]?
        let delimitedLiteral: String?
        let isMergeCovered: Bool

        func hasContent(for mode: GridPasteMode) -> Bool {
            switch mode {
            case .all: return !value.isEmpty || formula != nil || (!isMergeCovered && style != 0)
            case .values: return !value.isEmpty
            case .formats: return !isMergeCovered
            }
        }
    }
    let cells: [[Cell?]]
    let changeCount: Int
    let cut: Bool
}

extension SpreadsheetRenderer {
    func copiedCell(row: Int, col: Int) -> GridClipboard.Cell {
        let key = Sheet.key(row, col)
        return .init(
            row: row, col: col, value: sheet.cell(row, col), formula: sheet.formulas[key],
            style: sheet.styleID(row: row, column: col),
            runs: sheet.richText[key], delimitedLiteral: sheet.delimitedLiterals[key],
            isMergeCovered: mergeCovered.contains(key))
    }

    func gridCopy() { _ = copyCells(cut: false) }

    func gridCut() {
        guard gridEditable, copyCells(cut: true) else { return }
        gridClearSelection()
    }

    private func copyCells(cut: Bool) -> Bool {
        guard let keys = selectionKeys(includePartialMerges: true) else { editNotice("一次最多可拷贝 100 万个单元格"); return false }
        guard !keys.isEmpty else { return false }
        let selectedRows = Set(keys.map { $0 / 16384 }), selectedCols = Set(keys.map { $0 % 16384 })
        let rows = visible.indices.filter { selectedRows.contains(visible[$0]) }, cols = layout.cols.filter(selectedCols.contains)
        guard rows.count * cols.count <= 1_000_000 else { editNotice("选区之间相隔太远，请分别拷贝"); return false }
        let cells: [[GridClipboard.Cell?]] = rows.map { vr in
            let row = visible[vr]
            return cols.map { c in
                guard keys.contains(Sheet.key(row, c)) else { return nil }
                if let merge = mergeArea(row: vr, col: c), !rects.contains(where: { $0.contains(merge.area) }) { return nil }
                return copiedCell(row: row, col: c)
            }
        }
        let display = cells.map { row in
            row.map { cell -> CellValue in
                guard let cell else { return .empty }
                return .text(workbook.formatted(sheetIndex, cell.row, cell.col).text)
            }
        }
        let tsv = CSVWriter.text(rows: display, delimiter: 9, crlf: false).dropLast()
        let board = clipboard
        board.clearContents()
        guard board.setString(String(tsv), forType: .string) else { return false }
        copiedCells = GridClipboard(cells: cells, changeCount: board.changeCount, cut: cut)
        objectWillChange.send()
        return true
    }

    func pasteCell(_ source: GridClipboard.Cell, row: Int, col: Int, shift: Bool) -> CellChange {
        let formula = source.formula.map {
            shift ? FormulaRefs.shifted($0, rows: row - source.row, cols: col - source.col) : $0
        }
        return CellChange(
            sheet: sheetIndex, row: row, col: col, value: source.value, formula: formula,
            richText: source.runs, delimitedLiteral: source.delimitedLiteral)
    }

    private var currentClipboard: GridClipboard? {
        guard let copiedCells, copiedCells.changeCount == clipboard.changeCount else { return nil }
        return copiedCells
    }

    var canPasteValues: Bool {
        gridEditable && !rects.isEmpty && currentClipboard?.cut != true && clipboard.availableType(from: [.string]) != nil
    }

    var canPasteFormats: Bool {
        canFormat && !rects.isEmpty && currentClipboard?.cut == false
    }

    func gridPasteFromClipboard(_ mode: GridPasteMode = .all) {
        guard gridEditable else { return }
        guard let text = clipboard.string(forType: .string) else {
            if mode != .all { editNotice("剪贴板中没有可粘贴的表格内容") }
            return
        }
        endEditing(commit: true)
        gridPaste(text, mode: mode)
    }

    func gridPaste(_ text: String) { gridPaste(text, mode: .all) }

    private func gridPaste(_ text: String, mode: GridPasteMode) {
        guard gridEditable, !rects.isEmpty, visible.indices.contains(active.row) else { return }
        let local = currentClipboard
        if mode != .all && local?.cut == true {
            editNotice("剪切内容请使用普通粘贴")
            return
        }
        if mode == .formats && (local == nil || !canFormat) {
            editNotice("仅能粘贴从当前 Excel 工作簿复制的格式")
            return
        }
        let fields = local == nil ? (text.isEmpty ? [[""]] : CSVParser.parse(text, delimiter: "\t")) : []
        let height = local?.cells.count ?? fields.count
        let width = local?.cells.first?.count ?? fields.map(\.count).max() ?? 0
        guard height > 0, width > 0 else { return }
        var changes: [Int: CellChange] = [:], styles: [Int: Int] = [:]
        let appendAt = max(sheet.rows.count, (visible.max() ?? -1) + 1)
        for rect in rects {
            guard let startCol = layout.position(of: rect.c0), visible.indices.contains(rect.r0) else { continue }
            let selectedWidth = layout.cols.filter { (rect.c0...rect.c1).contains($0) }.count
            let selectedHeight = rect.r1 - rect.r0 + 1
            let tiles = selectedWidth.isMultiple(of: width) && selectedHeight.isMultiple(of: height)
            if rects.count > 1 && !tiles { editNotice("多个选区粘贴时，每块选区的大小应为拷贝区域的整数倍"); return }
            let singleCell = rect.kind == .cells && selectedWidth == 1 && selectedHeight == 1
            if !singleCell && (width > selectedWidth || height > selectedHeight) {
                editNotice("粘贴内容超出选区，请扩大选区或只选左上角的单元格")
                return
            }
            let rows = tiles ? selectedHeight : height, cols = tiles ? selectedWidth : width
            guard rows <= 1_000_000 / cols else { editNotice("一次最多可粘贴 100 万个单元格"); return }
            for i in 0..<rows {
                let vr = rect.r0 + i
                // Extending past a sorted/filtered view appends to the end of the sheet.
                let row = vr < visible.count ? visible[vr] : appendAt + vr - visible.count
                for j in 0..<cols {
                    let pos = startCol + j
                    let col = pos < layout.cols.count ? layout.cols[pos] : max(sheet.columnCount, (layout.cols.last ?? -1) + 1) + pos - layout.cols.count
                    guard row < SpreadsheetReader.maxRows, col <= FormulaRefs.maxCol else { editNotice("粘贴区域超出工作表范围"); return }
                    let key = Sheet.key(row, col), y = i % height, x = j % width
                    let source = local?.cells[y][x]
                    let field = local == nil && x < fields[y].count ? fields[y][x] : nil
                    if mergeCovered.contains(key) || !selectionContainsCell(row: vr, col: col, in: rect) {
                        // Repeating one value can skip covered cells. Skipping one item of a
                        // larger clipboard would silently drop that value or its formatting.
                        let hasContent = source?.hasContent(for: mode) ?? (field?.isEmpty == false)
                        if hasContent && (width > 1 || height > 1) {
                            editNotice("粘贴区域与合并单元格重叠，无法放入所有内容")
                            return
                        }
                        continue
                    }
                    if let source, let local {
                        switch mode {
                        case .all:
                            changes[key] = pasteCell(source, row: row, col: col, shift: !local.cut)
                            styles[key] = source.style
                        case .values:
                            // Dates have a numeric value in Excel; their appearance comes from the destination format.
                            let value = source.value.strictNumber.map(CellValue.number) ?? source.value
                            changes[key] = CellChange(
                                sheet: sheetIndex, row: row, col: col, value: value, formula: nil,
                                delimitedLiteral: source.delimitedLiteral)
                        case .formats:
                            styles[key] = source.style
                        }
                    } else if let field {
                        let change = doc.inputChange(field, sheet: sheetIndex, row: row, col: col)
                        if mode == .values && change.formula != nil {
                            changes[key] = CellChange(
                                sheet: sheetIndex, row: row, col: col, value: .text(field), formula: nil)
                        } else {
                            changes[key] = change
                        }
                    }
                }
                if max(changes.count, styles.count) > 1_000_000 { editNotice("一次最多可粘贴 100 万个单元格"); return }
            }
        }
        applyTransfer(changes, styles: styles, name: mode.undoName)
    }

    func fillSelection(down: Bool) {
        guard gridEditable else { return }
        endEditing(commit: true)
        guard selectionKeys() != nil else { editNotice("一次最多可填充 100 万个单元格"); return }
        var changes: [Int: CellChange] = [:], styles: [Int: Int] = [:]
        for rect in rects {
            let rows = visible.indices.clamped(to: rect.r0..<(rect.r1 + 1))
            let cols = layout.cols.filter { (rect.c0...rect.c1).contains($0) }
            guard let top = rows.first, let left = cols.first else { continue }
            for vr in rows {
                for col in cols where down ? vr != top : col != left {
                    let row = visible[vr], key = Sheet.key(row, col)
                    if mergeCovered.contains(key) || !selectionContainsCell(row: vr, col: col, in: rect) { continue }
                    let sourceRow = down ? top : vr, sourceCol = down ? col : left
                    guard selectionContainsCell(row: sourceRow, col: sourceCol, in: rect) else { continue }
                    let source = copiedCell(row: visible[sourceRow], col: sourceCol)
                    changes[key] = pasteCell(source, row: row, col: col, shift: true)
                    styles[key] = source.style
                }
            }
        }
        applyTransfer(changes, styles: styles, name: down ? "向下填充" : "向右填充")
    }

    func applyTransfer(_ changes: [Int: CellChange], styles: [Int: Int], name: String) {
        guard !changes.isEmpty || !styles.isEmpty else { return }
        let before = snapshot()
        let content = changes.values.filter { ch in
            let key = Sheet.key(ch.row, ch.col)
            return sheet.cell(ch.row, ch.col) != ch.value || sheet.formulas[key] != ch.formula
                || sheet.richText[key] != ch.richText
                || sheet.delimitedLiterals[key] != ch.delimitedLiteral
        }
        var changed = !content.isEmpty
        if changed { doc.apply(content) }
        for (key, id) in styles { if doc.setStyleID(id, for: key, sheet: sheetIndex) { changed = true } }
        if changed { finishSelectionEdit(before, name: name) }
    }
}
