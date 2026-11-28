import FolioCore
import Testing
@testable import Folio

@MainActor
struct LibrarySidebarTests {
    @Test func keepsUnreadFeedsVisibleAndRevealsZeroUnreadFeedsWithinTheirOwnGroup() {
        let readFeed = Subscription(title: "Read feed", url: nil, category: "Blog")
        let unreadFeed = Subscription(title: "Unread feed", url: nil, category: "Blog")
        let emptyFeed = Subscription(title: "Empty feed", url: nil, category: "Blog")
        let anotherUnreadFeed = Subscription(title: "Another unread feed", url: nil, category: "Blog")
        let uncategorized = Subscription(title: "Uncategorized feed", url: nil)
        let read = Article(subscriptionID: readFeed.id, entry: .init(id: "read", title: "Read"), isRead: true)
        let unread = Article(subscriptionID: unreadFeed.id, entry: .init(id: "unread", title: "Unread"))
        let anotherUnread = Article(subscriptionID: anotherUnreadFeed.id, entry: .init(id: "another", title: "Another"))
        let snapshot = LibrarySnapshot(
            subscriptions: [readFeed, unreadFeed, emptyFeed, anotherUnreadFeed, uncategorized],
            articles: [read, unread, anotherUnread]
        )
        let feeds = SidebarFeeds(snapshot: snapshot)

        let collapsed = feeds.group("Blog", showsFeedsWithoutUnread: false)
        #expect(collapsed.unread == [unreadFeed, anotherUnreadFeed])
        #expect(collapsed.revealed.isEmpty)
        #expect(collapsed.countWithoutUnread == 2)

        let expanded = feeds.group("Blog", showsFeedsWithoutUnread: true)
        #expect(expanded.unread == [unreadFeed, anotherUnreadFeed])
        #expect(expanded.revealed == [readFeed, emptyFeed])
        #expect(feeds.group("", showsFeedsWithoutUnread: false).revealed.isEmpty)
        #expect(feeds.group("", showsFeedsWithoutUnread: true).revealed == [uncategorized])
    }

    @Test func regroupsAFeedWhenItsLastUnreadArticleIsReadOrAnArticleBecomesUnread() {
        let feed = Subscription(title: "Feed", url: nil, category: "Blog")
        let first = Article(subscriptionID: feed.id, entry: .init(id: "first", title: "First"))
        let second = Article(subscriptionID: feed.id, entry: .init(id: "second", title: "Second"))
        let library = ReaderLibrary(
            initial: .init(subscriptions: [feed], articles: [first, second]),
            client: FeedClient()
        )

        #expect(SidebarFeeds(snapshot: library.snapshot).unreadCounts[feed.id] == 2)
        library.markRead(first.id)
        let oneUnread = SidebarFeeds(snapshot: library.snapshot)
        #expect(oneUnread.unreadCounts[feed.id] == 1)
        #expect(oneUnread.group("Blog", showsFeedsWithoutUnread: false).unread == [feed])
        #expect(oneUnread.group("Blog", showsFeedsWithoutUnread: false).countWithoutUnread == 0)

        library.markRead(second.id)
        let allRead = SidebarFeeds(snapshot: library.snapshot)
        #expect(allRead.group("Blog", showsFeedsWithoutUnread: false).unread.isEmpty)
        #expect(allRead.group("Blog", showsFeedsWithoutUnread: false).countWithoutUnread == 1)
        #expect(allRead.group("Blog", showsFeedsWithoutUnread: true).revealed == [feed])

        library.markRead(first.id, read: false)
        let unreadAgain = SidebarFeeds(snapshot: library.snapshot)
        #expect(unreadAgain.group("Blog", showsFeedsWithoutUnread: true).unread == [feed])
        #expect(unreadAgain.group("Blog", showsFeedsWithoutUnread: true).revealed.isEmpty)
    }
}
