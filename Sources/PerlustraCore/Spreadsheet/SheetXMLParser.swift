import Foundation

/// Streams a worksheet: <row><c r="B3" t="s" s="2"><f>…</f><v>…</v></c></row>.
final class SheetXMLParser: NSObject, XMLParserDelegate {
    let shared: [String]
    let dateStyles: Set<Int>
    var rows: [[CellValue]] = []
    var formulas: [Int: String] = [:]
    private var r = -1, c = 0
    private var type = "", style = 0
    private var value = "", formula = ""
    private var inV = false, inF = false, inIsT = false
    private var nextRow = 0, nextCol = 0
    var styleIDs: [Int: Int] = [:]
    var rowStyleIDs: [Int: Int] = [:], columnStyleIDs: [Int: Int] = [:]
    var colWidths: [Int: Double] = [:]
    var rowHeights: [Int: Double] = [:]
    var customHeightRows = Set<Int>()
    var defaultRowHeight: Double?
    private var fType = "", fShared = ""
    private var sharedGroups: [Int: String] = [:]
    private var sharedMasters: [String: (formula: String, r: Int, c: Int)] = [:]
    /// Slaves that appeared before their master. Resolved once the sheet is finished.
    private var pendingShared: [(si: String, r: Int, c: Int)] = []
    var hiddenRows = Set<Int>()
    var hiddenCols = Set<Int>()
    var merges: [MergeRange] = []
    var frozenRows = 0, frozenCols = 0
    private var hasSheetView = false, insideFirstSheetView = false
    var showGrid = true
    var zoomScale: Double = 100
    var defaultColWidth: Double?

    let sharedRich: [Int: [RichRun]]
    var richText: [Int: [RichRun]] = [:]
    private var inline: RichRunReader
    private var inIs = false
    private var conditional: ConditionalFormatReader

    init(shared: [String], sharedRich: [Int: [RichRun]] = [:], dateStyles: Set<Int>, color: @escaping ([String: String]) -> RGBA? = { _ in nil }) {
        self.shared = shared; self.sharedRich = sharedRich; self.dateStyles = dateStyles
        inline = RichRunReader(color: color)
        conditional = ConditionalFormatReader(color: color)
    }

    private func resolvePendingShared() {
        for item in pendingShared {
            guard let m = sharedMasters[item.si] else { continue }
            let shifted = FormulaRefs.shifted(m.formula, rows: item.r - m.r, cols: item.c - m.c)
            formulas[Sheet.key(item.r, item.c)] = "=" + shifted
        }
        pendingShared.removeAll()
    }

    func makeSheet(name: String) -> Sheet {
        resolvePendingShared()
        var s = Sheet(name: name, rows: rows, formulas: formulas)
        s.sharedGroups = sharedGroups
        s.styleIDs = styleIDs
        s.rowStyleIDs = rowStyleIDs
        s.columnStyleIDs = columnStyleIDs
        s.columnWidths = colWidths
        s.rowHeights = rowHeights
        s.customHeightRows = customHeightRows
        s.defaultRowHeight = defaultRowHeight
        s.hiddenRows = hiddenRows
        s.hiddenColumns = hiddenCols
        s.merges = merges
        s.hasSheetView = hasSheetView
        s.frozenRows = frozenRows
        s.frozenColumns = frozenCols
        s.showGridLines = showGrid
        s.zoomScale = zoomScale
        s.defaultColumnWidth = defaultColWidth
        s.richText = richText
        s.conditionalFormats = conditional.rules
        s.otherConditionalFormats = conditional.unsupported
        // Empty rows still covered by a merged area or sized by hand belong to the layout.
        // A merge that runs to the last Excel row must not materialise a million empty rows.
        let padCap = min(SpreadsheetReader.maxRows - 1, s.rows.count + SpreadsheetReader.maxLayoutPadding)
        let mergeEnd = merges.map(\.r1).max() ?? -1
        let heightEnd = customHeightRows.filter { $0 < s.rows.count + 64 }.max() ?? -1
        let styleEnd = styleIDs.keys.map { $0 / 16384 }.max() ?? -1
        let lastLayoutRow = min(max(mergeEnd, heightEnd, styleEnd), padCap)
        if lastLayoutRow >= s.rows.count && lastLayoutRow < SpreadsheetReader.maxRows {
            let extra = lastLayoutRow + 1 - s.rows.count
            s.rows.append(contentsOf: Array(repeating: [], count: extra))
        }
        if let mc = merges.map(\.c1).max(), mc >= s.columnCount, mc < 16384 { s.columnCount = mc + 1 }
        // Styled-but-empty columns (e.g. a coloured band) still count as part of the sheet.
        let styledCols = styleIDs.keys.map { $0 % 16384 }.max().map { $0 + 1 } ?? 0
        s.columnCount = max(s.columnCount, min(styledCols, s.columnCount + 26))
        return s
    }

    private(set) var omittedContent = false

    @discardableResult
    func run(_ data: Data) -> Bool {
        (try? XLSXPart.read(data, "worksheet", into: self)) != nil
    }

    static func parseRef(_ s: String) -> (Int, Int)? {
        MergeRange.cellRef(s)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        if ConditionalFormatReader.handles(name) { conditional.start(name, a) }
        switch name {
        case "row":
            let number = a["r"].flatMap(Int.init) ?? nextRow + 1
            r = (1...FormulaRefs.maxRow + 1).contains(number) ? number - 1 : -1
            nextRow = r + 1
            nextCol = 0
            if let id = a["s"].flatMap(Int.init), ["1", "true"].contains(a["customFormat"] ?? "") { rowStyleIDs[r] = id }
            if let ht = a["ht"].flatMap(Double.init) {
                rowHeights[r] = ht
                if a["customHeight"] == "1" || a["customHeight"] == "true" { customHeightRows.insert(r) }
            }
            if a["hidden"] == "1" || a["hidden"] == "true" { hiddenRows.insert(r) }
        case "col":
            guard let lo = a["min"].flatMap(Int.init), let hi = a["max"].flatMap(Int.init), lo >= 1, hi >= lo, lo <= 16384 else { return }
            let w = a["width"].flatMap(Double.init)
            let hidden = a["hidden"] == "1" || a["hidden"] == "true"
            let id = a["style"].flatMap(Int.init)
            for c in (lo - 1)...min(hi - 1, FormulaRefs.maxCol) {
                if let id { columnStyleIDs[c] = id }
                if let w { colWidths[c] = w }
                if hidden { hiddenCols.insert(c) }
            }
        case "mergeCell": if let ref = a["ref"], let m = MergeRange.parse(ref) { merges.append(m) }
        case "pane":
            guard insideFirstSheetView else { return }
            if a["state"] == "frozen" || a["state"] == "frozenSplit" {
                if let count = a["ySplit"].flatMap(Double.init), (0...Double(FormulaRefs.maxRow)).contains(count) { frozenRows = Int(count) }
                if let count = a["xSplit"].flatMap(Double.init), (0...Double(FormulaRefs.maxCol)).contains(count) { frozenCols = Int(count) }
            }
        case "sheetView":
            guard !hasSheetView else { return }
            hasSheetView = true
            insideFirstSheetView = true
            if a["showGridLines"] == "0" || a["showGridLines"] == "false" { showGrid = false }
            if let z = a["zoomScale"].flatMap(Double.init), z >= 10, z <= 400 { zoomScale = z }
        case "sheetFormatPr":
            defaultColWidth = a["defaultColWidth"].flatMap(Double.init)
            defaultRowHeight = a["defaultRowHeight"].flatMap(Double.init)
        case "c":
            if let ref = a["r"] {
                guard let (rr, cc) = Self.parseRef(ref) else { c = -1; return }
                r = rr; c = cc
            } else {
                c = nextCol
            }
            nextCol = c + 1
            type = a["t"] ?? "n"
            let explicit = a["s"].flatMap(Int.init)
            style = explicit ?? rowStyleIDs[r] ?? columnStyleIDs[c] ?? 0
            if let explicit, r >= 0, (0...FormulaRefs.maxCol).contains(c), explicit != 0 || rowStyleIDs[r] != nil || columnStyleIDs[c] != nil {
                styleIDs[Sheet.key(r, c)] = explicit
            }
            value = ""; formula = ""; fType = ""; fShared = ""
            inline.reset()
        case "is": inIs = true
        case "v": inV = true
        case "f":
            inF = true
            fType = a["t"] ?? ""
            fShared = a["si"] ?? ""
        case "t": inIsT = true
        default: if inIs { inline.start(name, a) }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) {
        if inV { value += s } else if inF { formula += s } else if inIsT { value += s; if inIs { inline.text(s) } } else { conditional.characters(s) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if ConditionalFormatReader.handles(name) { conditional.end(name) }
        switch name {
        case "sheetView": insideFirstSheetView = false
        case "v": inV = false
        case "f": inF = false
        case "r", "rPr": if inIs { inline.end(name) }
        case "t": inIsT = false
        case "is": inIs = false
        case "c":
            // Keep sparse previews bounded. A skipped value makes the preview unsafe for edits.
            guard r >= 0, r < SpreadsheetReader.maxRows, c >= 0, c <= FormulaRefs.maxCol,
                r <= rows.count + SpreadsheetReader.maxLayoutPadding
            else {
                if !value.isEmpty || !formula.isEmpty || !fType.isEmpty { omittedContent = true }
                return
            }
            // Text in mixed formats: from the shared table, or written inline.
            if type == "s", let i = Int(value), let runs = sharedRich[i] {
                richText[Sheet.key(r, c)] = runs
            } else if type == "inlineStr", let runs = inline.formatted {
                richText[Sheet.key(r, c)] = runs
            }
            let cell: CellValue
            switch type {
            case "s":
                if let index = Int(value), shared.indices.contains(index) {
                    cell = .text(shared[index])
                } else {
                    if !value.isEmpty { omittedContent = true }
                    cell = .empty
                }
            case "str", "inlineStr": cell = value.isEmpty ? .empty : .text(value)
            case "b": cell = .bool(value == "1")
            case "e": cell = .error(value)
            default:
                if let d = Double(value), d.isFinite {
                    cell = dateStyles.contains(style) ? .date(d) : .number(d)
                } else {
                    cell = value.isEmpty ? .empty : .text(value)
                }
            }
            while rows.count <= r { rows.append([]) }
            if !cell.isEmpty || !formula.isEmpty {
                while rows[r].count < c { rows[r].append(.empty) }
                if rows[r].count == c { rows[r].append(cell) } else { rows[r][c] = cell }
            }
            // Shared formulas: the first cell carries the text, the others repeat it shifted.
            if fType == "shared", !fShared.isEmpty {
                sharedGroups[Sheet.key(r, c)] = fShared
                if !formula.isEmpty {
                    sharedMasters[fShared] = (formula, r, c)
                } else if let m = sharedMasters[fShared] {
                    formula = FormulaRefs.shifted(m.formula, rows: r - m.r, cols: c - m.c)
                } else {
                    pendingShared.append((fShared, r, c))
                }
            }
            if !formula.isEmpty {
                formulas[Sheet.key(r, c)] = "=" + formula
                if rows[r].count <= c { while rows[r].count < c { rows[r].append(.empty) }; rows[r].append(cell) }
            }
        default: break
        }
    }
}
