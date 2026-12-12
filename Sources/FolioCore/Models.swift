import Foundation

public struct FeedEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var link: URL?
    public var summary: String
    public var content: String
    public var author: String?
    public var publishedAt: Date?
    public var imageURL: URL?
    public var contentBaseURL: URL?

    public init(id: String, title: String, link: URL? = nil, summary: String = "", content: String = "",
                author: String? = nil, publishedAt: Date? = nil, imageURL: URL? = nil, contentBaseURL: URL? = nil) {
        self.id = id
        self.title = title
        self.link = link
        self.summary = summary
        self.content = content
        self.author = author
        self.publishedAt = publishedAt
        self.imageURL = imageURL
        self.contentBaseURL = contentBaseURL
    }
}

public struct FeedDocument: Equatable, Sendable {
    public let title: String
    public let websiteURL: URL?
    public let entries: [FeedEntry]

    public init(title: String, websiteURL: URL? = nil, entries: [FeedEntry]) {
        self.title = title
        self.websiteURL = websiteURL
        self.entries = entries
    }
}

public struct FetchedFeed: Equatable, Sendable {
    public let url: URL
    public let document: FeedDocument

    public init(url: URL, document: FeedDocument) {
        self.url = url
        self.document = document
    }
}

public protocol FeedLoading: Sendable {
    func fetch(_ url: URL) async throws -> FetchedFeed
}

public enum FeedTint: String, CaseIterable, Codable, Sendable {
    case green, blue, orange, purple, rose, gold
}

public struct Subscription: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var url: URL?
    public var websiteURL: URL?
    public var category: String
    public var symbol: String
    public var tint: FeedTint

    public init(id: UUID = UUID(), title: String, url: URL?, websiteURL: URL? = nil,
                category: String = "", symbol: String = "dot.radiowaves.up.forward", tint: FeedTint = .green) {
        self.id = id
        self.title = title
        self.url = url
        self.websiteURL = websiteURL
        self.category = category
        self.symbol = symbol
        self.tint = tint
    }
}

public struct Article: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(subscriptionID.uuidString)/\(entry.id)" }
    public let subscriptionID: UUID
    public var entry: FeedEntry
    public var receivedAt: Date
    public internal(set) var originalListDate: Date?
    public var isRead: Bool
    public var isSaved: Bool
    public var localImage: String?

    public init(subscriptionID: UUID, entry: FeedEntry, receivedAt: Date = Date(),
                isRead: Bool = false, isSaved: Bool = false, localImage: String? = nil) {
        self.subscriptionID = subscriptionID
        self.entry = entry
        self.receivedAt = receivedAt
        self.isRead = isRead
        self.isSaved = isSaved
        self.localImage = localImage
    }

    public func dateForList(ignoringUpdates: Bool) -> Date {
        (ignoringUpdates ? originalListDate : nil) ?? entry.publishedAt ?? receivedAt
    }
}

public struct LibrarySnapshot: Codable, Equatable, Sendable {
    public var subscriptions: [Subscription]
    public var articles: [Article]
    public var lastRefresh: Date?
    public internal(set) var folders: Set<String>
    public internal(set) var ignoreUpdatedArticles: Bool

    public init(subscriptions: [Subscription] = [], articles: [Article] = [], lastRefresh: Date? = nil,
                folders: Set<String> = [], ignoreUpdatedArticles: Bool = false) {
        self.subscriptions = subscriptions
        self.articles = articles
        self.lastRefresh = lastRefresh
        self.folders = folders.union(subscriptions.lazy.map(\.category)).subtracting([""])
        self.ignoreUpdatedArticles = ignoreUpdatedArticles
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(subscriptions: try values.decode([Subscription].self, forKey: .subscriptions),
                  articles: try values.decode([Article].self, forKey: .articles),
                  lastRefresh: try values.decodeIfPresent(Date.self, forKey: .lastRefresh),
                  folders: try values.decodeIfPresent(Set<String>.self, forKey: .folders) ?? [],
                  ignoreUpdatedArticles: try values.decodeIfPresent(Bool.self, forKey: .ignoreUpdatedArticles) ?? false)
    }
}

public enum ReaderScope: Hashable, Sendable {
    case all, today, unread, saved
    case subscription(UUID)
    case category(String)
}

public enum ReaderArticleOrder: CaseIterable, Sendable {
    case newest, oldest
}

public enum ReaderArticleDirection: Sendable {
    case next, previous
}
