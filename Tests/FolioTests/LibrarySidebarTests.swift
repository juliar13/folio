import AppKit
import FolioCore
import SwiftUI
import Testing
@testable import Folio

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct LibrarySidebarTests {
    @Observable fileprivate final class SidebarSelection {
        var scope = ReaderScope.all
        var collapsedCategories: Set<String> = []
        var requestedNewFolder = false
    }

    private struct InteractiveSidebar: View {
        let library: ReaderLibrary
        @Bindable var selection: SidebarSelection

        var body: some View {
            LibrarySidebar(
                library: library, scope: selection.scope, select: { selection.scope = $0 }, add: {}, refresh: {},
                editCategory: { _ in }, removeFeed: { _ in }, removeSamples: {},
                editFolder: { if case .create = $0 { selection.requestedNewFolder = true } }, deleteFolder: { _ in },
                collapsedCategories: $selection.collapsedCategories, categoriesShowingFeedsWithoutUnread: .constant([])
            )
        }
    }

    @Test func clickingTheFolioIconOpensTheWebAppURL() async throws {
        let library = ReaderLibrary(client: FeedClient())
        let webURL = URL(string: "http://192.168.1.23:8787")!
        var openedURLs: [URL] = []
        let sidebar = LibrarySidebar(
            library: library, scope: .all, webURL: webURL, select: { _ in }, add: {}, refresh: {},
            editCategory: { _ in }, removeFeed: { _ in }, removeSamples: {},
            editFolder: { _ in }, deleteFolder: { _ in },
            collapsedCategories: .constant([]), categoriesShowingFeedsWithoutUnread: .constant([])
        )
        .environment(\.openURL, OpenURLAction { url in
            openedURLs.append(url)
            return .handled
        })
        let window = sidebarWindow(sidebar)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        try await click(atX: 36, fromTop: 65, in: window)
        #expect(openedURLs == [webURL])
    }

    @Test func webURLUsesConfiguredSharedServerAndFallsBackToLocalServer() {
        #expect(SharedLibraryPreferences.webURL(for: "") == URL(string: "http://127.0.0.1:8787")!)
        #expect(SharedLibraryPreferences.webURL(for: "http://192.168.1.23:8787/") == URL(string: "http://192.168.1.23:8787")!)
        #expect(SharedLibraryPreferences.webURL(for: "https://192.168.1.23:8787") == URL(string: "https://192.168.1.23:8787")!)
        #expect(SharedLibraryPreferences.webURL(for: "not a url") == URL(string: "http://127.0.0.1:8787")!)
    }

    @Test func emptyLibraryOffersFolderCreationAndShowsAnEmptyFolder() async throws {
        let library = ReaderLibrary(client: FeedClient())
        let selection = SidebarSelection()
        let window = sidebarWindow(InteractiveSidebar(library: library, selection: selection))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        try await click(atX: 214, fromTop: 369, in: window)
        #expect(selection.requestedNewFolder)

        try library.createFolder("Blog")
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        try await clickFolder(atX: 63, in: window)
        #expect(selection.scope == .category("Blog"))
    }

    @Test func clickingTheFolderNameSelectsTheFolderAndTogglesItOnEveryClick() async throws {
        let source = Subscription(title: "Feed", url: nil, category: "Blog")
        let library = ReaderLibrary(initial: .init(subscriptions: [source]), client: FeedClient())
        let selection = SidebarSelection()
        let window = sidebarWindow(InteractiveSidebar(library: library, selection: selection))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        try await clickFolder(atX: 63, in: window)
        #expect(selection.scope == .category("Blog"))
        #expect(selection.collapsedCategories == ["Blog"])

        try await clickFolder(atX: 63, in: window)
        #expect(selection.scope == .category("Blog"))
        #expect(selection.collapsedCategories.isEmpty)

        selection.scope = .all
        try await clickFolder(atX: 20, in: window)
        #expect(selection.scope == .all)
        #expect(selection.collapsedCategories == ["Blog"])
    }

    @Test func folderShowsTheSameUnreadCountWhenExpanded() throws {
        let source = Subscription(title: "Feed", url: nil, category: "Blog")
        let article = Article(subscriptionID: source.id, entry: .init(id: "unread", title: "Unread"))
        let library = ReaderLibrary(initial: .init(subscriptions: [source], articles: [article]), client: FeedClient())

        let collapsed = try folderCountImage(in: library, collapsed: true)
        let expanded = try folderCountImage(in: library, collapsed: false)
        library.markRead(article.id)
        let zeroUnread = try folderCountImage(in: library, collapsed: true)

        #expect(collapsed != zeroUnread)
        #expect(expanded == collapsed)
    }

    private func folderCountImage(in library: ReaderLibrary, collapsed: Bool) throws -> Data {
        let sidebar = LibrarySidebar(library: library, scope: .all, select: { _ in }, add: {}, refresh: {},
                                     editCategory: { _ in }, removeFeed: { _ in }, removeSamples: {},
                                     editFolder: { _ in }, deleteFolder: { _ in },
                                     collapsedCategories: .constant(collapsed ? ["Blog"] : []),
                                     categoriesShowingFeedsWithoutUnread: .constant([]))
        let window = sidebarWindow(sidebar)
        defer { window.orderOut(nil) }
        let hosting = try #require(window.contentView)
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)

        // The first folder's count sits at the trailing edge of its row in this fixture.
        let scale = CGFloat(bitmap.pixelsWide) / hosting.bounds.width
        let countBounds = CGRect(x: 207 * scale, y: 370 * scale, width: 17 * scale, height: 24 * scale)
        let countImage = try #require(bitmap.cgImage?.cropping(to: countBounds))
        return try #require(NSBitmapImageRep(cgImage: countImage).tiffRepresentation)
    }

    private func sidebarWindow(_ sidebar: some View) -> NSWindow {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 240, height: 600)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: sidebar.frame(width: bounds.width, height: bounds.height)
            .environment(\.colorScheme, .light))
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    private func clickFolder(atX x: CGFloat, in window: NSWindow) async throws {
        try await click(atX: x, fromTop: 390, in: window)
    }

    private func click(atX x: CGFloat, fromTop: CGFloat, in window: NSWindow) async throws {
        let content = try #require(window.contentView)
        let y = content.isFlipped ? fromTop : content.bounds.height - fromTop
        let location = content.convert(NSPoint(x: x, y: y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(50))
        content.layoutSubtreeIfNeeded()
    }

    @Test func movingThroughFoldersAndFeedsIsStableAfterReadStatusChanges() {
        let readFeed = Subscription(title: "Read feed", url: nil, category: "Blog")
        let unreadFeed = Subscription(title: "Unread feed", url: nil, category: "Blog")
        let uncategorized = Subscription(title: "Uncategorized", url: nil)
        let unread = Article(subscriptionID: unreadFeed.id, entry: .init(id: "unread", title: "Unread"))
        let feeds = SidebarFeeds(snapshot: .init(subscriptions: [readFeed, unreadFeed, uncategorized], articles: [unread]))

        let destinations = feeds.destinations(categories: ["Blog"])
        #expect(destinations == [.category("Blog"), .subscription(readFeed.id),
                                 .subscription(unreadFeed.id), .subscription(uncategorized.id)])
        let allRead = SidebarFeeds(snapshot: .init(subscriptions: [readFeed, unreadFeed, uncategorized]))
        #expect(allRead.destinations(categories: ["Blog"]) == destinations)
        #expect(feeds.adjacentScope(.next, from: .all, categories: ["Blog"]) == .category("Blog"))
        #expect(feeds.adjacentScope(.next, from: .subscription(readFeed.id), categories: ["Blog"]) == .subscription(unreadFeed.id))
        #expect(feeds.adjacentScope(.previous, from: .subscription(readFeed.id), categories: ["Blog"]) == .category("Blog"))
        #expect(feeds.adjacentScope(.next, from: .subscription(uncategorized.id), categories: ["Blog"]) == nil)
    }

    @Test func savedCountIncludesReadAndUnreadArticlesAndFollowsBookmarkChanges() {
        let firstFeed = Subscription(title: "First feed", url: nil, category: "Blog")
        let secondFeed = Subscription(title: "Second feed", url: nil)
        let read = Article(subscriptionID: firstFeed.id, entry: .init(id: "read", title: "Read"), isRead: true, isSaved: true)
        let unread = Article(subscriptionID: secondFeed.id, entry: .init(id: "unread", title: "Unread"), isSaved: true)
        let unsaved = Article(subscriptionID: firstFeed.id, entry: .init(id: "unsaved", title: "Unsaved"))
        let library = ReaderLibrary(
            initial: .init(subscriptions: [firstFeed, secondFeed], articles: [read, unread, unsaved]),
            client: FeedClient()
        )

        #expect(SidebarFeeds(snapshot: library.snapshot).savedCount == 2)

        library.markRead(unread.id)
        #expect(SidebarFeeds(snapshot: library.snapshot).savedCount == 2)

        library.toggleSaved(read.id)
        #expect(SidebarFeeds(snapshot: library.snapshot).savedCount == 1)

        library.toggleSaved(unread.id)
        #expect(SidebarFeeds(snapshot: library.snapshot).savedCount == 0)

        library.toggleSaved(unsaved.id)
        #expect(SidebarFeeds(snapshot: library.snapshot).savedCount == 1)
    }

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
