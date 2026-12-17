import Foundation

/// One cell's content before/after an edit (sheet coordinates).
public struct CellChange: Sendable, Equatable {
    public var sheet: Int, row: Int, col: Int
    public var value: CellValue
    public var formula: String?
    public var richText: [RichRun]?
    public var delimitedLiteral: String?
    public init(
        sheet: Int, row: Int, col: Int, value: CellValue, formula: String?, richText: [RichRun]? = nil,
        delimitedLiteral: String? = nil
    ) {
        self.sheet = sheet
        self.row = row
        self.col = col
        self.value = value
        self.formula = formula
        self.richText = richText
        self.delimitedLiteral = delimitedLiteral
    }
}

/// An open workbook plus everything changed since it was last saved: edited cells,
/// inserted/deleted rows and columns, and resized rows/columns. It knows nothing about
/// views — the grid edits it, and undo keeps copies of it (it is a value).
public struct SpreadsheetDocument: Sendable {
    public var workbook: Workbook
    public private(set) var edited: [Int: Set<Int>] = [:]
    public private(set) var structure: [Int: [StructOp]] = [:]
    public private(set) var layoutEdits: [Int: SheetLayoutEdits] = [:]
    var recalculatedCells: [Int: Set<Int>] = [:]
    var addedSheets: [Int] = []
    /// Names of renamed sheets in the current on-disk workbook, keyed by stable sheet position.
    var renamedSheets: [Int: String] = [:]
    var formulaRemoved = false
    var formattedCells: [Int: Set<Int>] = [:]
    var derivedFormats: [DerivedCellFormat] = []
    var formatIDs: [CellFormatVariant: Int] = [:]
    var formatOrigins: [Int: Int] = [:]
    /// Sheets whose merged cells were merged or unmerged by hand.
    public private(set) var mergesChanged: Set<Int> = []

    public init(workbook: Workbook) { self.workbook = workbook }

    public var hasChanges: Bool {
        edited.values.contains { !$0.isEmpty } || structure.values.contains { !$0.isEmpty }
            || layoutEdits.values.contains { !$0.isEmpty } || !mergesChanged.isEmpty || !addedSheets.isEmpty || formattedCells.values.contains { !$0.isEmpty }
            || !renamedSheets.isEmpty
    }

    public mutating func markSaved() {
        edited = [:]
        structure = [:]
        layoutEdits = [:]
        mergesChanged = []
        formattedCells = [:]
        derivedFormats = []
        recalculatedCells = [:]
        formulaRemoved = false
        addedSheets = []
        renamedSheets = [:]
    }

    // MARK: Cells

    /// Interprets typed input like a spreadsheet: "=…" formula, dates for date-formatted
    /// cells, TRUE/FALSE, numbers, else text.
    public func parseInput(_ text: String, sheet si: Int, row: Int, col: Int) -> (CellValue, String?) {
        let t = text
        if t.isEmpty { return (.empty, nil) }
        if workbook.style(si, row, col)?.numberFormat == "@" { return (.text(t), nil) }
        if t.hasPrefix("="), t.count > 1 { return (.empty, t) }
        if let fmt = workbook.style(si, row, col)?.numberFormat, StylesParser.isDateFormat(fmt), let d = CellValue.parseDate(t) { return (.date(d), nil) }
        if case .date = workbook.sheets[si].cell(row, col), let d = CellValue.parseDate(t) { return (.date(d), nil) }
        if ["TRUE", "FALSE"].contains(t.uppercased()) { return (.bool(t.uppercased() == "TRUE"), nil) }
        return (CellValue.infer(t), nil)
    }

    public func inputChange(_ input: String, sheet si: Int, row: Int, col: Int) -> CellChange {
        let (value, formula) = parseInput(input, sheet: si, row: row, col: col)
        var change = CellChange(sheet: si, row: row, col: col, value: value, formula: formula)
        if workbook.csv != nil, formula == nil, !input.isEmpty, value.editText != input {
            change.delimitedLiteral = input
        }
        return change
    }

    /// Writes cells, evaluates new formulas and refreshes dependent ones.
    /// Returns the changes that undo this one (apply them in that order).
    @discardableResult
    public mutating func apply(_ changes: [CellChange]) -> [CellChange] {
        var undo: [CellChange] = []
        undo.reserveCapacity(changes.count)
        var splitGroups: [Int: Set<String>] = [:]
        for ch in changes {
            let key = Sheet.key(ch.row, ch.col)
            if let group = workbook.sheets[ch.sheet].sharedGroups[key] { splitGroups[ch.sheet, default: []].insert(group) }
            if workbook.sheets[ch.sheet].formulas[key] != nil && ch.formula == nil { formulaRemoved = true }
            undo.append(
                CellChange(
                    sheet: ch.sheet, row: ch.row, col: ch.col,
                    value: workbook.sheets[ch.sheet].cell(ch.row, ch.col),
                    formula: workbook.sheets[ch.sheet].formulas[key],
                    richText: workbook.sheets[ch.sheet].richText[key],
                    delimitedLiteral: workbook.sheets[ch.sheet].delimitedLiterals[key]))
            while workbook.sheets[ch.sheet].rows.count <= ch.row {
                workbook.sheets[ch.sheet].rows.append([])
            }
            while workbook.sheets[ch.sheet].rows[ch.row].count <= ch.col {
                workbook.sheets[ch.sheet].rows[ch.row].append(.empty)
            }
            workbook.sheets[ch.sheet].rows[ch.row][ch.col] = ch.value
            workbook.sheets[ch.sheet].formulas[key] = ch.formula
            workbook.sheets[ch.sheet].richText[key] = ch.richText
            if workbook.csv != nil {
                workbook.sheets[ch.sheet].delimitedLiterals[key] = ch.delimitedLiteral
            }
            if ch.col >= workbook.sheets[ch.sheet].columnCount {
                workbook.sheets[ch.sheet].columnCount = ch.col + 1
            }
            edited[ch.sheet, default: []].insert(key)
        }
        for (si, groups) in splitGroups {
            // Editing the master must not leave its unedited followers pointing at a missing formula.
            for (key, group) in workbook.sheets[si].sharedGroups where groups.contains(group) {
                edited[si, default: []].insert(key)
                workbook.sheets[si].sharedGroups.removeValue(forKey: key)
            }
        }
        for ch in changes where ch.formula != nil {
            let v = FormulaEngine.evaluate(ch.formula!, in: FormulaContext(workbook: workbook, sheet: ch.sheet))
            workbook.sheets[ch.sheet].rows[ch.row][ch.col] = v.cell
        }
        recalculate()
        return undo.reversed()
    }

    /// Re-evaluates the workbook's formulas. Results Perlustra's engine cannot produce
    /// (unsupported functions) keep the value Excel stored. Large workbooks are left alone.
    public mutating func recalculate(limit: Int = 5000) {
        let total = workbook.sheets.reduce(0) { $0 + $1.formulas.count }
        guard total > 0, total <= limit else { return }
        for _ in 0..<2 {
            for si in workbook.sheets.indices {
                for (k, f) in workbook.sheets[si].formulas.sorted(by: { $0.key < $1.key }) {
                    let v = FormulaEngine.evaluate(f, in: FormulaContext(workbook: workbook, sheet: si))
                    if case .error(let e) = v, e.hasPrefix("#NAME?") || e.hasPrefix("#ERROR") { continue }
                    let r = k / 16384, c = k % 16384
                    guard r < workbook.sheets[si].rows.count, c < workbook.sheets[si].rows[r].count else { continue }
                    if workbook.sheets[si].rows[r][c] != v.cell {
                        workbook.sheets[si].rows[r][c] = v.cell
                        recalculatedCells[si, default: []].insert(k)
                    }
                }
            }
        }
    }

    // MARK: Rows and columns

    /// Inserts/deletes rows or columns of one sheet. Pending edits and size changes move with
    /// their cells; every formula will be written out again on save (moved references stay
    /// right, shared formulas become plain ones).
    public mutating func perform(_ ops: [StructOp], sheet si: Int) {
        guard workbook.sheets.indices.contains(si) else { return }
        for op in ops {
            workbook.apply(op, sheet: si)
            let frozenRows = workbook.sheets[si].frozenRows
            switch op {
            case .insertRows(let at, let count) where at < frozenRows:
                setFrozenRows(min(FormulaRefs.maxRow, frozenRows + count), sheet: si)
            case .deleteRows(let at, let count) where at < frozenRows:
                setFrozenRows(frozenRows - min(count, frozenRows - at), sheet: si)
            default: break
            }
            structure[si, default: []].append(op)
            func moved(_ keys: Set<Int>) -> Set<Int> {
                Set(
                    keys.compactMap { k in
                        let r = k / 16384, c = k % 16384
                        if op.isRowOp { return op.map(r).map { Sheet.key($0, c) } }
                        return op.map(c).flatMap { $0 <= FormulaRefs.maxCol ? Sheet.key(r, $0) : nil }
                    })
            }
            edited[si] = edited[si].map(moved)
            formattedCells[si] = formattedCells[si].map(moved)
            recalculatedCells[si] = recalculatedCells[si].map(moved)
            if var lay = layoutEdits[si] {
                if op.isRowOp {
                    lay.rows = Set(lay.rows.compactMap(op.map)); lay.rowVisibility = Set(lay.rowVisibility.compactMap(op.map))
                } else {
                    lay.cols = Set(lay.cols.compactMap(op.map)); lay.columnVisibility = Set(lay.columnVisibility.compactMap(op.map))
                }
                layoutEdits[si] = lay
            }
            // Inserted cells that carry formatting must be written out to keep it.
            switch op {
            case .insertRows(let at, let n):
                for k in workbook.sheets[si].styleIDs.keys where (at..<at + n).contains(k / 16384) { edited[si, default: []].insert(k) }
            case .insertColumns(let at, let n):
                for k in workbook.sheets[si].styleIDs.keys where (at..<at + n).contains(k % 16384) { edited[si, default: []].insert(k) }
            default: break
            }
        }
        for i in workbook.sheets.indices where !workbook.sheets[i].formulas.isEmpty {
            edited[i, default: []].formUnion(workbook.sheets[i].formulas.keys)
            workbook.sheets[i].sharedGroups = [:]
        }
        recalculate()
    }

    /// Formulas anywhere in the workbook that lost a target (#REF!).
    public var brokenReferenceCount: Int {
        workbook.sheets.reduce(0) { $0 + $1.formulas.values.filter { $0.contains("#REF!") }.count }
    }

    // MARK: Merged cells

    /// Non-empty cells other than the top-left that merging `m` would clear (Excel keeps only
    /// the top-left value).
    public func cellsClearedByMerging(_ m: MergeRange, sheet si: Int) -> Int {
        let s = workbook.sheets[si]
        var n = 0
        for r in m.r0...m.r1 {
            for c in m.c0...m.c1 where !(r == m.r0 && c == m.c0) {
                if !s.cell(r, c).isEmpty || s.formulas[Sheet.key(r, c)] != nil { n += 1 }
            }
        }
        return n
    }

    /// Merges a range: existing merges inside or overlapping it are absorbed, and every
    /// cell but the top-left is emptied.
    public mutating func merge(_ m: MergeRange, sheet si: Int) {
        guard m.r1 > m.r0 || m.c1 > m.c0 else { return }
        var clear: [CellChange] = []
        let s = workbook.sheets[si]
        for r in m.r0...m.r1 {
            for c in m.c0...m.c1 where !(r == m.r0 && c == m.c0) {
                if !s.cell(r, c).isEmpty || s.formulas[Sheet.key(r, c)] != nil {
                    clear.append(CellChange(sheet: si, row: r, col: c, value: .empty, formula: nil))
                }
            }
        }
        if !clear.isEmpty { apply(clear) }
        workbook.sheets[si].merges.removeAll { $0.overlaps(m) }
        workbook.sheets[si].merges.append(m)
        mergesChanged.insert(si)
    }

    /// Unmerges every merged range that overlaps `area`; returns how many were split.
    @discardableResult
    public mutating func unmerge(_ area: MergeRange, sheet si: Int) -> Int {
        let before = workbook.sheets[si].merges.count
        workbook.sheets[si].merges.removeAll { $0.overlaps(area) }
        let n = before - workbook.sheets[si].merges.count
        if n > 0 { mergesChanged.insert(si) }
        return n
    }

    /// Changes the leading sheet rows pinned by the pane, independently of the table header.
    @discardableResult
    public mutating func setFrozenRows(_ rows: Int, sheet si: Int, persist: Bool = true) -> Bool {
        guard workbook.sheets.indices.contains(si), !workbook.sheets[si].isChartSheet,
            (0...FormulaRefs.maxRow).contains(rows),
            !workbook.sheets[si].hasSheetView || workbook.sheets[si].frozenRows != rows
        else { return false }
        workbook.sheets[si].hasSheetView = true
        workbook.sheets[si].frozenRows = rows
        if persist && workbook.csv == nil { layoutEdits[si, default: SheetLayoutEdits()].freezeRowsChanged = true }
        return true
    }

    // MARK: Sizes

    /// Sets a column width (Excel character units). With `persist` false (or in a text file,
    /// which has no widths) it only changes the view and is not a change to save.
    public mutating func setColumnWidth(_ chars: Double, sheet si: Int, column c: Int, persist: Bool = true) {
        workbook.sheets[si].columnWidths[c] = chars
        if persist && workbook.csv == nil { layoutEdits[si, default: SheetLayoutEdits()].cols.insert(c) }
    }

    /// Sets a row height in points, marking it as sized by hand.
    public mutating func setRowHeight(_ points: Double, sheet si: Int, row r: Int, persist: Bool = true) {
        workbook.sheets[si].rowHeights[r] = points
        workbook.sheets[si].customHeightRows.insert(r)
        if persist && workbook.csv == nil { layoutEdits[si, default: SheetLayoutEdits()].rows.insert(r) }
    }

    public mutating func setVisibility(sheet si: Int, rows: Set<Int>, cols: Set<Int>, hidden: Bool) {
        if hidden {
            workbook.sheets[si].hiddenRows.formUnion(rows)
            workbook.sheets[si].hiddenColumns.formUnion(cols)
        } else {
            workbook.sheets[si].hiddenRows.subtract(rows)
            workbook.sheets[si].hiddenColumns.subtract(cols)
        }
        layoutEdits[si, default: SheetLayoutEdits()].rowVisibility.formUnion(rows)
        layoutEdits[si, default: SheetLayoutEdits()].columnVisibility.formUnion(cols)
    }

    // MARK: Saving

    /// True when the original file can take the changes directly (CSV, or an .xlsx we patch).
    public static func canWriteInPlace(_ url: URL, isCSV: Bool) -> Bool {
        isCSV || ["xlsx", "xlsm", "xltx"].contains(url.pathExtension.lowercased())
    }

    /// Writes the document to `dest`. CSV/TSV destinations get the values of `sheet`; .xlsx
    /// destinations patch `base` (keeping all formatting) or, without one, become a new workbook.
    /// Returns false when a CSV had to fall back to UTF-8 because its encoding could not hold
    /// some characters. Runs on any thread.
    public func write(to dest: URL, base: URL?, sheet si: Int) throws -> Bool {
        try workbook.requireCompleteContent()
        let ext = dest.pathExtension.lowercased()
        let excelExport = ["xlsx", "xlsm", "xltx"].contains(ext)
        if ["csv", "tsv", "txt", "tab"].contains(ext) || (workbook.csv != nil && !excelExport) {
            let fmt =
                workbook.csv
                ?? CSVFormat(delimiter: ext == "tsv" ? 9 : 44, encoding: .utf8, bom: true, crlf: true)
            return try CSVWriter.write(
                rows: workbook.sheets[si].rows, format: fmt, to: dest,
                literals: workbook.sheets[si].delimitedLiterals)
        }
        if let base {
            try XLSXPatcher.saveEdits(
                base: base, to: dest, workbook: workbook, edited: edited, structure: structure,
                layout: layoutEdits, mergesChanged: mergesChanged, formatted: formattedCells, derived: derivedFormats, recalculated: recalculatedCells,
                formulaRemoved: formulaRemoved, addedSheets: addedSheets, renamedSheets: renamedSheets)
        } else {
            try XLSXWriter.write(sheets: workbook.sheets.map { (name: $0.name, rows: $0.rows, formulas: $0.formulas) }, to: dest)
        }
        return true
    }
}

extension SheetQuery {
    /// Keeps the header row, hidden rows/columns, filters and sort pointing at the same
    /// cells after rows or columns were inserted or deleted.
    public mutating func apply(_ op: StructOp) {
        if op.isRowOp {
            if let h = headerRowIndex { headerRowIndex = op.map(h) }
            hiddenRows = Set(hiddenRows.compactMap(op.map))
        } else {
            hiddenColumns = Set(hiddenColumns.compactMap(op.map))
            var f: [Int: FilterRule] = [:]
            for (c, rule) in filters { if let nc = op.map(c) { f[nc] = rule } }
            filters = f
            sortColumn = sortColumn.flatMap(op.map)
        }
    }
}
