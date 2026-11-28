import Foundation

enum OPMLWriter {
    static func encode(_ subscriptions: [Subscription]) -> Data {
        let root = XMLElement(name: "opml")
        root.setAttributesWith(["version": "2.0"])
        let head = XMLElement(name: "head")
        head.addChild(XMLElement(name: "title", stringValue: "Folio"))
        root.addChild(head)
        let body = XMLElement(name: "body")
        root.addChild(body)

        var folders: [String: XMLElement] = [:]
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
            } else if let folder = folders[subscription.category] {
                folder.addChild(outline)
            } else {
                let folder = XMLElement(name: "outline")
                folder.setAttributesWith(["text": subscription.category, "title": subscription.category])
                folder.addChild(outline)
                body.addChild(folder)
                folders[subscription.category] = folder
            }
        }

        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
    }
}
