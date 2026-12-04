import Foundation

extension SpreadsheetDocument {
    func validateWorksheetName(_ name: String, excluding index: Int? = nil) throws {
        guard !workbook.structureLocked else { throw SaveError("工作簿结构已受保护") }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf16.count <= 31,
            name.rangeOfCharacter(from: CharacterSet(charactersIn: "[]:*?/\\").union(.controlCharacters)) == nil,
            !name.hasPrefix("'"), !name.hasSuffix("'"), name.caseInsensitiveCompare("History") != .orderedSame
        else { throw SaveError("工作表名称无效，最多 31 个字符，不能含有 [ ] : * ? / \\") }
        if let existing = workbook.sheetIndex(named: name), existing != index { throw SaveError("工作表名称已存在") }
    }

    @discardableResult
    public mutating func renameWorksheet(at index: Int, to name: String) throws -> Bool {
        guard workbook.csv == nil, workbook.sheets.indices.contains(index) else { throw SaveError("找不到要重命名的工作表") }
        try validateWorksheetName(name, excluding: index)
        let oldName = workbook.sheets[index].name
        guard oldName != name else { return false }
        guard workbook.sheets.lazy.filter({ $0.name.caseInsensitiveCompare(oldName) == .orderedSame }).count == 1 else {
            throw SaveError("原工作簿中有同名工作表，无法确定公式引用")
        }
        let changes = WorksheetNameReferences(renamed: [oldName: name])
        workbook.sheets[index].name = name
        if !addedSheets.contains(index) {
            let diskName = renamedSheets[index] ?? oldName
            renamedSheets[index] = diskName == name ? nil : diskName
        }
        for si in workbook.sheets.indices {
            workbook.sheets[si].formulas = workbook.sheets[si].formulas.mapValues(changes.rewrite)
            for drawing in workbook.sheets[si].drawings.indices {
                for item in workbook.sheets[si].drawings[drawing].items.indices {
                    if case .chart(var chart) = workbook.sheets[si].drawings[drawing].items[item].content {
                        chart.renameWorksheetReferences(changes)
                        workbook.sheets[si].drawings[drawing].items[item].content = .chart(chart)
                    }
                }
            }
        }
        return true
    }
}

extension XLSXWorksheetWriter {
    static func rename(_ names: [String: String], in work: URL, parts: Dictionary<String, Data>.Keys) throws {
        guard !names.isEmpty else { return }
        let references = WorksheetNameReferences(renamed: names)
        let bookURL = work.appendingPathComponent("xl/workbook.xml")
        let book = try openXML(bookURL)
        guard let root = book.rootElement(), let sheets = root.child("sheets") else { throw SaveError("工作簿缺少工作表列表") }
        var matched = Set<String>()
        for sheet in sheets.elements("sheet") {
            guard let old = sheet.attr("name"), let new = names[old] else { continue }
            matched.insert(old)
            sheet.set("name", new)
        }
        guard matched.count == names.count else { throw SaveError("无法定位要重命名的工作表") }
        if let namesElement = root.child("definedNames") {
            _ = rewriteReferences(in: namesElement, references: references, tags: ["definedName"])
        }
        try saveXML(book, to: bookURL)

        for part in parts where part.hasSuffix(".xml") {
            guard let tags = formulaTags(in: part) else { continue }
            let url = work.appendingPathComponent(part)
            let document = try openXML(url)
            guard let root = document.rootElement() else { throw SaveError("无法读取 \(part)") }
            if rewriteReferences(in: root, references: references, tags: tags) {
                try saveXML(document, to: url)
            }
        }
    }

    private static func formulaTags(in part: String) -> Set<String>? {
        if part.hasPrefix("xl/worksheets/") { return ["f", "formula", "formula1", "formula2"] }
        if part.hasPrefix("xl/charts/") { return ["f", "formula"] }
        if part.hasPrefix("xl/tables/") { return ["calculatedColumnFormula", "totalsRowFormula"] }
        if part.hasPrefix("xl/pivotCache/pivotCacheDefinition") { return [] }
        return nil
    }

    private static func openXML(_ url: URL) throws -> XMLDocument {
        try XMLDocument(contentsOf: url, options: [.nodePreserveAll, .nodeLoadExternalEntitiesNever])
    }

    private static func saveXML(_ doc: XMLDocument, to url: URL) throws {
        try doc.xmlData(options: .nodeCompactEmptyElement).write(to: url, options: .atomic)
    }

    private static func rewriteReferences(in element: XMLElement, references: WorksheetNameReferences, tags: Set<String>) -> Bool {
        var changed = false
        let children = (element.children ?? []).compactMap { $0 as? XMLElement }
        let local = element.localName ?? ""
        if children.isEmpty, tags.contains(local), let old = element.stringValue {
            let new = references.rewrite(old)
            if new != old { element.stringValue = new; changed = true }
        }
        let linksToExternalFile = element.attributes?.contains { $0.localName == "id" && $0.prefix != nil } == true
        if local == "hyperlink", !linksToExternalFile, let old = element.attr("location") {
            let new = references.rewrite(old)
            if new != old { element.set("location", new); changed = true }
        } else if local == "worksheetSource", !linksToExternalFile, let old = element.attr("sheet"), let new = references.name(old) {
            element.set("sheet", new)
            changed = true
        } else if local == "cfvo", element.attr("type") == "formula", let old = element.attr("val") {
            let new = references.rewrite(old)
            if new != old { element.set("val", new); changed = true }
        }
        for child in children where rewriteReferences(in: child, references: references, tags: tags) { changed = true }
        return changed
    }
}
