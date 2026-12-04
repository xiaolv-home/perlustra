import Foundation

extension XMLElement {
    func attr(_ key: String) -> String? { attribute(forName: key)?.stringValue }
    func set(_ key: String, _ value: String) {
        if let attr = attribute(forName: key) {
            attr.stringValue = value
        } else {
            addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode)
        }
    }
    func elements(_ name: String) -> [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name } }
    func child(_ name: String) -> XMLElement? { elements(name).first }
    func element(_ tag: String) -> XMLElement {
        let prefix = self.name?.split(separator: ":").dropLast().first
        return XMLElement(name: prefix.map { "\($0):\(tag)" } ?? tag)
    }
    @discardableResult func newChild(_ tag: String, before later: [String] = []) -> XMLElement {
        let node = element(tag)
        if let next = children?.first(where: { later.contains($0.localName ?? "") }) { insertChild(node, at: next.index) } else { addChild(node) }
        return node
    }
}
