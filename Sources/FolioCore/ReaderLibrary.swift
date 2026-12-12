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

public enum SharedConnection: Equatable {
    case connecting
    case connected
    case unavailable(String)
}

@MainActor
@Observable
public final class ReaderLibrary {
    public private(set) var snapshot: LibrarySnapshot
    public private(set) var isRefreshing = false
    public private(set) var persistenceError: String?
    public var errorMessage: String?
    public private(set) var sharedConnection: SharedConnection?
    public var canBrowse: Bool { sharedConnection == nil || sharedConnection == .connected }

    public var isAdding: Bool { !pendingURLs.isEmpty || isAddingToServer }

    public var categories: [String] {
        snapshot.folders.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private let fileURL: URL?
    private let client: any FeedLoading
    private let shared: (any SharedLibraryTransport)?
    public let articleSummaries: ArticleSummaryStore?
    private var canWrite = true
    private var pendingURLs: Set<URL> = []
    private var readSinceRefresh: Set<String> = []
    private var hiddenSavedIDs: Set<String> = []
    private var sharedRevision: Int?
    private var sharedEpoch = 0
    private var isAddingToServer = false

    public init(fileURL: URL? = nil, initial: LibrarySnapshot = .init(), client: any FeedLoading,
                articleSummaries: ArticleSummaryStore? = nil) {
        self.fileURL = fileURL
        self.client = client
        self.shared = nil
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

    public init(shared: any SharedLibraryTransport) {
        self.shared = shared
        self.fileURL = nil
        self.client = FeedClient()
        self.articleSummaries = nil
        self.snapshot = .init()
        self.sharedConnection = .connecting
    }

    public func syncSharedLibrary() async {
        guard let shared else { return }
        let epoch = sharedEpoch
        do {
            let response = try await shared.state(after: sharedRevision)
            guard !Task.isCancelled else { return }
            try applyShared(response, epoch: epoch)
        } catch {
            handleSharedFailure(error, epoch: epoch)
        }
    }

    private func applyShared(_ response: SharedLibraryResponse, epoch: Int) throws {
        guard epoch == sharedEpoch else { throw CancellationError() }
        guard sharedRevision.map({ response.revision >= $0 }) ?? true else { return }
        if let newSnapshot = response.snapshot {
            if newSnapshot.lastRefresh != snapshot.lastRefresh {
                readSinceRefresh.removeAll()
                hiddenSavedIDs.removeAll()
            }
            snapshot = newSnapshot
        }
        sharedRevision = response.revision
        sharedConnection = .connected
    }

    private func handleSharedFailure(_ error: any Error, epoch: Int) {
        guard epoch == sharedEpoch, !(error is CancellationError), !Task.isCancelled else { return }
        if case SharedLibraryError.rejected(let message) = error {
            errorMessage = message
            return
        }
        sharedEpoch += 1
        sharedRevision = nil
        snapshot = .init()
        readSinceRefresh.removeAll()
        hiddenSavedIDs.removeAll()
        let description = (error as? SharedLibraryError)?.errorDescription ?? SharedLibraryError.unavailable.errorDescription!
        sharedConnection = .unavailable(description)
    }

    @discardableResult
    private func sendShared(_ command: SharedLibraryCommand) async throws -> SharedLibraryResponse {
        guard let shared, canBrowse else { throw SharedLibraryError.unavailable }
        let epoch = sharedEpoch
        do {
            let response = try await shared.execute(command)
            try Task.checkCancellation()
            try applyShared(response, epoch: epoch)
            return response
        } catch {
            handleSharedFailure(error, epoch: epoch)
            throw error
        }
    }

    public func setSharedRead(_ articleID: String, read: Bool) async throws {
        try await sendShared(.init(operation: "read", articleID: articleID, value: read, key: UUID().uuidString))
        if read { readSinceRefresh.insert(articleID) }
        else { hiddenSavedIDs.remove(articleID) }
    }

    public func setIgnoreUpdatedArticles(_ value: Bool) async throws {
        if shared != nil {
            try await sendShared(.init(operation: "setIgnoreUpdatedArticles", value: value))
        } else if snapshot.ignoreUpdatedArticles != value {
            var updated = snapshot
            updated.ignoreUpdatedArticles = value
            try commit(updated)
        }
    }

    public func startArticleSummaries() {
        guard canWrite, let articleSummaries else { return }
        articleSummaries.schedule(snapshot.articles, subscriptions: Set(snapshot.subscriptions.map(\.id)))
    }

    @discardableResult
    public func add(_ input: String, category: String = "") async throws -> Subscription {
        if shared != nil {
            guard !isAddingToServer else { throw LibraryError.alreadySubscribed }
            isAddingToServer = true
            defer { isAddingToServer = false }
            let result = try await sendShared(.init(operation: "add", url: input, folder: category))
            guard let subscription = snapshot.subscriptions.first(where: { $0.id == result.subscriptionID }) else {
                throw SharedLibraryError.rejected("購読先を取得できませんでした。")
            }
            return subscription
        }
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
        if shared != nil {
            isRefreshing = true
            errorMessage = nil
            defer { isRefreshing = false }
            if let result = try? await sendShared(.init(operation: "refresh")) {
                readSinceRefresh.removeAll()
                hiddenSavedIDs.removeAll()
                errorMessage = result.warning
            }
            return
        }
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

    @discardableResult
    public func importOPMLIntoLibrary(_ data: Data) async throws -> (added: Int, skipped: Int) {
        guard shared != nil else { return try importOPML(data) }
        guard let xml = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw LibraryError.invalidOPML
        }
        let result = try await sendShared(.init(operation: "import", xml: xml))
        return (result.added ?? 0, result.skipped ?? 0)
    }

    public func articles(in scope: ReaderScope, search: String = "", order: ReaderArticleOrder = .newest) -> [Article] {
        let matchesScope = articleFilter(for: scope)
        let ignoringUpdates = snapshot.ignoreUpdatedArticles
        let terms = search.split(whereSeparator: \.isWhitespace)
        let titles = Dictionary(snapshot.subscriptions.map { ($0.id, $0.title) },
                                uniquingKeysWith: { first, _ in first })
        return snapshot.articles
            .filter { article in
                (scope == .saved ? !hiddenSavedIDs.contains(article.id) : !article.isRead || readSinceRefresh.contains(article.id))
                    && matchesScope(article)
                    && Self.matches(article, terms: terms, sourceTitle: titles[article.subscriptionID])
            }
            .sorted { Self.precedes($0, $1, in: order, ignoringUpdates: ignoringUpdates) }
    }

    public func adjacentArticle(_ direction: ReaderArticleDirection, from selected: Article?,
                                in scope: ReaderScope, search: String = "",
                                order: ReaderArticleOrder = .newest) -> Article? {
        let articles = articles(in: scope, search: search, order: order)
        let ignoringUpdates = snapshot.ignoreUpdatedArticles
        switch direction {
        case .next:
            guard let selected else { return articles.first }
            return articles.first { Self.precedes(selected, $0, in: order, ignoringUpdates: ignoringUpdates) }
        case .previous:
            guard let selected else { return articles.last }
            return articles.last { Self.precedes($0, selected, in: order, ignoringUpdates: ignoringUpdates) }
        }
    }

    public func unreadCount(in scope: ReaderScope) -> Int {
        let matchesScope = articleFilter(for: scope)
        return snapshot.articles.count { !$0.isRead && matchesScope($0) }
    }

    public func markRead(_ articleID: String, read: Bool = true) {
        if shared != nil {
            guard canBrowse else { return }
            Task { try? await setSharedRead(articleID, read: read) }
            return
        }
        guard updateArticle(articleID, change: { $0.isRead = read }) else { return }
        if read {
            readSinceRefresh.insert(articleID)
        } else {
            hiddenSavedIDs.remove(articleID)
        }
    }

    @discardableResult
    public func markReadAndHide(_ articleID: String, in scope: ReaderScope) -> Bool {
        if shared != nil {
            guard canBrowse, snapshot.articles.contains(where: { $0.id == articleID }) else { return false }
            Task {
                do {
                    try await setSharedRead(articleID, read: true)
                    readSinceRefresh.remove(articleID)
                    if scope == .saved { hiddenSavedIDs.insert(articleID) }
                } catch { }
            }
            return true
        }
        guard let article = snapshot.articles.first(where: { $0.id == articleID }),
              article.isRead || updateArticle(articleID, change: { $0.isRead = true }) else { return false }
        readSinceRefresh.remove(articleID)
        if scope == .saved { hiddenSavedIDs.insert(articleID) }
        return true
    }

    public func toggleSaved(_ articleID: String) {
        if shared != nil {
            guard canBrowse, let article = snapshot.articles.first(where: { $0.id == articleID }) else { return }
            Task {
                do {
                    try await sendShared(.init(operation: "save", articleID: articleID, value: !article.isSaved, key: UUID().uuidString))
                    hiddenSavedIDs.remove(articleID)
                } catch { }
            }
            return
        }
        if updateArticle(articleID, change: { $0.isSaved.toggle() }) {
            hiddenSavedIDs.remove(articleID)
        }
    }

    public func markAllRead(in scope: ReaderScope) {
        let matchesScope = articleFilter(for: scope)
        if shared != nil {
            guard canBrowse else { return }
            let ids = snapshot.articles.filter { !$0.isRead && matchesScope($0) }.map(\.id)
            guard !ids.isEmpty else { return }
            Task {
                do {
                    try await sendShared(.init(operation: "readMany", value: true, ids: ids, key: UUID().uuidString))
                    readSinceRefresh.formUnion(ids)
                } catch { }
            }
            return
        }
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

    public func unsubscribeFromLibrary(_ id: UUID) async throws {
        if shared != nil { try await sendShared(.init(operation: "deleteFeed", id: id)) }
        else { unsubscribe(id) }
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

    public func moveSubscription(_ id: UUID, to category: String) async throws {
        if shared != nil { try await sendShared(.init(operation: "moveFeed", id: id, folder: category)) }
        else { try setCategory(category, for: id) }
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

    public func createFolderOnLibrary(_ input: String) async throws {
        if shared != nil { try await sendShared(.init(operation: "createFolder", name: input)) }
        else { try createFolder(input) }
    }

    public func renameFolderOnLibrary(_ folder: String, to input: String) async throws -> String {
        guard shared != nil else { return try renameFolder(folder, to: input) }
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        try await sendShared(.init(operation: "renameFolder", folder: folder, name: name))
        return name
    }

    public func deleteFolderOnLibrary(_ folder: String) async throws {
        if shared != nil { try await sendShared(.init(operation: "deleteFolder", folder: folder)) }
        else { try deleteFolder(folder) }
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
            let ignoringUpdates = snapshot.ignoreUpdatedArticles
            return { article in
                let date = article.dateForList(ignoringUpdates: ignoringUpdates)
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
                if entry.content.isEmpty {
                    updated.content = previous.content
                    updated.contentBaseURL = previous.contentBaseURL
                }
                let receivedAt = articles[index].receivedAt
                let previousDate = previous.publishedAt ?? receivedAt
                if articles[index].originalListDate == nil, previousDate != (updated.publishedAt ?? receivedAt) {
                    articles[index].originalListDate = previousDate
                }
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

    private nonisolated static func precedes(_ lhs: Article, _ rhs: Article, in order: ReaderArticleOrder,
                                             ignoringUpdates: Bool) -> Bool {
        switch order {
        case .newest: newestFirst(lhs, rhs, ignoringUpdates: ignoringUpdates)
        case .oldest: newestFirst(rhs, lhs, ignoringUpdates: ignoringUpdates)
        }
    }

    nonisolated static func newestFirst(_ lhs: Article, _ rhs: Article, ignoringUpdates: Bool = false) -> Bool {
        let left = lhs.dateForList(ignoringUpdates: ignoringUpdates)
        let right = rhs.dateForList(ignoringUpdates: ignoringUpdates)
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
