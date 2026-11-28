import Foundation
import Testing
@testable import FolioCore

@MainActor
struct ArticleSummaryTests {
    @Test func startupProcessesTheWholeLibraryNewestFirstEvenWithoutAnOpenArticle() async throws {
        let firstFeed = Subscription(title: "First", url: nil)
        let secondFeed = Subscription(title: "Second", url: nil)
        let old = article("old", in: firstFeed, date: 1)
        let middle = article("middle", in: firstFeed, date: 2)
        var newest = article("newest", in: secondFeed, date: 3, text: "<p>本文 &amp; 補足</p>")
        newest.isRead = true
        let recorder = SummaryRecorder()
        let store = ArticleSummaryStore { await recorder.generate($0) }
        let library = ReaderLibrary(initial: .init(subscriptions: [firstFeed, secondFeed], articles: [old, newest, middle]),
                                    client: FeedClient(), articleSummaries: store)

        library.startArticleSummaries()
        await store.worker?.value

        #expect(await recorder.requests.map(\.articleID) == [newest.id, middle.id, old.id])
        #expect(await recorder.requests.first?.body == "本文 & 補足")
        #expect(store.points(for: newest.id) == ["newestの要点"])
    }

    @Test func refreshPrioritizesNewArticlesAndReadingContinuesDuringGeneration() async throws {
        let address = try #require(URL(string: "https://example.com/feed"))
        let feed = Subscription(title: "Feed", url: address)
        let waiting = article("waiting", in: feed, date: 1)
        let active = article("active", in: feed, date: 2)
        let new = article("new", in: feed, date: 3)
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let recorder = SummaryRecorder()
        let store = ArticleSummaryStore { request in
            let result = await recorder.generate(request)
            if request.articleID == active.id {
                started.continuation.yield(())
                for await _ in release.stream { break }
            }
            return result
        }
        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: [waiting, active]),
                                    client: SummaryFeedLoader(entries: [new.entry]), articleSummaries: store)

        library.startArticleSummaries()
        for await _ in started.stream { break }
        defer {
            release.continuation.finish()
            started.continuation.finish()
        }
        #expect(store.points(for: active.id) == nil)
        library.markRead(active.id)
        library.toggleSaved(active.id)
        #expect(library.articles(in: .saved).first?.entry.content == active.entry.content)

        await library.refresh()
        #expect(library.articles(in: .all).first?.id == new.id)
        #expect(await recorder.requests.map(\.articleID) == [active.id])

        release.continuation.yield(())
        await store.worker?.value
        #expect(await recorder.requests.map(\.articleID) == [active.id, new.id, waiting.id])
        #expect(library.articles(in: .saved).first?.isRead == true)
    }

    @Test func keepsCachedSummariesAndRegeneratesOnlyChangedArticleText() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let feed = Subscription(title: "Feed", url: nil)
        let unchanged = article("unchanged", in: feed, date: 2)
        let before = article("changed", in: feed, date: 1, text: "前の本文")
        let after = article("changed", in: feed, date: 1, text: "新しい本文")
        let recorder = SummaryRecorder()
        let first = ArticleSummaryStore(directory: directory) { await recorder.generate($0) }
        first.schedule([before, unchanged], subscriptions: [feed.id])
        await first.worker?.value

        let offline = ArticleSummaryStore(directory: directory, isAvailable: { false }) { _ in
            Issue.record("An unavailable model must not be called")
            return []
        }
        offline.schedule([after, unchanged], subscriptions: [feed.id])
        await offline.worker?.value
        #expect(offline.points(for: unchanged.id) == ["unchangedの要点"])
        #expect(offline.points(for: after.id) == nil)

        let reopened = ArticleSummaryStore(directory: directory) { await recorder.generate($0) }
        reopened.schedule([after, unchanged], subscriptions: [feed.id])
        await reopened.worker?.value
        #expect(await recorder.requests.map(\.articleID) == [unchanged.id, before.id, after.id])
        #expect(await recorder.requests.last?.body == "新しい本文")
        #expect(reopened.points(for: after.id) == ["changedの要点"])
    }

    @Test func continuesPastFailuresAndLeavesArticlesWithoutTextReadable() async throws {
        let feed = Subscription(title: "Feed", url: nil)
        let blank = article("blank", in: feed, date: 4, text: "<script>hidden</script>")
        let failed = article("failed", in: feed, date: 3)
        var excerpt = article("excerpt", in: feed, date: 2, text: "")
        excerpt.entry.summary = "配信元の抜粋"
        let recorder = SummaryRecorder()
        let store = ArticleSummaryStore { request in
            let result = await recorder.generate(request)
            if request.articleID == failed.id { throw CocoaError(.fileReadUnknown) }
            return result
        }
        store.schedule([excerpt, blank, failed], subscriptions: [feed.id])
        await store.worker?.value

        #expect(await recorder.requests.map(\.articleID) == [failed.id, excerpt.id])
        #expect(await recorder.requests.last?.excerpt == "配信元の抜粋")
        #expect(store.points(for: blank.id) == nil)
        #expect(store.points(for: failed.id) == nil)
        #expect(store.points(for: excerpt.id) == ["excerptの要点"])
    }

    @Test func discardsGenerationWhenTheActiveArticleChanges() async {
        let feed = Subscription(title: "Feed", url: nil)
        let before = article("entry", in: feed, date: 1, text: "前の本文")
        let after = article("entry", in: feed, date: 1, text: "新しい本文")
        let started = AsyncStream<Void>.makeStream()
        let newStarted = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let newRelease = AsyncStream<Void>.makeStream()
        let store = ArticleSummaryStore { request in
            if request.body == "前の本文" {
                started.continuation.yield(())
                for await _ in release.stream { break }
            } else {
                newStarted.continuation.yield(())
                for await _ in newRelease.stream { break }
            }
            return [request.body]
        }
        defer {
            for stream in [started, newStarted, release, newRelease] { stream.continuation.finish() }
        }

        store.schedule([before], subscriptions: [feed.id])
        for await _ in started.stream { break }
        store.schedule([after], subscriptions: [feed.id])
        release.continuation.yield(())
        for await _ in newStarted.stream { break }
        #expect(store.points(for: after.id) == nil)
        newRelease.continuation.yield(())
        await store.worker?.value
        #expect(store.points(for: after.id) == ["新しい本文"])
    }

    private func article(_ id: String, in feed: Subscription, date: Double, text: String = "記事の本文") -> Article {
        Article(subscriptionID: feed.id, entry: .init(id: id, title: id, content: text,
                                                     publishedAt: Date(timeIntervalSince1970: date)))
    }
}

private struct SummaryFeedLoader: FeedLoading {
    let entries: [FeedEntry]

    func fetch(_ url: URL) async throws -> FetchedFeed {
        FetchedFeed(url: url, document: .init(title: "Feed", entries: entries))
    }
}

private actor SummaryRecorder {
    private(set) var requests: [ArticleSummaryRequest] = []

    func generate(_ request: ArticleSummaryRequest) -> [String] {
        requests.append(request)
        return ["\(request.title)の要点"]
    }
}
