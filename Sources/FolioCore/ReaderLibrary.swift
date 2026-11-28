import Foundation
import Observation

public enum LibraryError: LocalizedError, Equatable {
    case invalidURL
    case alreadySubscribed
    case invalidFolderName
    case folderAlreadyExists
    case folderNotFound
    case invalidOPML
    case persistenceUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidURL: "WebサイトまたはフィードのURLを入力してください。"
        case .alreadySubscribed: "このフィードはすでに購読しています。"
        case .invalidFolderName: "フォルダ名を入力してください。"
        case .folderAlreadyExists: "同じ名前のフォルダがすでにあります。"
        case .folderNotFound: "指定されたフォルダが見つかりません。"
        case .invalidOPML: "OPML ファイルを読み込めませんでした。"
        case .persistenceUnavailable: "ライブラリに変更を保存できませんでした。"
        }
    }
}

@MainActor
@Observable
public final class ReaderLibrary {
    public private(set) var snapshot: LibrarySnapshot
    public private(set) var isRefreshing = false
    public private(set) var persistenceError: String?
    public var errorMessage: String?

    public var isAdding: Bool { !pendingURLs.isEmpty }

    public var categories: [String] {
        snapshot.folders.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private let fileURL: URL?
    private let client: any FeedLoading
    public let articleSummaries: ArticleSummaryStore?
    private var canWrite = true
    private var pendingURLs: Set<URL> = []
    private var readSinceRefresh: Set<String> = []
    private var hiddenSavedIDs: Set<String> = []

    public init(fileURL: URL? = nil, initial: LibrarySnapshot = .init(), client: any FeedLoading,
                articleSummaries: ArticleSummaryStore? = nil) {
        self.fileURL = fileURL
        self.client = client
        self.articleSummaries = articleSummaries
        self.snapshot = initial

        guard let fileURL else { return }
        do {
            snapshot = try JSONDecoder().decode(LibrarySnapshot.self, from: Data(contentsOf: fileURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The first library change will create the file.
        } catch {
            snapshot = .init()
            canWrite = false
            persistenceError = "ライブラリを開けませんでした。\(error.localizedDescription)"
        }
    }

    public func startArticleSummaries() {
        guard canWrite, let articleSummaries else { return }
        articleSummaries.schedule(snapshot.articles, subscriptions: Set(snapshot.subscriptions.map(\.id)))
    }

    @discardableResult
    public func add(_ input: String, category: String = "") async throws -> Subscription {
        guard canWrite else { throw LibraryError.persistenceUnavailable }
        guard let url = Self.address(from: input) else { throw LibraryError.invalidURL }
        guard !isSubscribed(to: url), pendingURLs.insert(url).inserted else {
            throw LibraryError.alreadySubscribed
        }
        defer { pendingURLs.remove(url) }

        let name = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedExistingFolder = snapshot.folders.contains(name)
        let feed = try await client.fetch(url)
        try Task.checkCancellation()
        guard let canonicalURL = Self.normalized(feed.url) else { throw LibraryError.invalidURL }
        guard !isSubscribed(to: canonicalURL) else { throw LibraryError.alreadySubscribed }
        guard !selectedExistingFolder || snapshot.folders.contains(name) else { throw LibraryError.folderNotFound }

        let tints = FeedTint.allCases
        let subscription = Subscription(
            title: feed.document.title,
            url: canonicalURL,
            websiteURL: feed.document.websiteURL,
            category: name,
            tint: tints[snapshot.subscriptions.count % tints.count]
        )
        var updated = snapshot
        updated.subscriptions.append(subscription)
        if !name.isEmpty { updated.folders.insert(name) }
        var articleIndices = [String: Int]()
        Self.merge(feed.document.entries, into: &updated.articles, for: subscription.id,
                   indices: &articleIndices, receivedAt: Date())
        try commit(updated)
        startArticleSummaries()
        return subscription
    }

    public func refresh() async {
        guard !isRefreshing, canWrite else { return }
        defer {
            if !Task.isCancelled {
                readSinceRefresh.removeAll()
                hiddenSavedIDs.removeAll()
                startArticleSummaries()
            }
        }
        errorMessage = nil
        let requests = snapshot.subscriptions.compactMap { subscription in
            subscription.url.map { (id: subscription.id, url: $0) }
        }
        guard !requests.isEmpty else { return }

        isRefreshing = true
        defer { isRefreshing = false }
        let client = self.client
        let results = await withTaskGroup(of: RefreshResult.self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let feed = try await client.fetch(request.url)
                        return RefreshResult(id: request.id, result: .success(feed))
                    } catch {
                        return RefreshResult(id: request.id, result: .failure(error))
                    }
                }
            }
            var results = [UUID: Result<FetchedFeed, any Error>]()
            for await outcome in group { results[outcome.id] = outcome.result }
            return results
        }
        guard !Task.isCancelled else { return }

        var updated = snapshot
        var articleIndices = Dictionary(updated.articles.enumerated().map { ($0.element.id, $0.offset) },
                                        uniquingKeysWith: { first, _ in first })
        let now = Date()
        var failures: [String] = []
        var firstError: (any Error)?
        var didRefresh = false
        for index in updated.subscriptions.indices {
            let subscription = updated.subscriptions[index]
            switch results[subscription.id] {
            case .success(let feed):
                updated.subscriptions[index].title = feed.document.title
                if let websiteURL = feed.document.websiteURL {
                    updated.subscriptions[index].websiteURL = websiteURL
                }
                Self.merge(feed.document.entries, into: &updated.articles, for: subscription.id,
                           indices: &articleIndices, receivedAt: now)
                didRefresh = true
            case .failure(let error) where !(error is CancellationError):
                failures.append(subscription.title)
                if firstError == nil { firstError = error }
            default:
                break
            }
        }
        if let firstError {
            let names = failures.prefix(3).joined(separator: "、")
            errorMessage = "\(failures.count)件のフィードを更新できませんでした（\(names)）。\(firstError.localizedDescription)"
        }
        if didRefresh {
            updated.lastRefresh = now
            try? commit(updated)
        }
    }

    @discardableResult
    public func importOPML(_ data: Data) throws -> (added: Int, skipped: Int) {
        let outline = try OPMLParser.parse(data)
        var updated = snapshot
        updated.folders.formUnion(outline.emptyFolders)
        var urls = Set(updated.subscriptions.compactMap { $0.url.flatMap(Self.normalized) })
        let tints = FeedTint.allCases
        for feed in outline.feeds {
            let address = feed.address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: address).flatMap(Self.normalized), urls.insert(url).inserted else { continue }
            let website = feed.website.flatMap { URL(string: $0) }.flatMap(Self.normalized)
            let subscription = Subscription(
                title: feed.title ?? url.host() ?? url.absoluteString, url: url, websiteURL: website,
                category: feed.category, tint: tints[updated.subscriptions.count % tints.count]
            )
            updated.subscriptions.append(subscription)
            if !feed.category.isEmpty { updated.folders.insert(feed.category) }
        }
        let added = updated.subscriptions.count - snapshot.subscriptions.count
        if added > 0 || updated.folders != snapshot.folders { try commit(updated) }
        return (added, outline.feeds.count - added)
    }

    public func exportOPML() -> Data {
        OPMLWriter.encode(snapshot.subscriptions, folders: categories)
    }

    public func articles(in scope: ReaderScope, search: String = "", order: ReaderArticleOrder = .newest) -> [Article] {
        let matchesScope = articleFilter(for: scope)
        let terms = search.split(whereSeparator: \.isWhitespace)
        let titles = Dictionary(snapshot.subscriptions.map { ($0.id, $0.title) },
                                uniquingKeysWith: { first, _ in first })
        return snapshot.articles
            .filter { article in
                (scope == .saved ? !hiddenSavedIDs.contains(article.id) : !article.isRead || readSinceRefresh.contains(article.id))
                    && matchesScope(article)
                    && Self.matches(article, terms: terms, sourceTitle: titles[article.subscriptionID])
            }
            .sorted { Self.precedes($0, $1, in: order) }
    }

    public func adjacentArticle(_ direction: ReaderArticleDirection, from selected: Article?,
                                in scope: ReaderScope, search: String = "",
                                order: ReaderArticleOrder = .newest) -> Article? {
        let articles = articles(in: scope, search: search, order: order)
        switch direction {
        case .next:
            guard let selected else { return articles.first }
            return articles.first { Self.precedes(selected, $0, in: order) }
        case .previous:
            guard let selected else { return articles.last }
            return articles.last { Self.precedes($0, selected, in: order) }
        }
    }

    public func unreadCount(in scope: ReaderScope) -> Int {
        let matchesScope = articleFilter(for: scope)
        return snapshot.articles.count { !$0.isRead && matchesScope($0) }
    }

    public func markRead(_ articleID: String, read: Bool = true) {
        guard updateArticle(articleID, change: { $0.isRead = read }) else { return }
        if read {
            readSinceRefresh.insert(articleID)
        } else {
            hiddenSavedIDs.remove(articleID)
        }
    }

    @discardableResult
    public func markReadAndHide(_ articleID: String, in scope: ReaderScope) -> Bool {
        guard let article = snapshot.articles.first(where: { $0.id == articleID }),
              article.isRead || updateArticle(articleID, change: { $0.isRead = true }) else { return false }
        readSinceRefresh.remove(articleID)
        if scope == .saved { hiddenSavedIDs.insert(articleID) }
        return true
    }

    public func toggleSaved(_ articleID: String) {
        if updateArticle(articleID, change: { $0.isSaved.toggle() }) {
            hiddenSavedIDs.remove(articleID)
        }
    }

    public func markAllRead(in scope: ReaderScope) {
        let matchesScope = articleFilter(for: scope)
        var updated = snapshot
        var newlyRead: Set<String> = []
        for index in snapshot.articles.indices where !snapshot.articles[index].isRead {
            if matchesScope(snapshot.articles[index]) {
                updated.articles[index].isRead = true
                newlyRead.insert(snapshot.articles[index].id)
            }
        }
        guard !newlyRead.isEmpty, (try? commit(updated)) != nil else { return }
        readSinceRefresh.formUnion(newlyRead)
    }

    public func unsubscribe(_ id: UUID) {
        removeSubscriptions { $0.id == id }
    }

    public func removeSampleSubscriptions() {
        removeSubscriptions { $0.url == nil }
    }

    private func removeSubscriptions(where shouldRemove: (Subscription) -> Bool) {
        let ids = Set(snapshot.subscriptions.filter(shouldRemove).map(\.id))
        guard !ids.isEmpty else { return }
        var updated = snapshot
        updated.subscriptions.removeAll { ids.contains($0.id) }
        updated.articles.removeAll { ids.contains($0.subscriptionID) }
        if (try? commit(updated)) != nil { startArticleSummaries() }
    }

    public func setCategory(_ category: String, for id: UUID) throws {
        let name = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = snapshot.subscriptions.firstIndex(where: { $0.id == id }),
              snapshot.subscriptions[index].category != name else { return }
        var updated = snapshot
        updated.subscriptions[index].category = name
        if !name.isEmpty { updated.folders.insert(name) }
        try commit(updated)
    }

    public func createFolder(_ input: String) throws {
        let name = try validatedFolderName(input)
        var updated = snapshot
        updated.folders.insert(name)
        try commit(updated)
    }

    @discardableResult
    public func renameFolder(_ folder: String, to input: String) throws -> String {
        guard snapshot.folders.contains(folder) else { throw LibraryError.folderNotFound }
        let name = try validatedFolderName(input, replacing: folder)
        if name != folder { try changeFolder(folder, to: name) }
        return name
    }

    public func deleteFolder(_ folder: String) throws {
        guard snapshot.folders.contains(folder) else { return }
        try changeFolder(folder, to: "")
    }

    private func validatedFolderName(_ input: String, replacing folder: String? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryError.invalidFolderName }
        guard name == folder || !snapshot.folders.contains(name) else { throw LibraryError.folderAlreadyExists }
        return name
    }

    private func changeFolder(_ folder: String, to name: String) throws {
        var updated = snapshot
        updated.folders.remove(folder)
        if !name.isEmpty { updated.folders.insert(name) }
        for index in updated.subscriptions.indices where updated.subscriptions[index].category == folder {
            updated.subscriptions[index].category = name
        }
        try commit(updated)
    }

    @discardableResult
    private func updateArticle(_ id: String, change: (inout Article) -> Void) -> Bool {
        guard let index = snapshot.articles.firstIndex(where: { $0.id == id }) else { return false }
        var updated = snapshot
        change(&updated.articles[index])
        guard updated.articles[index] != snapshot.articles[index] else { return false }
        return (try? commit(updated)) != nil
    }

    private func isSubscribed(to url: URL) -> Bool {
        snapshot.subscriptions.contains { $0.url.flatMap(Self.normalized) == url }
    }

    private func articleFilter(for scope: ReaderScope) -> (Article) -> Bool {
        switch scope {
        case .all, .unread: return { _ in true }
        case .today:
            guard let today = Calendar.autoupdatingCurrent.dateInterval(of: .day, for: .now) else { return { _ in false } }
            return { article in
                let date = article.entry.publishedAt ?? article.receivedAt
                return today.start <= date && date < today.end
            }
        case .saved: return { $0.isSaved }
        case .subscription(let id): return { $0.subscriptionID == id }
        case .category(let category):
            let ids = Set(snapshot.subscriptions.lazy.filter { $0.category == category }.map(\.id))
            return { ids.contains($0.subscriptionID) }
        }
    }

    private func commit(_ updated: LibrarySnapshot) throws {
        guard canWrite else { throw LibraryError.persistenceUnavailable }
        if let fileURL {
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
            } catch {
                persistenceError = "ライブラリを保存できませんでした。\(error.localizedDescription)"
                throw LibraryError.persistenceUnavailable
            }
        }
        snapshot = updated
        persistenceError = nil
    }

    private struct RefreshResult: Sendable {
        let id: UUID
        let result: Result<FetchedFeed, any Error>
    }

    private static func merge(_ entries: [FeedEntry], into articles: inout [Article], for id: UUID,
                              indices: inout [String: Int], receivedAt: Date) {
        var seen: Set<String> = []
        for entry in entries where seen.insert(entry.id).inserted {
            let article = Article(subscriptionID: id, entry: entry, receivedAt: receivedAt)
            if let index = indices[article.id] {
                let previous = articles[index].entry
                var updated = entry
                updated.link = entry.link ?? previous.link
                updated.author = entry.author ?? previous.author
                updated.publishedAt = entry.publishedAt ?? previous.publishedAt
                updated.imageURL = entry.imageURL ?? previous.imageURL
                if entry.summary.isEmpty { updated.summary = previous.summary }
                if entry.content.isEmpty { updated.content = previous.content }
                articles[index].entry = updated
            } else {
                indices[article.id] = articles.count
                articles.append(article)
            }
        }
    }

    private static func matches(_ article: Article, terms: [Substring], sourceTitle: String?) -> Bool {
        guard !terms.isEmpty else { return true }
        let entry = article.entry
        let body = ArticleBodyText.plainText(from: entry.content)
        let contents = [entry.title, entry.summary, body, entry.author ?? "", sourceTitle ?? ""]
            .joined(separator: " ")
        return terms.allSatisfy { contents.range(of: $0, options: [
            .caseInsensitive, .diacriticInsensitive, .widthInsensitive,
        ]) != nil }
    }

    private nonisolated static func precedes(_ lhs: Article, _ rhs: Article, in order: ReaderArticleOrder) -> Bool {
        switch order {
        case .newest: newestFirst(lhs, rhs)
        case .oldest: newestFirst(rhs, lhs)
        }
    }

    nonisolated static func newestFirst(_ lhs: Article, _ rhs: Article) -> Bool {
        let left = lhs.entry.publishedAt ?? lhs.receivedAt
        let right = rhs.entry.publishedAt ?? rhs.receivedAt
        if left != right { return left > right }
        if lhs.receivedAt != rhs.receivedAt { return lhs.receivedAt > rhs.receivedAt }
        return lhs.id < rhs.id
    }

    private static func address(from input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("//") { return URL(string: "https:" + value).flatMap(normalized) }
        let address = value.contains("://") ? value : "https://" + value
        return URL(string: address).flatMap(normalized)
    }

    private static func normalized(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = components.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = components.host?.lowercased(), !host.isEmpty,
              !host.contains(where: \.isWhitespace),
              components.user == nil, components.password == nil else { return nil }
        components.scheme = scheme
        components.host = host
        components.fragment = nil
        if components.path.isEmpty { components.path = "/" }
        if (scheme == "https" && components.port == 443) || (scheme == "http" && components.port == 80) {
            components.port = nil
        }
        return components.url
    }
}
