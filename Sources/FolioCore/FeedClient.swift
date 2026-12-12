import CryptoKit
import Foundation

public enum FeedError: LocalizedError, Equatable {
    case invalidURL
    case invalidFeed
    case feedNotFound
    case invalidResponse
    case httpStatus(Int)
    case timedOut
    case connection(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: "有効な Web サイトまたはフィードの URL を入力してください。"
        case .invalidFeed: "RSS または Atom フィードを読み取れませんでした。"
        case .feedNotFound: "このページで RSS または Atom フィードを見つけられませんでした。"
        case .invalidResponse: "サーバーから有効な応答がありませんでした。"
        case let .httpStatus(status): "サーバーが HTTP \(status) を返しました。"
        case .timedOut: "サーバーからの応答がタイムアウトしました。"
        case let .connection(message): "フィードに接続できませんでした。\(message)"
        }
    }
}

public struct FeedClient: FeedLoading {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let transport: Transport

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        self.init(transport: { try await session.data(for: $0) })
    }

    public init(transport: @escaping Transport) {
        self.transport = transport
    }

    public func fetch(_ url: URL) async throws -> FetchedFeed {
        guard WebMarkup.isWebURL(url) else { throw FeedError.invalidURL }
        let (data, response) = try await request(url)
        let redirectedURL = response.url ?? url
        if let document = try? FeedParser.parse(data, baseURL: redirectedURL) {
            return FetchedFeed(url: redirectedURL, document: document)
        }

        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let candidates = WebMarkup.feedLinks(in: html, baseURL: redirectedURL)
        var candidateError: (any Error)?
        for candidate in candidates where candidate != redirectedURL && candidate != url {
            do {
                let (feedData, feedResponse) = try await request(candidate)
                let feedURL = feedResponse.url ?? candidate
                let document = try FeedParser.parse(feedData, baseURL: feedURL)
                return FetchedFeed(url: feedURL, document: document)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if candidateError == nil { candidateError = error }
            }
        }
        if let candidateError { throw candidateError }
        if response.mimeType?.lowercased() == "text/html" || WebMarkup.looksLikePage(html) {
            throw FeedError.feedNotFound
        }
        throw FeedError.invalidFeed
    }

    private func request(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/rss+xml, application/atom+xml, application/rdf+xml, text/xml, text/html;q=0.9, */*;q=0.5", forHTTPHeaderField: "Accept")
        let result: (Data, URLResponse)
        do {
            result = try await transport(request)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw CancellationError() }
            if let urlError = error as? URLError {
                if urlError.code == .cancelled { throw CancellationError() }
                if urlError.code == .timedOut { throw FeedError.timedOut }
            }
            throw FeedError.connection(error.localizedDescription)
        }
        try Task.checkCancellation()
        guard let response = result.1 as? HTTPURLResponse,
              response.url.map(WebMarkup.isWebURL) != false else { throw FeedError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw FeedError.httpStatus(response.statusCode) }
        return (result.0, response)
    }
}

public enum FeedParser {
    public static func parse(_ data: Data, baseURL: URL) throws -> FeedDocument {
        let tree = XMLTree(baseURL: baseURL)
        let parser = XMLParser(data: data)
        parser.delegate = tree
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), tree.stack.isEmpty, let root = tree.root else { throw FeedError.invalidFeed }
        return try FeedProjection(root: root).document()
    }
}

private struct FeedProjection {
    fileprivate static let atomNamespace = "http://www.w3.org/2005/Atom"
    private static let mediaNamespace = "http://search.yahoo.com/mrss/"
    private static let contentNamespace = "http://purl.org/rss/1.0/modules/content/"
    private static let dublinCoreNamespace = "http://purl.org/dc/elements/1.1/"
    private static let rssNamespace = "http://purl.org/rss/1.0/"
    private static let rdfNamespace = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"

    let root: XMLTree.Node
    private let dates = FeedDates()

    func document() throws -> FeedDocument {
        let channel: XMLTree.Node
        let nodes: [XMLTree.Node]
        let isAtom = root.name == "feed" && (root.namespace == Self.atomNamespace || root.namespace.isEmpty)
        if isAtom {
            channel = root
            nodes = root.children("entry")
        } else if root.name == "rss", let rssChannel = root.child("channel") {
            channel = rssChannel
            nodes = channel.children("item")
        } else if root.name == "rdf", root.namespace == Self.rdfNamespace,
                  let rssChannel = root.child("channel", namespace: Self.rssNamespace) {
            channel = rssChannel
            nodes = root.children("item", namespace: Self.rssNamespace)
        } else {
            throw FeedError.invalidFeed
        }

        let websiteURL = isAtom ? atomLink(channel) : channel.child("link")?.resolvedTextURL
        let title = channel.child("title")?.plainText ?? root.baseURL.host ?? "RSS"
        let author = isAtom ? atomAuthor(channel) : nil
        var entryIDs = Set<String>()
        let entries = nodes.map { entry($0, isAtom: isAtom, feedAuthor: author) }
            .filter { entryIDs.insert($0.id).inserted }
        return FeedDocument(title: title, websiteURL: websiteURL, entries: entries)
    }

    private func entry(_ node: XMLTree.Node, isAtom: Bool, feedAuthor: String?) -> FeedEntry {
        let preferredContent = isAtom ? node.child("content") : node.child("encoded", namespace: Self.contentNamespace)
        let introduction = node.child(isAtom ? "summary" : "description")
        let contentNode = preferredContent?.markup.isEmpty == false ? preferredContent : introduction
        let content = contentNode?.markup ?? ""
        let summary = introduction?.plainText ?? contentNode?.plainText ?? ""
        let title = node.child("title")?.plainText ?? "無題の記事"
        let guid = node.child(isAtom ? "id" : "guid")
        let permalink = guid?.attributes["ispermalink"]?.lowercased() == "false" ? nil : guid?.absoluteTextURL
        let link = isAtom ? atomLink(node) : node.child("link")?.resolvedTextURL ?? permalink
        let dateText = isAtom
            ? node.child("published")?.text ?? node.child("updated")?.text
            : node.child("pubdate")?.text ?? node.child("date", namespace: Self.dublinCoreNamespace)?.text
        let id = guid?.text ?? node.attributes["rdf:about"] ?? link?.absoluteString
            ?? SHA256.hash(data: Data([title, dateText ?? "", summary, content].joined(separator: "\u{1f}").utf8)).description
        let author = isAtom
            ? atomAuthor(node) ?? feedAuthor
            : node.child("creator", namespace: Self.dublinCoreNamespace)?.plainText ?? node.child("author")?.plainText
        let contentBaseURL = contentNode?.baseURL ?? node.baseURL
        let imageURL = mediaImage(node) ?? enclosureImage(node, isAtom: isAtom)
            ?? WebMarkup.image(in: content, baseURL: contentBaseURL)
            ?? introduction.flatMap { WebMarkup.image(in: $0.markup, baseURL: $0.baseURL) }
        return FeedEntry(id: id, title: title, link: link, summary: summary, content: content,
                         author: author, publishedAt: dateText.flatMap(dates.parse), imageURL: imageURL,
                         contentBaseURL: content.isEmpty ? nil : contentBaseURL)
    }

    private func atomLink(_ node: XMLTree.Node) -> URL? {
        let links = node.children("link").filter { ($0.attributes["rel"] ?? "alternate").lowercased() == "alternate" }
        return links.sorted { atomLinkRank($0) < atomLinkRank($1) }.lazy.compactMap { $0.resolvedAttribute("href") }.first
    }

    private func atomLinkRank(_ link: XMLTree.Node) -> Int {
        let type = link.attributes["type"]?.lowercased()
        if type == "text/html" || type == "application/xhtml+xml" { return 0 }
        return type == nil ? 1 : 2
    }

    private func atomAuthor(_ node: XMLTree.Node) -> String? {
        node.child("author")?.child("name")?.plainText
    }

    private func mediaImage(_ node: XMLTree.Node) -> URL? {
        let elements = [node] + node.children("group", namespace: Self.mediaNamespace)
        for element in elements {
            if let image = element.children("thumbnail", namespace: Self.mediaNamespace).lazy.compactMap({ $0.resolvedAttribute("url") }).first {
                return image
            }
            for content in element.children("content", namespace: Self.mediaNamespace) {
                if let image = content.resolvedAttribute("url"),
                   content.attributes["medium"]?.lowercased() == "image" || isImage(image, type: content.attributes["type"]) {
                    return image
                }
            }
        }
        return nil
    }

    private func enclosureImage(_ node: XMLTree.Node, isAtom: Bool) -> URL? {
        let enclosures = isAtom
            ? node.children("link").filter { $0.attributes["rel"]?.lowercased() == "enclosure" }
            : node.children("enclosure")
        return enclosures.lazy.compactMap { enclosure in
            guard let url = enclosure.resolvedAttribute(isAtom ? "href" : "url"),
                  isImage(url, type: enclosure.attributes["type"]) else { return nil }
            return url
        }.first
    }

    private func isImage(_ url: URL, type: String?) -> Bool {
        if let type { return type.lowercased().hasPrefix("image/") }
        return ["avif", "gif", "heic", "jpeg", "jpg", "png", "svg", "webp"].contains(url.pathExtension.lowercased())
    }
}

private final class FeedDates {
    private let fractional = ISO8601DateFormatter()
    private let iso = ISO8601DateFormatter()
    private lazy var mailDates: [DateFormatter] = [
        "EEE, d MMM yy HH:mm:ss Z", "EEE, d MMM yy HH:mm Z", "d MMM yy HH:mm:ss Z", "d MMM yy HH:mm Z",
        "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd"
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        // The mail-date formats accept four-digit years and map two-digit years to 1950–2049.
        formatter.twoDigitStartDate = Date(timeIntervalSince1970: -631_152_000)
        formatter.dateFormat = format
        return formatter
    }

    init() {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func parse(_ text: String) -> Date? {
        if let value = fractional.date(from: text) ?? iso.date(from: text) { return value }
        return mailDates.lazy.compactMap { $0.date(from: text) }.first
    }
}

private final class XMLTree: NSObject, XMLParserDelegate {
    final class Node {
        let name: String
        let qualifiedName: String
        let namespace: String
        let originalAttributes: [String: String]
        let attributes: [String: String]
        let baseURL: URL
        var parts: [Part] = []

        init(name: String, qualifiedName: String, namespace: String, attributes: [String: String], baseURL: URL) {
            self.name = name.lowercased()
            self.qualifiedName = qualifiedName
            self.namespace = namespace
            self.originalAttributes = attributes
            self.attributes = Dictionary(attributes.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
            self.baseURL = WebMarkup.resolve(self.attributes["xml:base"], relativeTo: baseURL) ?? baseURL
        }

        func children(_ name: String, namespace: String? = nil) -> [Node] {
            parts.compactMap { part in
                guard case let .element(element) = part, element.name == name,
                      element.namespace == (namespace ?? self.namespace) else { return nil }
                return element
            }
        }

        func child(_ name: String, namespace: String? = nil) -> Node? {
            children(name, namespace: namespace).first
        }

        func resolvedAttribute(_ name: String) -> URL? {
            WebMarkup.resolve(attributes[name], relativeTo: baseURL)
        }

        var resolvedTextURL: URL? { WebMarkup.resolve(text, relativeTo: baseURL) }
        var absoluteTextURL: URL? { WebMarkup.resolve(text, relativeTo: nil) }

        var text: String? {
            let raw = parts.map { part in
                switch part {
                case let .text(text): text
                case let .element(element): element.text ?? ""
                }
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? nil : raw
        }

        var plainText: String? {
            let value = WebMarkup.plainText(markup)
            return value.isEmpty ? nil : value
        }

        var markup: String {
            let isAtomPlainText = namespace == FeedProjection.atomNamespace && (attributes["type"] ?? "text") == "text"
            return innerMarkup(escapeText: isAtomPlainText).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private func innerMarkup(escapeText: Bool) -> String {
            parts.map { part in
                switch part {
                case let .text(text): escapeText ? Self.escape(text) : text
                case let .element(element): element.serialized
                }
            }.joined()
        }

        private var serialized: String {
            let attributes = originalAttributes.sorted { $0.key < $1.key }.map { name, value in
                " \(name)=\"\(Self.escape(value))\""
            }.joined()
            if parts.isEmpty { return "<\(qualifiedName)\(attributes)/>" }
            return "<\(qualifiedName)\(attributes)>\(innerMarkup(escapeText: true))</\(qualifiedName)>"
        }

        private static func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
    }

    enum Part {
        case text(String)
        case element(Node)
    }

    let baseURL: URL
    var stack: [Node] = []
    var root: Node?

    init(baseURL: URL) {
        self.baseURL = baseURL
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes attributeDict: [String: String]) {
        guard stack.count < 128 else { parser.abortParsing(); return }
        let node = Node(name: elementName, qualifiedName: qualifiedName ?? elementName, namespace: namespaceURI ?? "",
                        attributes: attributeDict, baseURL: stack.last?.baseURL ?? baseURL)
        if let parent = stack.last { parent.parts.append(.element(node)) } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.parts.append(.text(string))
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            stack.last?.parts.append(.text(text))
        }
    }
}

enum WebMarkup {
    private static let feedTypes: Set<String> = ["application/rss+xml", "application/atom+xml", "application/rdf+xml"]

    static func isWebURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
    }

    static func resolve(_ value: String?, relativeTo baseURL: URL?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              let url = URL(string: value, relativeTo: baseURL)?.absoluteURL, isWebURL(url) else { return nil }
        return url
    }

    static func looksLikePage(_ html: String) -> Bool {
        html.contains(/(?i)<!doctype\s+html\b|<html\b|<head\b/)
    }

    static func feedLinks(in html: String, baseURL: URL) -> [URL] {
        var seen = Set<URL>()
        return headLinks(in: html, baseURL: baseURL).compactMap { link in
            let mediaType = link.type?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces)
            guard link.relations.contains("alternate"), let mediaType, feedTypes.contains(mediaType),
                  seen.insert(link.url).inserted else { return nil }
            return link.url
        }
    }

    static func iconLinks(in html: String, baseURL: URL) -> [URL] {
        let links = headLinks(in: html, baseURL: baseURL)
        let icons = links.filter { $0.relations.contains("icon") }
        let touchIcons = links.filter {
            $0.relations.contains("apple-touch-icon") || $0.relations.contains("apple-touch-icon-precomposed")
        }
        return (icons + touchIcons).map(\.url)
    }

    private static func headLinks(in html: String, baseURL: URL)
        -> [(url: URL, relations: [Substring], type: String?)] {
        let tags = headMarkup(html).matches(of: /(?i)<(?:base|link)\b(?:[^'"<>]|"[^"]*"|'[^']*')*>/).map(\.output)
        let override = tags.filter { $0.lowercased().hasPrefix("<base") }
            .lazy.compactMap { resolve(tagAttributes($0)["href"], relativeTo: baseURL) }.first
        return tags.compactMap { tag in
            guard tag.lowercased().hasPrefix("<link") else { return nil }
            let attributes = tagAttributes(tag)
            guard let url = resolve(attributes["href"], relativeTo: override ?? baseURL) else { return nil }
            let relations = attributes["rel"]?.lowercased().split(whereSeparator: \.isWhitespace) ?? []
            return (url, relations, attributes["type"])
        }
    }

    private static func headMarkup(_ html: String) -> Substring {
        let html = html.replacing(/(?is)<!--.*?-->|<(script|style|template)\b[^>]*>.*?<\/\1\s*>/, with: "")
        let end = html.firstMatch(of: /(?i)<\/head\s*>|<body\b/)?.range.lowerBound ?? html.endIndex
        return html[..<end]
    }

    static func articleImage(in html: String, baseURL: URL) -> URL? {
        let metadata = headMarkup(html).matches(of: /(?i)<meta\b(?:[^'"<>]|"[^"]*"|'[^']*')*>/)
            .map { tagAttributes($0.output) }
        let names = ["og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src"]
        for name in names {
            for attributes in metadata {
                let key = attributes["property"] ?? attributes["name"]
                guard key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name,
                      let url = resolve(attributes["content"], relativeTo: baseURL),
                      url.user == nil, url.password == nil else { continue }
                return url
            }
        }
        return nil
    }

    static func image(in html: String, baseURL: URL) -> URL? {
        let visible = html.replacing(/(?is)<!--.*?-->|<(script|style|template|iframe|svg)\b[^>]*>.*?<\/\1\s*>/, with: "")
        return visible.matches(of: /(?i)<img\b(?:[^'"<>]|"[^"]*"|'[^']*')*>/)
            .lazy.compactMap { imageSource(tagAttributes($0.output), baseURL: baseURL) }.first
    }

    static func imageSource(_ attributes: [String: String], baseURL: URL?) -> URL? {
        if attributes["width"] == "1" && attributes["height"] == "1" { return nil }
        return ["data-src", "data-lazy-src", "src"].lazy
            .compactMap { resolve(attributes[$0], relativeTo: baseURL) }.first
    }

    static func plainText(_ html: String) -> String {
        ArticleBodyText.plainText(from: html).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func tagAttributes(_ tag: Substring) -> [String: String] {
        let attributes = /([^\s=<>`"']+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'`=<>]+))/
        let pairs = tag.matches(of: attributes).compactMap { match -> (String, String)? in
            let (_, key, doubleQuoted, singleQuoted, unquoted) = match.output
            return (doubleQuoted ?? singleQuoted ?? unquoted).map { (key.lowercased(), ArticleBodyText.decodeEntities(in: String($0))) }
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }
}
