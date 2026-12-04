import Foundation

enum XLSXPaneWriter {
    /// Rewrite the worksheet header without materializing its potentially huge cell grid.
    static func freezeRows(_ rows: Int, in xml: String, prefix: String) throws -> String {
        let sheetDataPattern = "<" + NSRegularExpression.escapedPattern(for: prefix) + #"sheetData\b"#
        guard let start = xml.range(of: sheetDataPattern, options: .regularExpression),
            let root = xml.range(of: #"<([\w.-]+:)?worksheet\b"#, options: .regularExpression)
        else { throw SaveError("无法找到工作表视图") }
        let close = "</\(xml[root].dropFirst())>"
        let head = String(xml[..<start.lowerBound])
        let doc = try XMLDocument(xmlString: head + close, options: [.nodePreserveWhitespace, .nodeLoadExternalEntitiesNever])
        guard let worksheet = doc.rootElement(), worksheet.localName == "worksheet" else { throw SaveError("工作表视图无效") }
        let views = worksheet.child("sheetViews") ?? worksheet.newChild("sheetViews", before: ["sheetFormatPr", "cols"])
        let view = views.child("sheetView") ?? views.newChild("sheetView")
        if view.attr("workbookViewId") == nil { view.set("workbookViewId", "0") }
        updatePane(in: view, rows: rows)

        let rewritten = doc.xmlString(options: [.nodePreserveWhitespace, .nodeCompactEmptyElement])
        guard let end = rewritten.range(of: close, options: .backwards) else { throw SaveError("无法写入工作表视图") }
        return String(rewritten[..<end.lowerBound]) + xml[start.lowerBound...]
    }

    private static func updatePane(in view: XMLElement, rows: Int) {
        let oldPane = view.child("pane")
        let state = oldPane?.attr("state")
        let split = oldPane?.attr("xSplit").flatMap(Double.init) ?? 0
        let columns = (state == "frozen" || state == "frozenSplit") && (0...Double(FormulaRefs.maxCol)).contains(split) ? Int(split) : 0

        oldPane?.detach()
        // A selection's pane name describes the old split and may be invalid after this change.
        for selection in view.elements("selection") { selection.detach() }
        guard rows > 0 || columns > 0 else { return }

        let activePane = rows > 0 ? (columns > 0 ? "bottomRight" : "bottomLeft") : "topRight"
        let topLeft = XLSXPatcher.ref(rows, columns)
        let pane = view.newChild("pane", before: ["pivotSelection", "extLst"])
        if rows > 0 { pane.set("ySplit", String(rows)) }
        if columns > 0 { pane.set("xSplit", String(columns)) }
        pane.set("topLeftCell", topLeft)
        pane.set("activePane", activePane)
        pane.set("state", "frozen")

        let selection = view.newChild("selection", before: ["pivotSelection", "extLst"])
        selection.set("pane", activePane)
        selection.set("activeCell", topLeft)
        selection.set("sqref", topLeft)
    }
}
