import AppKit
import FolioCore
import Testing
@testable import Folio

@MainActor
struct ReaderArticleHistoryTests {
    @Test func traversesOpenedArticlesInOrderAndReplacesTheForwardHistoryOnANewVisit() {
        let (library, articles) = makeLibrary()
        let (first, second, third) = (articles[0], articles[1], articles[2])
        var selection = ReaderArticleSelection()
        #expect(!selection.canNavigateHistory(.back, in: library))
        #expect(!selection.canNavigateHistory(.forward, in: library))

        selection.select(first, opening: true, in: library)
        selection.select(second, opening: true, in: library)
        selection.select(second, opening: true, in: library)
        #expect(selection.canNavigateHistory(.back, in: library))
        #expect(!selection.canNavigateHistory(.forward, in: library))

        let wentBack = selection.navigateHistory(.back, in: library)
        #expect(wentBack)
        #expect(selection.id == first.id)
        #expect(selection.openID == first.id)
        #expect(!selection.canNavigateHistory(.back, in: library))
        #expect(selection.canNavigateHistory(.forward, in: library))

        selection.select(first, opening: true, in: library)
        let wentForward = selection.navigateHistory(.forward, in: library)
        #expect(wentForward)
        #expect(selection.openID == second.id)

        _ = selection.navigateHistory(.back, in: library)
        selection.select(third, opening: true, in: library)
        #expect(!selection.canNavigateHistory(.forward, in: library))
        _ = selection.navigateHistory(.back, in: library)
        #expect(selection.openID == first.id)
        _ = selection.navigateHistory(.forward, in: library)
        #expect(selection.openID == third.id)
    }

    @Test func closingOrClearingTheSelectionKeepsVisitsAndHighlightingDoesNotRecordOne() {
        let (library, articles) = makeLibrary()
        var selection = ReaderArticleSelection()
        selection.select(articles[0], opening: true, in: library)
        selection.clear()
        let moved = selection.move(.next, opening: false, in: .all, search: "Article 1", order: .newest, library: library)
        #expect(moved)
        #expect(selection.id == articles[1].id)
        #expect(selection.openID == nil)

        _ = selection.navigateHistory(.back, in: library)
        #expect(selection.openID == articles[0].id)
        #expect(!selection.canNavigateHistory(.forward, in: library))

        selection.select(articles[2], opening: false, in: library)
        _ = selection.toggleOpen(in: library)
        _ = selection.toggleOpen(in: library)
        #expect(selection.openID == nil)
        _ = selection.navigateHistory(.back, in: library)
        #expect(selection.openID == articles[2].id)
        _ = selection.navigateHistory(.back, in: library)
        #expect(selection.openID == articles[0].id)
        #expect(!selection.canNavigateHistory(.back, in: library))
    }

    @Test func skipsDeletedVisitsAndReopensReadArticlesOutsideTheCurrentList() {
        let (library, articles) = makeLibrary()
        var selection = ReaderArticleSelection()
        selection.select(articles[0], opening: true, in: library)
        let hidden = selection.hide(in: .all, library: library)
        #expect(hidden)
        #expect(!library.articles(in: .all).contains { $0.id == articles[0].id })

        selection.select(articles[1], opening: true, in: library)
        selection.select(articles[2], opening: true, in: library)
        library.unsubscribe(articles[1].subscriptionID)

        _ = selection.navigateHistory(.back, in: library)
        #expect(selection.openID == articles[0].id)
        _ = selection.navigateHistory(.forward, in: library)
        #expect(selection.openID == articles[2].id)

        library.unsubscribe(articles[0].subscriptionID)
        #expect(!selection.canNavigateHistory(.back, in: library))
        let wentBack = selection.navigateHistory(.back, in: library)
        #expect(!wentBack)
        #expect(selection.openID == articles[2].id)
    }

    @Test func interpretsOnlySideButtonDownEventsAsHistoryNavigation() throws {
        #expect(ReaderShortcutMonitor.historyDirection(from: try mouse(.otherMouseDown, button: 3)) == .back)
        #expect(ReaderShortcutMonitor.historyDirection(from: try mouse(.otherMouseDown, button: 4)) == .forward)
        #expect(ReaderShortcutMonitor.historyDirection(from: try mouse(.otherMouseDown, button: 2)) == nil)
        #expect(ReaderShortcutMonitor.historyDirection(from: try mouse(.otherMouseDown, button: 5)) == nil)
        #expect(ReaderShortcutMonitor.historyDirection(from: try mouse(.otherMouseUp, button: 3)) == nil)
    }

    private func makeLibrary() -> (ReaderLibrary, [Article]) {
        let feeds = (0..<3).map { Subscription(title: "Feed \($0)", url: nil) }
        let articles = feeds.enumerated().map { index, feed in
            Article(subscriptionID: feed.id, entry: .init(id: String(index), title: "Article \(index)"))
        }
        return (ReaderLibrary(initial: .init(subscriptions: feeds, articles: articles), client: FeedClient()), articles)
    }

    private func mouse(_ type: CGEventType, button: UInt32) throws -> NSEvent {
        let number = try #require(CGMouseButton(rawValue: button))
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero,
                                         mouseButton: number))
        return try #require(NSEvent(cgEvent: event))
    }
}
