import Foundation

extension XLSXPatcher {
    /// Preserve shared/array formula attributes and extension nodes when only a cached result changed.
    static func updateFormulaCache(_ value: CellValue, prefix: String, attributes: inout String, body: inout String) {
        let type: String?, text: String
        switch value {
        case .number(let d), .date(let d): type = nil; text = String(d)
        case .bool(let b): type = "b"; text = b ? "1" : "0"
        case .error(let e): type = "e"; text = String(e.prefix { $0 != " " && $0 != "（" })
        case .text(let s): type = "str"; text = s
        case .empty: type = nil; text = ""
        }
        let p = NSRegularExpression.escapedPattern(for: prefix)
        attributes = attributes.replacingOccurrences(of: #"\st="[^"]*""#, with: "", options: .regularExpression)
        if let type { attributes += " t=\"\(type)\"" }
        let cache = "<\(prefix)v>\(XMLEscape.text(text))</\(prefix)v>"
        if let old = body.range(of: "<\(p)v\\b[^>]*?(?:/>|>[\\s\\S]*?</\(p)v>)", options: .regularExpression) {
            body.replaceSubrange(old, with: cache)
        } else if let formula = body.range(of: "<\(p)f\\b[^>]*?(?:/>|>[\\s\\S]*?</\(p)f>)", options: .regularExpression) {
            body.insert(contentsOf: cache, at: formula.upperBound)
        }
    }
}
