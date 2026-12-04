import Foundation

/// A command changes one property of every selected cell. On disk it derives a new XF
/// from that cell's original XF, including properties the renderer does not understand.
public enum CellFormatChange: Hashable, Sendable {
    case bold(Bool), italic(Bool), underline(Bool), strike(Bool)
    case fontName(String), fontSize(Double), fontColor(RGBA?), fill(RGBA?)
    case horizontal(HAlign), vertical(VAlign), wrap(Bool)
    case borders(BorderSides), numberFormat(String)
    case clear

    func applied(to base: CellStyle) -> CellStyle {
        var style = base
        switch self {
        case .bold(let value): style.bold = value
        case .italic(let value): style.italic = value
        case .underline(let value): style.underline = value
        case .strike(let value): style.strike = value
        case .fontName(let value): style.fontName = value
        case .fontSize(let value): style.fontSize = value
        case .fontColor(let value): style.fontColor = value
        case .fill(let value): style.fill = value
        case .horizontal(let value): style.hAlign = value
        case .vertical(let value): style.vAlign = value
        case .wrap(let value): style.wrap = value
        case .borders(let value): style.borders = value; style.borderColor = nil
        case .numberFormat(let value): style.numberFormat = value == "General" ? nil : value
        case .clear: return CellStyle()
        }
        return style
    }
}

struct DerivedCellFormat: Hashable, Sendable {
    let base: Int
    let change: CellFormatChange
}

/// Only formats descended from the same original XF may be coalesced: two originals can
/// look identical here but differ in protection, theme, or other Excel-only properties.
struct CellFormatVariant: Hashable, Sendable {
    let original: Int
    let style: CellStyle
}

extension SpreadsheetDocument {
    /// Keys are sheet coordinates. A batch is one undoable change, even when several
    /// disjoint view rectangles map to the same cell after filtering or merging.
    @discardableResult
    public mutating func format(_ keys: Set<Int>, sheet si: Int, change: CellFormatChange) -> Bool {
        guard workbook.sheets.indices.contains(si), !workbook.sheets[si].isChartSheet else { return false }
        var replacements: [Int: Int] = [:]
        var changed = false
        for key in keys where key >= 0 && key / 16384 < SpreadsheetReader.maxRows {
            let old = workbook.sheets[si].styleID(row: key / 16384, column: key % 16384)
            guard workbook.styles.indices.contains(old) else { continue }
            let id: Int
            if let cached = replacements[old] {
                id = cached
            } else {
                let original = formatOrigins[old] ?? old
                let style = change.applied(to: workbook.styles[old])
                let variant = CellFormatVariant(original: original, style: style)
                if change == .clear {
                    id = 0
                } else if style == workbook.styles[original] {
                    id = original
                } else if let existing = formatIDs[variant] {
                    id = existing
                } else if style == workbook.styles[old] {
                    id = old
                } else {
                    id = workbook.styles.count
                    workbook.styles.append(style)
                    derivedFormats.append(DerivedCellFormat(base: old, change: change))
                    formatIDs[variant] = id
                    formatOrigins[id] = original
                }
                replacements[old] = id
            }
            if setStyleID(id, for: key, sheet: si) { changed = true }
        }
        return changed
    }

    /// Used when pasting or filling cells within the same workbook.
    @discardableResult
    public mutating func setStyleID(_ id: Int, for key: Int, sheet si: Int) -> Bool {
        guard workbook.sheets.indices.contains(si), workbook.styles.indices.contains(id), key >= 0,
            key / 16384 < SpreadsheetReader.maxRows, workbook.sheets[si].styleID(row: key / 16384, column: key % 16384) != id
        else { return false }
        let inherited = workbook.sheets[si].rowStyleIDs[key / 16384] ?? workbook.sheets[si].columnStyleIDs[key % 16384] ?? 0
        workbook.sheets[si].styleIDs[key] = id == 0 && inherited == 0 ? nil : id
        formattedCells[si, default: []].insert(key)
        let row = key / 16384
        if row >= workbook.sheets[si].rows.count {
            workbook.sheets[si].rows.append(contentsOf: repeatElement([], count: row + 1 - workbook.sheets[si].rows.count))
        }
        let col = key % 16384
        let isDate = workbook.styles[id].numberFormat.map(StylesParser.isDateFormat) ?? false
        switch workbook.sheets[si].cell(row, col) {
        case .number(let n) where isDate: workbook.sheets[si].rows[row][col] = .date(n)
        case .date(let n) where !isDate: workbook.sheets[si].rows[row][col] = .number(n)
        default: break
        }
        workbook.sheets[si].columnCount = max(workbook.sheets[si].columnCount, key % 16384 + 1)
        return true
    }
}
