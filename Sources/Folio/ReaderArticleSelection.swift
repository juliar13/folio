import FolioCore

enum ReaderHistoryDirection {
    case back, forward
}

enum ReaderArticleMoveOutcome: Equatable {
    case moved
    case reachedEnd
    case none
}

extension ReaderScope {
    var isSubscriptionFeed: Bool {
        switch self {
        case .subscription, .category: true
        case .all, .today, .unread, .saved: false
        }
    }
}

@MainActor
struct ReaderArticleSelection {
    private(set) var id: String?
    private(set) var openID: String?
    private var hiddenID: String?
    private var history: [String]
    private var historyIndex: Int

    init(openID: String? = nil) {
        id = openID
        self.openID = openID
        history = openID.map { [$0] } ?? []
        historyIndex = history.count - 1
    }

    func article(in library: ReaderLibrary) -> Article? {
        guard let id else { return nil }
        return library.snapshot.articles.first { $0.id == id }
    }

    mutating func select(_ article: Article, opening: Bool, in library: ReaderLibrary) {
        if opening, historyIndex < 0 || history[historyIndex] != article.id {
            history.removeLast(history.count - historyIndex - 1)
            history.append(article.id)
            historyIndex = history.count - 1
        }
        show(article, opening: opening, in: library)
    }

    mutating func clear() {
        id = nil
        openID = nil
        hiddenID = nil
    }

    func canNavigateHistory(_ direction: ReaderHistoryDirection, in library: ReaderLibrary) -> Bool {
        historyDestination(direction, in: library) != nil
    }

    mutating func navigateHistory(_ direction: ReaderHistoryDirection, in library: ReaderLibrary) -> Bool {
        guard let destination = historyDestination(direction, in: library) else { return false }
        historyIndex = destination.index
        show(destination.article, opening: true, in: library)
        return true
    }

    private mutating func show(_ article: Article, opening: Bool, in library: ReaderLibrary) {
        id = article.id
        openID = opening ? article.id : nil
        hiddenID = nil
        if opening { library.markRead(article.id) }
    }

    private func historyDestination(_ direction: ReaderHistoryDirection, in library: ReaderLibrary)
        -> (index: Int, article: Article)? {
        let candidates: StrideTo<Int>
        switch direction {
        case .back:
            // When the reader is empty, Back first reopens the last article.
            let start = openID == nil ? historyIndex : historyIndex - 1
            candidates = stride(from: start, to: -1, by: -1)
        case .forward:
            candidates = stride(from: historyIndex + 1, to: history.count, by: 1)
        }
        for index in candidates {
            if let article = library.snapshot.articles.first(where: { $0.id == history[index] }) {
                return (index, article)
            }
        }
        return nil
    }

    mutating func move(_ direction: ReaderArticleDirection, opening: Bool, in scope: ReaderScope,
                       search: String, order: ReaderArticleOrder, library: ReaderLibrary) -> Bool {
        moveOutcome(direction, opening: opening, in: scope, search: search, order: order, library: library) == .moved
    }

    mutating func moveOutcome(_ direction: ReaderArticleDirection, opening: Bool, in scope: ReaderScope,
                              search: String, order: ReaderArticleOrder,
                              library: ReaderLibrary) -> ReaderArticleMoveOutcome {
        let anchor = library.snapshot.articles.first { $0.id == (id ?? hiddenID) }
        if let adjacent = library.adjacentArticle(direction, from: anchor, in: scope,
                                                  search: search, order: order) {
            select(adjacent, opening: opening, in: library)
            return .moved
        }
        let hasQuery = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let inContext = hiddenID != nil
            || !library.articles(in: scope, search: search, order: order).isEmpty
            || (openID != nil && !hasQuery)
        return direction == .next && anchor != nil && inContext ? .reachedEnd : .none
    }

    mutating func toggleOpen(in library: ReaderLibrary) -> Bool {
        guard let article = article(in: library) else { return false }
        select(article, opening: openID == nil, in: library)
        return true
    }

    mutating func hide(in scope: ReaderScope, library: ReaderLibrary) -> Bool {
        guard let id, library.markReadAndHide(id, in: scope) else { return false }
        clear()
        hiddenID = id
        return true
    }
}
