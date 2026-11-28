import Foundation

final class OPMLParser: NSObject, XMLParserDelegate {
    struct Feed {
        let address: String
        let title: String?
        let website: String?
        let category: String
    }

    private var elements: [String] = []
    private var categories: [String] = []
    private var foundBody = false
    private var feeds: [Feed] = []

    static func parse(_ data: Data) throws -> [Feed] {
        let handler = OPMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), handler.foundBody else { throw LibraryError.invalidOPML }
        return handler.feeds
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes attributeDict: [String: String]) {
        elements.append(elementName)
        if elements == ["opml", "body"] { foundBody = true }
        guard isOutline else { return }

        let attributes = Dictionary(attributeDict.map { ($0.key.lowercased(), $0.value) },
                                    uniquingKeysWith: { first, _ in first })
        let title = text(attributes["title"]) ?? text(attributes["text"])
        let parent = categories.last ?? ""
        if let address = attributes["xmlurl"] {
            feeds.append(Feed(address: address, title: title, website: attributes["htmlurl"], category: parent))
            categories.append(parent)
        } else {
            categories.append(title ?? parent)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if isOutline { categories.removeLast() }
        elements.removeLast()
    }

    private var isOutline: Bool {
        elements.count >= 3 && elements.starts(with: ["opml", "body"])
            && elements.dropFirst(2).allSatisfy { $0 == "outline" }
    }

    private func text(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
