import Foundation

final class OPMLParser: NSObject, XMLParserDelegate {
    struct Feed {
        let address: String
        let title: String?
        let website: String?
        let category: String
    }

    private struct Outline {
        let category: String
        var emptyFolder: String?
    }

    private var elements: [String] = []
    private var outlines: [Outline] = []
    private var foundBody = false
    private var feeds: [Feed] = []
    private var emptyFolders: Set<String> = []

    static func parse(_ data: Data) throws -> (feeds: [Feed], emptyFolders: Set<String>) {
        let handler = OPMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), handler.foundBody else { throw LibraryError.invalidOPML }
        return (handler.feeds, handler.emptyFolders)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes attributeDict: [String: String]) {
        elements.append(elementName)
        if elements == ["opml", "body"] { foundBody = true }
        guard isOutline else { return }

        let attributes = Dictionary(attributeDict.map { ($0.key.lowercased(), $0.value) },
                                    uniquingKeysWith: { first, _ in first })
        let title = text(attributes["title"]) ?? text(attributes["text"])
        let parent = outlines.last?.category ?? ""
        if !outlines.isEmpty { outlines[outlines.count - 1].emptyFolder = nil }
        if let address = attributes["xmlurl"] {
            feeds.append(Feed(address: address, title: title, website: attributes["htmlurl"], category: parent))
            outlines.append(Outline(category: parent))
        } else {
            let type = attributes["type"]?.lowercased()
            let isFolder = attributes["url"] == nil && (type == nil || type == "folder")
            outlines.append(Outline(category: title ?? parent, emptyFolder: isFolder ? title : nil))
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if isOutline, let folder = outlines.removeLast().emptyFolder { emptyFolders.insert(folder) }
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
