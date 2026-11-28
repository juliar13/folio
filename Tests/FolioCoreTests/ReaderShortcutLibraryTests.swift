import Foundation
import Testing
@testable import FolioCore

@MainActor
struct ReaderShortcutLibraryTests {
    @Test func todayUsesPublicationDateWithReceiptDateAsFallback() throws {
        let today = Calendar.current.startOfDay(for: .now)
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let feed = Subscription(title: "Feed", url: nil)
        let published = Article(subscriptionID: feed.id, entry: .init(id: "new", title: "New", publishedAt: today), receivedAt: today)
        let fallback = Article(subscriptionID: feed.id, entry: .init(id: "fallback", title: "Fallback"), receivedAt: today)
        let older = Article(subscriptionID: feed.id, entry: .init(id: "old", title: "Old", publishedAt: yesterday), receivedAt: today)
        let scheduled = Article(subscriptionID: feed.id, entry: .init(id: "future", title: "Future", publishedAt: tomorrow), receivedAt: today)
        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: [published, fallback, older, scheduled]), client: FeedClient())

        #expect(Set(library.articles(in: .today).map(\.id)) == [published.id, fallback.id])
        #expect(library.unreadCount(in: .today) == 2)
        library.markAllRead(in: .today)
        #expect(library.unreadCount(in: .today) == 0)
        #expect(library.unreadCount(in: .all) == 2)
    }

    @Test func markReadAndHideRemovesRecentlyReadArticleAndPreservesBookmark() {
        let feed = Subscription(title: "Feed", url: nil)
        let article = Article(subscriptionID: feed.id, entry: .init(id: "saved", title: "Saved"), isSaved: true)
        let library = ReaderLibrary(initial: .init(subscriptions: [feed], articles: [article]), client: FeedClient())

        library.markRead(article.id)
        #expect(library.articles(in: .all).count == 1)
        library.markReadAndHide(article.id, in: .all)
        #expect(library.articles(in: .all).isEmpty)
        #expect(library.articles(in: .subscription(feed.id)).isEmpty)
        #expect(library.articles(in: .saved).first?.isRead == true)

        library.markReadAndHide(article.id, in: .saved)
        #expect(library.articles(in: .saved).isEmpty)
        #expect(library.snapshot.articles.first?.isSaved == true)
        library.markRead(article.id, read: false)
        #expect(library.articles(in: .saved).first?.id == article.id)
        #expect(library.articles(in: .all).first?.id == article.id)
    }
}
