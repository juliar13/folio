import FolioCore
import SwiftUI
import UniformTypeIdentifiers

struct ReaderWindow: View {
    private enum Removal {
        case feed(Subscription)
        case samples

        var title: String {
            switch self {
            case .feed(let source): "「\(source.title)」の購読を解除しますか？"
            case .samples: "サンプルフィードを削除しますか？"
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @FocusState private var searchFocused: Bool
    let library: ReaderLibrary
    @Bindable var navigation: ReaderNavigation
    let shortcuts: ReaderShortcuts
    @State private var scope: ReaderScope = .all
    @State private var query = ""
    @State private var sortOrder: ReaderArticleOrder = .newest
    @State private var selectedID: String?
    @State private var openedInUnread: Set<String> = []
    @State private var removal: Removal?
    @State private var opmlMessage: (title: String, detail: String)?

    init(library: ReaderLibrary, navigation: ReaderNavigation, shortcuts: ReaderShortcuts) {
        self.library = library
        self.navigation = navigation
        self.shortcuts = shortcuts
        // The bundled preview starts open without marking any real article as read.
        let hasSubscriptions = library.snapshot.subscriptions.contains { $0.url != nil }
        let sample = hasSubscriptions ? nil : library.snapshot.articles.first { $0.localImage == "forest-valley.jpg" }
        _selectedID = State(initialValue: sample?.id)
    }

    private var sourceByID: [UUID: Subscription] {
        Dictionary(library.snapshot.subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var selectedArticle: Article? {
        library.snapshot.articles.first { $0.id == selectedID }
    }

    private var scopeTitle: String {
        switch scope {
        case .all: "すべての記事"
        case .unread: "未読"
        case .saved: "保存済み"
        case .subscription(let id): sourceByID[id]?.title ?? "フィード"
        case .category(let name): name
        }
    }

    var body: some View {
        let palette = FolioPalette(colorScheme)
        GeometryReader { geometry in
            let sidebarWidth = min(234, max(194, geometry.size.width * 0.175))
            let listWidth = min(390, max(292, geometry.size.width * 0.28))
            HStack(spacing: 0) {
                LibrarySidebar(
                    library: library, scope: scope, select: selectScope,
                    add: { navigation.dialog = .add },
                    refresh: { Task { await library.refresh() } },
                    editCategory: { navigation.dialog = .category($0) },
                    removeFeed: { removal = .feed($0) },
                    removeSamples: { removal = .samples }
                )
                .frame(width: sidebarWidth)
                paneDivider(palette)
                ArticleListPane(
                    title: scopeTitle, scope: scope, articles: library.articles(in: scope, search: query, order: sortOrder),
                    sources: sourceByID, selectedID: selectedID, searchRequest: navigation.searchRequest,
                    query: $query, sortOrder: $sortOrder, searchFocused: $searchFocused,
                    select: open, toggleRead: toggleRead, toggleSaved: { library.toggleSaved($0.id) },
                    markAllRead: { library.markAllRead(in: scope) },
                    editCategory: { navigation.dialog = .category($0) },
                    removeFeed: { removal = .feed($0) }
                )
                .frame(width: listWidth)
                paneDivider(palette)
                ArticleReaderView(
                    article: selectedArticle,
                    subscription: selectedArticle.flatMap { sourceByID[$0.subscriptionID] },
                    summaries: library.articleSummaries,
                    onToggleRead: { if let selectedArticle { toggleRead(selectedArticle) } },
                    onToggleSaved: { if let selectedArticle { library.toggleSaved(selectedArticle.id) } }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.paper)
            }
        }
        .background(palette.paper)
        .background { ReaderShortcutMonitor(handle: handleShortcut).accessibilityHidden(true) }
        .task {
            library.startArticleSummaries()
            await refreshWhileOpen()
        }
        .fileImporter(
            isPresented: $navigation.isImportingOPML,
            allowedContentTypes: [OPMLFile.contentType, UTType(filenameExtension: "opml") ?? .xml, .xml],
            onCompletion: importOPML
        )
        .fileExporter(
            isPresented: $navigation.isExportingOPML,
            document: navigation.opmlExport,
            contentType: OPMLFile.contentType,
            defaultFilename: "Folio.opml"
        ) { result in
            navigation.opmlExport = nil
            if case .failure(let error) = result {
                opmlMessage = ("OPML の書き出し", error.localizedDescription)
            }
        }
        .sheet(item: $navigation.dialog) { dialog in
            switch dialog {
            case .add:
                AddSubscriptionSheet(library: library) { subscription in
                    query = ""
                    selectScope(.subscription(subscription.id))
                }
            case .category(let subscription):
                CategorySheet(subscription: subscription, categories: library.categories) { category in
                    library.setCategory(category, for: subscription.id)
                    if case .category = scope { selectScope(.subscription(subscription.id)) }
                }
            }
        }
        .alert(removal?.title ?? "購読を解除", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { item in
            Button("削除", role: .destructive) { remove(item) }
            Button("キャンセル", role: .cancel) { }
        } message: { _ in
            Text("このフィードの記事と、その既読・保存状態も削除されます。")
        }
        .alert(opmlMessage?.title ?? "OPML", isPresented: Binding(
            get: { opmlMessage != nil }, set: { if !$0 { opmlMessage = nil } }
        ), presenting: opmlMessage) { _ in
            Button("OK", role: .cancel) { }
        } message: { message in
            Text(message.detail)
        }
    }

    private func importOPML(_ selection: Result<URL, any Error>) {
        do {
            let url = try selection.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let result = try library.importOPML(Data(contentsOf: url))
            opmlMessage = ("OPML の読み込み", "\(result.added) 件を登録しました。スキップ \(result.skipped) 件。")
            if result.added > 0 { Task { await library.refresh() } }
        } catch {
            opmlMessage = ("OPML の読み込み", error.localizedDescription)
        }
    }

    private func paneDivider(_ palette: FolioPalette) -> some View {
        Rectangle().fill(palette.line).frame(width: 1).accessibilityHidden(true)
    }

    private func selectScope(_ destination: ReaderScope) {
        searchFocused = false
        guard scope != destination else { return }
        scope = destination
        openedInUnread.removeAll()
        if !library.articles(in: destination, search: query).contains(where: { $0.id == selectedID }) {
            selectedID = nil
        }
    }

    private func open(_ article: Article) {
        searchFocused = false
        selectedID = article.id
        if scope == .unread { openedInUnread.insert(article.id) }
        library.markRead(article.id)
    }

    private func handleShortcut(_ key: String) -> Bool {
        guard !searchFocused, navigation.dialog == nil, removal == nil, opmlMessage == nil,
              !navigation.isImportingOPML, !navigation.isExportingOPML,
              let action = shortcuts.action(forKey: key) else { return false }

        switch action {
        case .nextArticle, .previousArticle:
            let direction: ReaderArticleDirection = action == .nextArticle ? .next : .previous
            guard let article = library.adjacentArticle(direction, from: selectedArticle, in: scope,
                                                        search: query, order: sortOrder,
                                                        includingRead: openedInUnread) else { return false }
            open(article)
        case .openOriginal:
            guard let url = selectedArticle?.websiteURL else { return false }
            openURL(url)
        case .toggleRead:
            guard let selectedArticle else { return false }
            toggleRead(selectedArticle)
        case .toggleSaved:
            guard let selectedArticle else { return false }
            library.toggleSaved(selectedArticle.id)
        case .refresh:
            guard !library.isRefreshing, library.snapshot.subscriptions.contains(where: { $0.url != nil }) else { return false }
            Task { await library.refresh() }
        }
        return true
    }

    private func toggleRead(_ article: Article) {
        library.markRead(article.id, read: !article.isRead)
    }

    private func refreshWhileOpen() async {
        let interval = 15 * 60.0
        if library.snapshot.lastRefresh.map({ Date.now.timeIntervalSince($0) >= interval }) ?? true {
            await library.refresh()
        }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(interval))
                await library.refresh()
            } catch {
                return
            }
        }
    }

    private func remove(_ removal: Removal) {
        switch removal {
        case .feed(let source):
            library.unsubscribe(source.id)
        case .samples:
            library.removeSampleSubscriptions()
        }
        switch scope {
        case .subscription(let id) where sourceByID[id] == nil: selectScope(.all)
        case .category(let name) where !library.categories.contains(name): selectScope(.all)
        default: break
        }
        if selectedArticle == nil { selectedID = nil }
    }
}
