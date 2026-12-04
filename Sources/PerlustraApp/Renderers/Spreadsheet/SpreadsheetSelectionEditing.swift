import AppKit
import PerlustraCore

extension SpreadsheetRenderer {
    var activeStyle: CellStyle {
        guard visible.indices.contains(active.row) else { return CellStyle() }
        return workbook.style(sheetIndex, visible[active.row], active.col) ?? workbook.styles.first ?? CellStyle()
    }

    var gridEditable: Bool { viewMode == 0 && workbookLoaded && !sheet.isChartSheet }
    var canFormat: Bool { gridEditable && saveBase != nil }

    func selectionContainsCell(row: Int, col: Int, in rect: GridRect) -> Bool {
        guard rect.kind != .cells, let merge = mergeArea(row: row, col: col) else { return true }
        return rect.contains(merge.area)
    }

    var canEditActiveCell: Bool {
        guard gridEditable, visible.indices.contains(active.row) else { return false }
        guard let merge = mergeArea(row: active.row, col: active.col), let rect = rects.last, rect.kind != .cells else { return true }
        return rect.contains(merge.area) && merge.topLeft == active
    }

    func selectionKeys(limit: Int = 1_000_000, includePartialMerges: Bool = false) -> Set<Int>? {
        var keys = Set<Int>()
        for rect in rects {
            let cols = layout.cols.filter { (rect.c0...rect.c1).contains($0) }
            for r in visible.indices.clamped(to: rect.r0..<(rect.r1 + 1)) {
                let row = visible[r]
                for c in cols where includePartialMerges || selectionContainsCell(row: r, col: c, in: rect) {
                    keys.insert(Sheet.key(row, c))
                    if keys.count > limit { return nil }
                }
            }
        }
        return keys
    }

    func editNotice(_ text: String) { host?.showNotice(text, style: .warning, action: nil) }

    func applyFormat(_ change: CellFormatChange) {
        guard canFormat else { return }
        endEditing(commit: true)
        guard let keys = selectionKeys() else { editNotice("一次最多可修改 100 万个单元格"); return }
        let before = snapshot()
        guard doc.format(keys, sheet: sheetIndex, change: change) else { return }
        finishSelectionEdit(before, name: "设置单元格格式")
    }

    func finishSelectionEdit(_ before: Snapshot, name: String) {
        registerUndo(restoring: before, name: name)
        markDirty()
        autoWidthsFor = -1
        reloadSheet()
    }

    func gridShortcut(_ key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard gridEditable else { return false }
        if modifiers == [.command, .shift], key == "v" {
            gridPasteFromClipboard(.values)
            return true
        }
        guard modifiers == .command else { return false }
        if key == "d" || key == "r" {
            fillSelection(down: key == "d")
            return true
        }
        guard canFormat else { return false }
        switch key {
        case "1": showCellFormat = true
        case "b": applyFormat(.bold(!activeStyle.bold))
        case "i": applyFormat(.italic(!activeStyle.italic))
        case "u": applyFormat(.underline(!activeStyle.underline))
        default: return false
        }
        return true
    }
}
