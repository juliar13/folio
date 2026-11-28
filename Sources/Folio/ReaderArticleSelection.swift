import FolioCore

@MainActor
struct ReaderArticleSelection {
    private(set) var id: String?
    private(set) var openID: String?
    private var hiddenID: String?

    init(openID: String? = nil) {
        id = openID
        self.openID = openID
    }

    func article(in library: ReaderLibrary) -> Article? {
        guard let id else { return nil }
        return library.snapshot.articles.first { $0.id == id }
    }

    mutating func select(_ article: Article, opening: Bool, in library: ReaderLibrary) {
        id = article.id
        openID = opening ? article.id : nil
        hiddenID = nil
        if opening { library.markRead(article.id) }
    }

    mutating func move(_ direction: ReaderArticleDirection, opening: Bool, in scope: ReaderScope,
                       search: String, order: ReaderArticleOrder, library: ReaderLibrary) -> Bool {
        let anchor = library.snapshot.articles.first { $0.id == (id ?? hiddenID) }
        guard let adjacent = library.adjacentArticle(direction, from: anchor, in: scope,
                                                     search: search, order: order) else { return false }
        select(adjacent, opening: opening, in: library)
        return true
    }

    mutating func toggleOpen(in library: ReaderLibrary) -> Bool {
        guard let article = article(in: library) else { return false }
        select(article, opening: openID == nil, in: library)
        return true
    }

    mutating func hide(in scope: ReaderScope, library: ReaderLibrary) -> Bool {
        guard let id, library.markReadAndHide(id, in: scope) else { return false }
        self = .init()
        hiddenID = id
        return true
    }
}
