import Foundation
import Testing
@testable import FolioCore

@MainActor
struct ReaderLibraryTests {
    @Test func addsFeedOnceEvenWhenAnotherAddressFindsTheSameFeed() async throws {
        let original = try #require(URL(string: "https://example.org/"))
        let canonical = try #require(URL(string: "https://example.org/feed.xml"))
        let feed = FetchedFeed(
            url: canonical,
            document: FeedDocument(title: "Example", websiteURL: original, entries: [
                FeedEntry(id: "1", title: "First"),
                FeedEntry(id: "1", title: "Duplicate"),
            ])
        )
        let client = ScriptedLoader(responses: [original: [.success(feed), .success(feed)]])
        let library = ReaderLibrary(client: client)

        let subscription = try await library.add("  EXAMPLE.org#section  ", category: "  読書 ")

        #expect(subscription.url == canonical)
        #expect(subscription.category == "読書")
        #expect(library.categories == ["読書"])
        #expect(library.snapshot.articles.map(\.entry.title) == ["First"])
        await #expect(throws: LibraryError.alreadySubscribed) { try await library.add(canonical.absoluteString) }
        await #expect(throws: LibraryError.alreadySubscribed) { try await library.add(original.absoluteString) }
        #expect(library.snapshot.subscriptions == [subscription])
        #expect(await client.requests == [original, original])
    }

    @Test func rejectsInvalidAddressesBeforeLoading() async {
        let client = ScriptedLoader(responses: [:])
        let library = ReaderLibrary(client: client)

        for input in [" ", "https://", "ftp://example.org/feed", "https://me:secret@example.org/feed"] {
            await #expect(throws: LibraryError.invalidURL) { try await library.add(input) }
        }
        #expect(await client.requests.isEmpty)
        #expect(library.snapshot.subscriptions.isEmpty)
    }

    @Test func refreshUpdatesEntriesKeepsHistoryAndReportsPartialFailure() async throws {
        let firstURL = try #require(URL(string: "https://first.example/feed"))
        let secondURL = try #require(URL(string: "https://second.example/feed"))
        let first = Subscription(title: "First", url: firstURL)
        let second = Subscription(title: "Second", url: secondURL)
        let original = Article(subscriptionID: first.id, entry: FeedEntry(
            id: "1", title: "Original", content: "<p>Full article</p>",
            publishedAt: Date(timeIntervalSince1970: 1_000)
        ))
        let old = Article(subscriptionID: first.id, entry: FeedEntry(id: "2", title: "Archived"))
        let other = Article(subscriptionID: second.id, entry: FeedEntry(id: "1", title: "Offline"))
        let refreshed = FetchedFeed(url: firstURL, document: FeedDocument(title: "First revised", entries: [
            FeedEntry(id: "1", title: "Revised article"),
            FeedEntry(id: "3", title: "New article"),
        ]))
        let client = ScriptedLoader(responses: [firstURL: [.success(refreshed)], secondURL: [.failure(.offline)]])
        let library = ReaderLibrary(
            initial: LibrarySnapshot(subscriptions: [first, second], articles: [original, old, other]),
            client: client
        )
        library.markRead(original.id)
        library.toggleSaved(original.id)

        await library.refresh()

        let articles = library.articles(in: .subscription(first.id))
        #expect(Set(articles.map(\.entry.title)) == ["Archived", "New article"])
        let revised = try #require(library.articles(in: .saved).first { $0.id == original.id })
        #expect(revised.isRead && revised.isSaved)
        #expect(revised.receivedAt == original.receivedAt)
        #expect(revised.entry.content == original.entry.content)
        #expect(revised.entry.publishedAt == original.entry.publishedAt)
        #expect(library.articles(in: .subscription(second.id)) == [other])
        #expect(library.snapshot.subscriptions.first?.title == "First revised")
        #expect(library.snapshot.lastRefresh != nil)
        #expect(library.errorMessage?.contains("Second") == true)
        #expect(!library.isRefreshing)
    }

    @Test func updatedEntriesCanKeepTheirOriginalPlaceWithoutLosingContentOrReadState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let url = try #require(URL(string: "https://example.org/feed"))
        let source = Subscription(title: "Example", url: url)
        let today = Calendar.current.startOfDay(for: .now)
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: today))
        let original = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "a", title: "Original"
        ), receivedAt: yesterday)
        let read = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "b", title: "Read", publishedAt: yesterday
        ), receivedAt: yesterday, isRead: true, isSaved: true)
        let middle = FeedEntry(id: "c", title: "Middle", publishedAt: yesterday.addingTimeInterval(60))
        let newest = FeedEntry(id: "d", title: "New", publishedAt: today.addingTimeInterval(60))
        let refreshed = FetchedFeed(url: url, document: FeedDocument(title: source.title, entries: [
            FeedEntry(id: "a", title: "Revised", content: "<p>Latest</p>", publishedAt: today),
            FeedEntry(id: "b", title: "Read revised", publishedAt: today),
            middle, newest
        ]))
        let client = ScriptedLoader(responses: [url: [.success(refreshed), .success(refreshed)]])
        let library = ReaderLibrary(fileURL: file,
            initial: LibrarySnapshot(subscriptions: [source], articles: [original, read]), client: client)

        #expect(!library.snapshot.ignoreUpdatedArticles)
        await library.refresh()
        #expect(library.articles(in: .all).map(\.entry.id) == ["d", "a", "c"])
        #expect(library.articles(in: .today).map(\.entry.id) == ["d", "a"])

        try await library.setIgnoreUpdatedArticles(true)
        await library.refresh()
        #expect(library.articles(in: .all).map(\.entry.id) == ["d", "c", "a"])
        #expect(library.articles(in: .all, order: .oldest).map(\.entry.id) == ["a", "c", "d"])
        #expect(library.articles(in: .today).map(\.entry.id) == ["d"])
        #expect(library.unreadCount(in: .today) == 1)
        let revised = try #require(library.snapshot.articles.first { $0.id == original.id })
        #expect(revised.entry.title == "Revised")
        #expect(revised.entry.content == "<p>Latest</p>")
        #expect(revised.entry.publishedAt == today)
        #expect(library.adjacentArticle(.previous, from: revised, in: .all)?.entry.id == "c")
        let saved = try #require(library.articles(in: .saved).first)
        #expect(saved.id == read.id)
        #expect(saved.isRead)
        #expect(saved.entry.title == "Read revised")

        let reloaded = ReaderLibrary(fileURL: file, client: client)
        #expect(reloaded.snapshot.ignoreUpdatedArticles)
        #expect(reloaded.articles(in: .today).map(\.entry.id) == ["d"])
        try await reloaded.setIgnoreUpdatedArticles(false)
        #expect(reloaded.articles(in: .today).map(\.entry.id) == ["d", "a"])
    }

    @Test func keepsRecentlyReadArticlesUntilRefreshFinishes() async throws {
        let url = try #require(URL(string: "https://example.org/feed"))
        let source = Subscription(title: "Example", url: url, category: "制作")
        let older = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "1", title: "Older topic", publishedAt: Date(timeIntervalSince1970: 100)
        ))
        let newer = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "2", title: "Newer topic", publishedAt: Date(timeIntervalSince1970: 200)
        ))
        let incoming = FeedEntry(id: "3", title: "Latest topic", publishedAt: Date(timeIntervalSince1970: 300))
        let client = PausingLoader()
        let library = ReaderLibrary(
            initial: LibrarySnapshot(subscriptions: [source], articles: [older, newer]), client: client
        )

        library.markRead(newer.id)
        let refresh = Task { await library.refresh() }
        await client.waitUntilLoading()
        library.markAllRead(in: .category("制作"))
        #expect(library.articles(in: .unread).map(\.id) == [newer.id, older.id])
        #expect(library.unreadCount(in: .all) == 0)
        #expect(library.adjacentArticle(.previous, from: older, in: .subscription(source.id),
                                        search: "topic")?.id == newer.id)

        await client.complete(FetchedFeed(url: url, document: FeedDocument(title: source.title, entries: [incoming])))
        await refresh.value

        for scope in [ReaderScope.all, .unread, .subscription(source.id), .category("制作")] {
            #expect(library.articles(in: scope, search: "topic").map(\.entry) == [incoming])
        }
        #expect(library.adjacentArticle(.next, from: newer, in: .all) == nil)
        #expect(library.snapshot.articles.filter(\.isRead).map(\.id) == [older.id, newer.id])
    }

    @Test func anInProgressSubscriptionDoesNotRecreateADeletedFolder() async throws {
        let url = try #require(URL(string: "https://example.org/feed"))
        let client = PausingLoader()
        let library = ReaderLibrary(client: client)
        try library.createFolder("制作")

        let add = Task { try await library.add(url.absoluteString, category: "制作") }
        await client.waitUntilLoading()
        try library.deleteFolder("制作")
        await client.complete(FetchedFeed(url: url, document: FeedDocument(title: "Example", entries: [])))

        await #expect(throws: LibraryError.folderNotFound) { try await add.value }
        #expect(library.categories.isEmpty)
        #expect(library.snapshot.subscriptions.isEmpty)
        #expect(!library.isAdding)
    }

    @Test func keepsLastSuccessfulRefreshDateWhenEveryFeedFails() async throws {
        let url = try #require(URL(string: "https://example.org/feed"))
        let lastSuccess = Date(timeIntervalSince1970: 100)
        let source = Subscription(title: "Example", url: url)
        let article = Article(subscriptionID: source.id, entry: FeedEntry(id: "1", title: "First"))
        let client = ScriptedLoader(responses: [url: [.failure(.offline)]])
        let library = ReaderLibrary(
            initial: LibrarySnapshot(subscriptions: [source], articles: [article], lastRefresh: lastSuccess),
            client: client
        )
        library.markRead(article.id)
        #expect(library.articles(in: .all).map(\.id) == [article.id])

        await library.refresh()

        #expect(library.snapshot.lastRefresh == lastSuccess)
        #expect(library.errorMessage?.contains("Example") == true)
        #expect(library.articles(in: .all).isEmpty)
    }

    @Test func filtersByScopeAndSearchAndMarksOnlyThatScopeRead() throws {
        let writing = Subscription(title: "編集室", url: nil, category: "制作")
        let field = Subscription(title: "Field Notes", url: nil, category: "日々")
        let older = Article(subscriptionID: writing.id, entry: FeedEntry(
            id: "1", title: "Café", summary: "静かな場所", publishedAt: Date(timeIntervalSince1970: 100)
        ), isSaved: true)
        let newest = Article(subscriptionID: field.id, entry: FeedEntry(
            id: "1", title: "Quiet hours", author: "Mina", publishedAt: Date(timeIntervalSince1970: 300)
        ))
        let middle = Article(subscriptionID: writing.id, entry: FeedEntry(
            id: "2", title: "ノート", publishedAt: Date(timeIntervalSince1970: 200)
        ), isRead: true)
        let library = ReaderLibrary(
            initial: LibrarySnapshot(subscriptions: [writing, field], articles: [older, newest, middle]),
            client: ScriptedLoader(responses: [:])
        )

        #expect(library.articles(in: .all).map(\.id) == [newest.id, older.id])
        #expect(library.articles(in: .unread).map(\.id) == [newest.id, older.id])
        #expect(library.articles(in: .saved).map(\.id) == [older.id])
        #expect(library.articles(in: .all, search: "  ｃａｆｅ   静かな  ").map(\.id) == [older.id])
        #expect(library.articles(in: .all, search: "mina notes").map(\.id) == [newest.id])
        #expect(library.unreadCount(in: .category("制作")) == 1)

        library.markAllRead(in: .category("制作"))
        try library.setCategory("  制作 ", for: field.id)
        #expect(library.unreadCount(in: .all) == 1)
        #expect(Set(library.categories) == ["制作", "日々"])
        #expect(library.articles(in: .category("日々")).isEmpty)
        #expect(library.articles(in: .category("制作")).map(\.id) == [newest.id, older.id])

        library.unsubscribe(writing.id)
        #expect(library.snapshot.subscriptions.map(\.id) == [field.id])
        #expect(library.snapshot.articles.map(\.id) == [newest.id])
    }

    @Test func movesWithinTheSearchAndScopeInTheDisplayedOrderWithoutWrapping() {
        let (library, source, older, middle, newest) = navigationLibrary()

        #expect(library.articles(in: .subscription(source.id), search: "topic", order: .oldest) == [older, newest])
        #expect(library.adjacentArticle(.next, from: nil, in: .all, search: "topic") == newest)
        #expect(library.adjacentArticle(.previous, from: nil, in: .all, search: "topic") == older)
        #expect(library.adjacentArticle(.next, from: newest, in: .subscription(source.id), search: "topic") == older)
        #expect(library.adjacentArticle(.next, from: older, in: .all, search: "topic") == nil)
        #expect(library.adjacentArticle(.previous, from: newest, in: .all, search: "topic") == nil)
        #expect(library.adjacentArticle(.next, from: older, in: .all, order: .oldest) == middle)
        #expect(library.adjacentArticle(.previous, from: newest, in: .all, order: .oldest) == middle)
        #expect(library.adjacentArticle(.next, from: nil, in: .all, search: "no results") == nil)
    }

    @Test func movesBackToAnArticleOpenedWhileReadingUnreadItems() {
        let (library, _, older, middle, newest) = navigationLibrary()
        library.markRead(newest.id)
        library.markRead(middle.id)

        #expect(library.articles(in: .unread).map(\.id) == [newest.id, middle.id, older.id])
        #expect(library.adjacentArticle(.previous, from: middle, in: .unread)?.id == newest.id)
        #expect(library.adjacentArticle(.next, from: middle, in: .unread) == older)
        #expect(library.adjacentArticle(.previous, from: older, in: .unread, search: "topic")?.id == newest.id)
    }

    private func navigationLibrary() -> (ReaderLibrary, Subscription, Article, Article, Article) {
        let source = Subscription(title: "First", url: nil)
        let other = Subscription(title: "Other", url: nil)
        let older = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "1", title: "Older topic", publishedAt: Date(timeIntervalSince1970: 100)
        ))
        let middle = Article(subscriptionID: other.id, entry: FeedEntry(
            id: "1", title: "Middle", publishedAt: Date(timeIntervalSince1970: 200)
        ))
        let newest = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "2", title: "Newest topic", publishedAt: Date(timeIntervalSince1970: 300)
        ))
        let library = ReaderLibrary(
            initial: LibrarySnapshot(subscriptions: [source, other], articles: [older, newest, middle]),
            client: ScriptedLoader(responses: [:])
        )
        return (library, source, older, middle, newest)
    }

    @Test func searchUsesTheVisibleArticleBody() {
        let source = Subscription(title: "Field Notes", url: nil)
        let article = Article(subscriptionID: source.id, entry: FeedEntry(
            id: "1", title: "Field Record", summary: "A short update",
            content: "<p>Soft<em>ware</em> et r&eacute;sum&eacute;</p><style>.hiddenclass { color: blue; }</style>"
        ))
        let library = ReaderLibrary(
            initial: LibrarySnapshot(subscriptions: [source], articles: [article]),
            client: ScriptedLoader(responses: [:])
        )

        #expect(library.articles(in: .all, search: "software resume") == [article])
        #expect(library.articles(in: .all, search: "hiddenclass").isEmpty)
    }

    @Test func persistsMutationsAndUsesExistingStateAtTheNextLaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let url = try #require(URL(string: "https://example.org/feed"))
        let feed = FetchedFeed(url: url, document: FeedDocument(title: "Example", entries: [
            FeedEntry(id: "1", title: "First"),
        ]))
        let client = ScriptedLoader(responses: [url: [.success(feed)]])
        let library = ReaderLibrary(fileURL: file, client: client)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let subscription = try await library.add(url.absoluteString)
        let article = try #require(library.snapshot.articles.first)
        library.markRead(article.id)
        library.toggleSaved(article.id)
        try library.setCategory("制作", for: subscription.id)

        let relaunch = ReaderLibrary(
            fileURL: file,
            initial: LibrarySnapshot(subscriptions: [Subscription(title: "Sample", url: nil)]),
            client: client
        )
        #expect(relaunch.snapshot == library.snapshot)
        #expect(relaunch.persistenceError == nil)
        #expect(relaunch.unreadCount(in: .all) == 0)
        for scope in [ReaderScope.all, .unread, .subscription(subscription.id), .category("制作")] {
            #expect(relaunch.articles(in: scope, search: "First").isEmpty)
            #expect(relaunch.adjacentArticle(.next, from: nil, in: scope) == nil)
        }
        #expect(relaunch.articles(in: .saved).map(\.id) == [article.id])

        relaunch.markRead(article.id, read: false)
        #expect(relaunch.articles(in: .all).map(\.id) == [article.id])
        #expect(relaunch.unreadCount(in: .all) == 1)
    }

    @Test func preservesAnUnreadableLibraryInsteadOfWritingOverIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("library.json")
        let originalData = Data("broken library".utf8)
        try originalData.write(to: file)
        let url = try #require(URL(string: "https://example.org/feed"))
        let client = ScriptedLoader(responses: [:])
        let library = ReaderLibrary(fileURL: file, client: client)

        #expect(library.persistenceError != nil)
        await #expect(throws: LibraryError.persistenceUnavailable) { try await library.add(url.absoluteString) }
        #expect(try Data(contentsOf: file) == originalData)
        #expect(await client.requests.isEmpty)
    }

    @Test func completedRefreshDoesNotRestoreAnUnsubscribedFeed() async throws {
        let url = try #require(URL(string: "https://example.org/feed"))
        let subscription = Subscription(title: "Example", url: url)
        let result = FetchedFeed(url: url, document: FeedDocument(title: "Example", entries: [
            FeedEntry(id: "1", title: "First"),
        ]))
        let client = PausingLoader()
        let library = ReaderLibrary(initial: LibrarySnapshot(subscriptions: [subscription]), client: client)
        let refresh = Task { await library.refresh() }
        await client.waitUntilLoading()

        library.unsubscribe(subscription.id)
        await client.complete(result)
        await refresh.value

        #expect(library.snapshot.subscriptions.isEmpty)
        #expect(library.snapshot.articles.isEmpty)
    }

    @Test func removingSamplesKeepsRealSubscriptionsAndTheirSavedArticles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        let url = try #require(URL(string: "https://example.org/feed"))
        let firstSample = Subscription(title: "Sample 1", url: nil)
        let secondSample = Subscription(title: "Sample 2", url: nil, category: "Samples")
        let real = Subscription(title: "Real feed", url: url)
        let entry = FeedEntry(id: "entry", title: "Article")
        let realArticle = Article(subscriptionID: real.id, entry: entry, isSaved: true)
        let snapshot = LibrarySnapshot(subscriptions: [firstSample, real, secondSample], articles: [
            Article(subscriptionID: firstSample.id, entry: entry, isSaved: true),
            realArticle,
            Article(subscriptionID: secondSample.id, entry: entry),
        ])
        let client = ScriptedLoader(responses: [:])
        let library = ReaderLibrary(fileURL: file, initial: snapshot, client: client)

        library.removeSampleSubscriptions()

        let reopened = ReaderLibrary(fileURL: file, initial: snapshot, client: client)
        #expect(reopened.snapshot.subscriptions == [real])
        #expect(reopened.snapshot.articles == [realArticle])
    }
}

private enum TestFeedError: Error {
    case offline
}

private actor ScriptedLoader: FeedLoading {
    let responses: [URL: [Result<FetchedFeed, TestFeedError>]]
    private(set) var requests: [URL] = []

    init(responses: [URL: [Result<FetchedFeed, TestFeedError>]]) {
        self.responses = responses
    }

    func fetch(_ url: URL) async throws -> FetchedFeed {
        let index = requests.filter { $0 == url }.count
        requests.append(url)
        guard let results = responses[url], results.indices.contains(index) else {
            throw TestFeedError.offline
        }
        return try results[index].get()
    }
}

private actor PausingLoader: FeedLoading {
    private var fetchContinuation: CheckedContinuation<FetchedFeed, any Error>?
    private var waitContinuation: CheckedContinuation<Void, Never>?

    func fetch(_ url: URL) async throws -> FetchedFeed {
        try await withCheckedThrowingContinuation { continuation in
            fetchContinuation = continuation
            waitContinuation?.resume()
            waitContinuation = nil
        }
    }

    func waitUntilLoading() async {
        guard fetchContinuation == nil else { return }
        await withCheckedContinuation { waitContinuation = $0 }
    }

    func complete(_ result: FetchedFeed) {
        fetchContinuation?.resume(returning: result)
        fetchContinuation = nil
    }
}
