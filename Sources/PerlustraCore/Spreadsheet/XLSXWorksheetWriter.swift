import Foundation

extension SpreadsheetDocument {
    @discardableResult
    public mutating func addWorksheet(named name: String) throws -> Int {
        try validateWorksheetName(name)
        var sheet = Sheet(name: name, rows: [])
        sheet.sourcePart = "xl/worksheets/sheet-\(UUID().uuidString).xml"
        let index = workbook.sheets.count
        workbook.sheets.append(sheet)
        addedSheets.append(index)
        return index
    }
}

enum XLSXWorksheetWriter {
    static func append(_ added: [Sheet], in work: URL) throws {
        guard !added.isEmpty else { return }
        func load(_ part: String) throws -> (URL, XMLDocument, XMLElement) {
            let url = work.appendingPathComponent(part)
            let doc = try XMLDocument(contentsOf: url, options: [.nodePreserveAll, .nodeLoadExternalEntitiesNever])
            guard let root = doc.rootElement() else { throw SaveError("无法读取 \(part)") }
            return (url, doc, root)
        }
        let (wbURL, wb, root) = try load("xl/workbook.xml")
        let (relURL, relDoc, rels) = try load("xl/_rels/workbook.xml.rels")
        let (ctURL, ctDoc, types) = try load("[Content_Types].xml")
        guard let sheets = root.child("sheets"), let ns = root.uri else { throw SaveError("工作簿缺少工作表列表") }
        let existing = rels.elements("Relationship")
        guard let type = existing.compactMap({ $0.attr("Type") }).first(where: { $0.hasSuffix("/worksheet") || $0.hasSuffix("/chartsheet") }) else {
            throw SaveError("工作簿缺少工作表关系")
        }
        let relNS = String(type.prefix(upTo: type.lastIndex(of: "/")!))
        var sheetID = sheets.elements("sheet").compactMap { $0.attr("sheetId").flatMap(UInt32.init) }.max() ?? 0
        var names = Set(sheets.elements("sheet").compactMap { $0.attr("name")?.lowercased() })
        var ids = Set(existing.compactMap { $0.attr("Id") }), n = 1
        for sheet in added {
            guard let part = sheet.sourcePart, !FileManager.default.fileExists(atPath: work.appendingPathComponent(part).path),
                names.insert(sheet.name.lowercased()).inserted, sheetID < UInt32.max
            else { throw SaveError("工作表名称或编号冲突") }
            sheetID += 1
            while ids.contains("rId\(n)") { n += 1 }
            let id = "rId\(n)"
            ids.insert(id)
            let entry = sheets.newChild("sheet")
            entry.set("name", sheet.name); entry.set("sheetId", String(sheetID))
            entry.addNamespace(XMLNode.namespace(withName: "r", stringValue: relNS) as! XMLNode)
            entry.set("r:id", id)
            let rel = rels.newChild("Relationship")
            rel.set("Id", id); rel.set("Type", relNS + "/worksheet"); rel.set("Target", String(part.dropFirst(3)))
            let override = types.newChild("Override")
            override.set("PartName", "/" + part); override.set("ContentType", "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml")
            try "<worksheet xmlns=\"\(XMLEscape.text(ns))\"><sheetData/></worksheet>".write(
                to: work.appendingPathComponent(part), atomically: true, encoding: .utf8)
        }
        for (doc, url) in [(wb, wbURL), (relDoc, relURL), (ctDoc, ctURL)] { try doc.xmlData(options: .nodeCompactEmptyElement).write(to: url) }
    }
}
