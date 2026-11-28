import Foundation

enum OPMLWriter {
    static func encode(_ subscriptions: [Subscription], folders: [String]) -> Data {
        let root = XMLElement(name: "opml")
        root.setAttributesWith(["version": "2.0"])
        let head = XMLElement(name: "head")
        head.addChild(XMLElement(name: "title", stringValue: "Folio"))
        root.addChild(head)
        let body = XMLElement(name: "body")
        root.addChild(body)

        var nodes: [String: XMLElement] = [:]
        func folder(named name: String) -> XMLElement {
            if let node = nodes[name] { return node }
            let node = XMLElement(name: "outline")
            node.setAttributesWith(["text": name, "title": name])
            body.addChild(node)
            nodes[name] = node
            return node
        }

        for subscription in subscriptions {
            guard let url = subscription.url else { continue }
            let outline = XMLElement(name: "outline")
            var attributes = [
                "text": subscription.title,
                "title": subscription.title,
                "type": "rss",
                "xmlUrl": url.absoluteString,
            ]
            if let website = subscription.websiteURL { attributes["htmlUrl"] = website.absoluteString }
            outline.setAttributesWith(attributes)

            if subscription.category.isEmpty {
                body.addChild(outline)
            } else {
                folder(named: subscription.category).addChild(outline)
            }
        }
        for name in folders { _ = folder(named: name) }

        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
    }
}
