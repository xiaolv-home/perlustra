import Foundation

/// Adds records to the source stylesheet without renumbering any Excel-owned records.
final class XLSXStyleWriter {
    private let root: XMLElement
    private let document: XMLDocument
    private var elementIDs: [String: [String: Int]] = [:]
    private static let order = ["numFmts", "fonts", "fills", "borders", "cellStyleXfs", "cellXfs", "cellStyles", "dxfs", "tableStyles", "colors", "extLst"]
    private static let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

    private init(_ data: Data) throws {
        document = try XMLDocument(data: data, options: [.nodePreserveAll, .nodeLoadExternalEntitiesNever])
        guard let sheet = document.rootElement(), sheet.localName == "styleSheet" else { throw SaveError("Excel 样式表无效") }
        root = sheet
    }

    static func write(_ formats: [DerivedCellFormat], originalCount: Int, in work: URL) throws {
        guard !formats.isEmpty else { return }
        let url = work.appendingPathComponent("xl/styles.xml")
        let data: Data
        if FileManager.default.fileExists(atPath: url.path) {
            data = try Data(contentsOf: url)
        } else {
            try registerStyles(in: work)
            let empty = """
                <styleSheet xmlns="\(mainNS)">
                  <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
                  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
                  <cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>
                  <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
                </styleSheet>
                """
            data = Data(empty.utf8)
        }
        let writer = try XLSXStyleWriter(data)
        try writer.append(formats, originalCount: originalCount)
        try writer.document.xmlData(options: .nodeCompactEmptyElement).write(to: url)
    }

    /// A valid minimal workbook can have no style part at all.
    private static func registerStyles(in work: URL) throws {
        let relURL = work.appendingPathComponent("xl/_rels/workbook.xml.rels")
        let relDoc = try XMLDocument(contentsOf: relURL, options: .nodeLoadExternalEntitiesNever)
        guard let rels = relDoc.rootElement() else { throw SaveError("缺少工作簿关系") }
        let existing = rels.elements(forLocalName: "Relationship", uri: rels.uri)
        guard !existing.contains(where: { $0.attr("Type")?.hasSuffix("/styles") == true }) else { throw SaveError("无法定位原工作簿的样式表") }
        let ids = Set(existing.compactMap { $0.attr("Id") })
        var n = 1
        while ids.contains("rId\(n)") { n += 1 }
        let typeBase = existing.compactMap { $0.attr("Type") }.first(where: { $0.hasSuffix("/worksheet") }).map { String($0.dropLast("worksheet".count)) }
        let rel = rels.newChild("Relationship")
        rel.set("Id", "rId\(n)"); rel.set("Type", (typeBase ?? "http://schemas.openxmlformats.org/officeDocument/2006/relationships/") + "styles")
        rel.set("Target", "styles.xml")
        try relDoc.xmlData.write(to: relURL)

        let ctURL = work.appendingPathComponent("[Content_Types].xml")
        let ctDoc = try XMLDocument(contentsOf: ctURL, options: .nodeLoadExternalEntitiesNever)
        guard let types = ctDoc.rootElement() else { throw SaveError("缺少 Excel 文件类型声明") }
        let override = types.newChild("Override")
        override.set("PartName", "/xl/styles.xml")
        override.set("ContentType", "application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml")
        try ctDoc.xmlData.write(to: ctURL)
    }

    private func table(_ name: String) -> XMLElement {
        if let found = root.child(name) { return found }
        let later = Self.order.drop { $0 != name }.dropFirst()
        return root.newChild(name, before: Array(later))
    }

    private func intern(_ record: XMLElement, in name: String) -> Int {
        let group = table(name)
        if elementIDs[name] == nil {
            var ids: [String: Int] = [:]
            for (i, old) in group.elements(record.localName!).enumerated() { ids[old.xmlString] = i }
            elementIDs[name] = ids
        }
        let key = record.xmlString
        if let i = elementIDs[name]?[key] { return i }
        let i = group.elements(record.localName!).count
        group.addChild(record)
        group.set("count", String(i + 1))
        elementIDs[name, default: [:]][key] = i
        return i
    }

    private func append(_ formats: [DerivedCellFormat], originalCount: Int) throws {
        // Supply the implicit defaults if the source omitted the corresponding collection.
        if table("fonts").child("font") == nil {
            _ = intern(root.element("font"), in: "fonts")
        }
        if table("fills").child("fill") == nil {
            for type in ["none", "gray125"] {
                let fill = root.element("fill"); fill.newChild("patternFill").set("patternType", type)
                _ = intern(fill, in: "fills")
            }
        }
        if table("borders").child("border") == nil { _ = intern(root.element("border"), in: "borders") }
        let group = table("cellXfs")
        var xfs = group.elements("xf")
        if xfs.isEmpty {
            let xf = group.newChild("xf")
            for key in ["fontId", "fillId", "borderId", "numFmtId"] { xf.set(key, "0") }
            xfs.append(xf)
        }
        guard xfs.count == originalCount else { throw SaveError("原文件的样式数量已变化，请重新打开工作簿") }
        guard xfs.count + formats.count <= 65_490 else { throw SaveError("工作簿已达到 Excel 的单元格格式数量上限") }
        for item in formats {
            guard xfs.indices.contains(item.base) else { throw SaveError("单元格引用了无效的样式") }
            let xf = xfs[item.base].copy() as! XMLElement
            try apply(item.change, to: xf)
            group.addChild(xf); xfs.append(xf)
        }
        group.set("count", String(xfs.count))
    }

    private func apply(_ change: CellFormatChange, to xf: XMLElement) throws {
        switch change {
        case .bold, .italic, .strike, .underline, .fontSize, .fontColor, .fontName:
            let fonts = table("fonts").elements("font")
            let id = Int(xf.attr("fontId") ?? "0") ?? -1
            guard fonts.indices.contains(id) else { throw SaveError("单元格字体索引无效") }
            let font = fonts[id].copy() as! XMLElement
            editFont(font, change)
            xf.set("fontId", String(intern(font, in: "fonts"))); xf.set("applyFont", "1")
        case .fill(let color):
            let fill = root.element("fill")
            let pattern = fill.newChild("patternFill")
            pattern.set("patternType", color == nil ? "none" : "solid")
            if let color { pattern.newChild("fgColor").set("rgb", color.hex) }
            xf.set("fillId", String(intern(fill, in: "fills"))); xf.set("applyFill", "1")
        case .borders(let sides):
            let border = root.element("border")
            for (bit, name) in [(BorderSides.left, "left"), (.right, "right"), (.top, "top"), (.bottom, "bottom")] {
                let side = border.newChild(name)
                if sides.contains(bit) { side.set("style", "thin"); side.newChild("color").set("auto", "1") }
            }
            xf.set("borderId", String(intern(border, in: "borders"))); xf.set("applyBorder", "1")
        case .numberFormat(let code):
            xf.set("numFmtId", String(numberID(code))); xf.set("applyNumberFormat", "1")
        case .horizontal, .vertical, .wrap:
            let alignment = xf.child("alignment") ?? xf.newChild("alignment", before: ["protection", "extLst"])
            switch change {
            case .horizontal(let value): alignment.set("horizontal", value.rawValue)
            case .vertical(let value): alignment.set("vertical", value.rawValue)
            case .wrap(let value): alignment.set("wrapText", value ? "1" : "0")
            default: break
            }
            xf.set("applyAlignment", "1")
        case .clear: break  // Clearing points the cell at XF 0.
        }
    }

    private func numberID(_ code: String) -> Int {
        if let builtin = NumberFormat.builtin.filter({ $0.value == code }).keys.min() { return builtin }
        let group = table("numFmts")
        let entries = group.elements("numFmt")
        if let found = entries.first(where: { $0.attr("formatCode") == code }), let id = found.attr("numFmtId").flatMap(Int.init) { return id }
        let occupied = Set(entries.compactMap { $0.attr("numFmtId").flatMap(Int.init) })
        var id = 164
        while occupied.contains(id) { id += 1 }
        let fmt = group.newChild("numFmt")
        fmt.set("numFmtId", String(id)); fmt.set("formatCode", code)
        group.set("count", String(entries.count + 1))
        return id
    }

    private func editFont(_ font: XMLElement, _ change: CellFormatChange) {
        func flag(_ name: String, _ enabled: Bool) {
            font.child(name)?.detach()
            if enabled { _ = font.newChild(name) }
        }
        func value(_ name: String, _ key: String, _ value: String?) {
            font.child(name)?.detach()
            if let value { font.newChild(name).set(key, value) }
        }
        switch change {
        case .bold(let on): flag("b", on)
        case .italic(let on): flag("i", on)
        case .strike(let on): flag("strike", on)
        case .underline(let on): flag("u", on)
        case .fontSize(let size): value("sz", "val", String(size))
        case .fontColor(let color): value("color", "rgb", color?.hex)
        case .fontName(let name): value("name", "val", name); font.child("scheme")?.detach()
        default: break
        }
    }
}
