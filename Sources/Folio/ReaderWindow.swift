import FolioCore
import SwiftUI
import UniformTypeIdentifiers

struct ReaderWindow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.openSettings) private var openSettings
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var searchFocused: Bool
    let library: ReaderLibrary
    @Bindable var navigation: ReaderNavigation
    let shortcuts: ReaderShortcuts
    @Binding var showsSidebar: Bool
    let webURL: URL
    @AppStorage("ReaderSidebarWidth") private var preferredSidebarWidth: Double?
    @AppStorage("ReaderArticleListWidth") private var preferredListWidth: Double?
    @State private var paneDrag: (divider: ReaderPaneWidths.Divider, translation: CGFloat)?
    @State private var scope: ReaderScope = .all
    @State private var query = ""
    @State private var sortOrder: ReaderArticleOrder = .newest
    @State private var selection: ReaderArticleSelection
    @State private var collapsedCategories: Set<String> = []
    @State private var categoriesShowingFeedsWithoutUnread: Set<String> = []
    @State private var removal: LibraryRemoval?
    @State private var opmlMessage: (title: String, detail: String)?
    @State private var markAllReadRequest: (scope: ReaderScope, title: String)?
    @State private var toast: ReaderToast?

    init(
        library: ReaderLibrary, navigation: ReaderNavigation, shortcuts: ReaderShortcuts,
        showsSidebar: Binding<Bool>, webURL: URL = SharedLibraryPreferences.localEndpoint
    ) {
        self.library = library
        self.navigation = navigation
        self.shortcuts = shortcuts
        _showsSidebar = showsSidebar
        self.webURL = webURL
        // The bundled preview starts open without marking any real article as read.
        let hasSubscriptions = library.snapshot.subscriptions.contains { $0.url != nil }
        let sample = hasSubscriptions ? nil : library.snapshot.articles.first {
            !$0.isRead && $0.localImage == "forest-valley.jpg"
        }
        _selection = State(initialValue: .init(openID: sample?.id))
    }

    private var sourceByID: [UUID: Subscription] {
        Dictionary(library.snapshot.subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var selectedArticle: Article? {
        selection.article(in: library)
    }

    private var listedArticles: [Article] {
        library.articles(in: scope, search: query, order: sortOrder)
    }

    private var canMarkListRead: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && listedArticles.contains { !$0.isRead }
    }

    private var acceptsShortcuts: Bool {
        !searchFocused && acceptsHistoryNavigation
    }

    private var acceptsHistoryNavigation: Bool {
        library.canBrowse && navigation.dialog == nil && removal == nil && opmlMessage == nil
            && markAllReadRequest == nil
            && !navigation.isImportingOPML && !navigation.isExportingOPML
    }

    private var scopeTitle: String {
        switch scope {
        case .all: "すべての記事"
        case .today: "今日の記事"
        case .unread: "未読"
        case .saved: "保存済み"
        case .subscription(let id): sourceByID[id]?.title ?? "フィード"
        case .category(let name): name
        }
    }

    var body: some View {
        let palette = FolioPalette(colorScheme)
        Group {
            if library.canBrowse { panes(palette) }
            else { sharedConnectionView }
        }
        .background(palette.paper)
        .background {
            ReaderShortcutMonitor(shortcuts: shortcuts, isEnabled: acceptsShortcuts,
                                  handle: handleShortcut, handleHistory: navigateHistory)
                .accessibilityHidden(true)
        }
        .task {
            library.startArticleSummaries()
            if library.sharedConnection == nil { await refreshWhileOpen() }
            else { await pollSharedLibrary() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await library.syncSharedLibrary() } }
        }
        .onChange(of: library.snapshot.subscriptions.map(\.id)) { _, _ in keepScopeAvailable() }
        .onChange(of: library.snapshot.folders) { _, _ in keepScopeAvailable() }
        .onChange(of: library.canBrowse) { _, canBrowse in
            guard !canBrowse else { return }
            navigation.dialog = nil
            navigation.isImportingOPML = false
            navigation.isExportingOPML = false
            navigation.opmlExport = nil
            removal = nil
            opmlMessage = nil
            markAllReadRequest = nil
            toast = nil
            selection.clear()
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
                    navigate(to: .subscription(subscription.id))
                }
            case .category(let subscription):
                SubscriptionFolderSheet(subscription: subscription, library: library, onSave: setCategory(_:for:))
            case .folder(let action):
                FolderNameSheet(action: action, library: library, onRename: renameFolderSelection(_:to:))
            case .directory(let mode):
                FeedDirectoryView(mode: mode, library: library, select: navigate(to:),
                                  editCategory: setCategory(_:for:), renameFolder: renameFolderSelection(_:to:),
                                  remove: remove)
            case .shortcutHelp:
                ShortcutHelpView(shortcuts: shortcuts)
            }
        }
        .libraryRemovalAlert($removal, perform: remove)
        .alert(opmlMessage?.title ?? "OPML", isPresented: Binding(
            get: { opmlMessage != nil }, set: { if !$0 { opmlMessage = nil } }
        ), presenting: opmlMessage) { _ in
            Button("OK", role: .cancel) { }
        } message: { message in
            Text(message.detail)
        }
    }

    @ViewBuilder
    private var sharedConnectionView: some View {
        if case .unavailable(let message) = library.sharedConnection {
            ContentUnavailableView {
                Label(message, systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                if message == SharedLibraryError.unavailable.errorDescription {
                    Text("Mac のサーバーの起動と LAN の接続を確認してください。")
                }
            } actions: {
                Button("再接続") { Task { await library.syncSharedLibrary() } }
                Button("接続設定") { openSettings() }
            }
        } else {
            ProgressView("共通サーバーに接続中…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func pollSharedLibrary() async {
        while !Task.isCancelled {
            await library.syncSharedLibrary()
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
        }
    }

    private func panes(_ palette: FolioPalette) -> some View {
        GeometryReader { geometry in
            let baseWidths = ReaderPaneWidths(
                windowWidth: geometry.size.width, showsSidebar: showsSidebar,
                preferredSidebar: preferredSidebarWidth.map { CGFloat($0) },
                preferredList: preferredListWidth.map { CGFloat($0) }
            )
            let widths = paneDrag.map { baseWidths.resized($0.divider, by: $0.translation) } ?? baseWidths
            HStack(spacing: 0) {
                if showsSidebar {
                    LibrarySidebar(
                        library: library, scope: scope, webURL: webURL, select: selectScope,
                        add: { navigation.dialog = .add },
                        refresh: { _ = refreshFeeds() },
                        editCategory: { navigation.dialog = .category($0) },
                        removeFeed: { removal = .feed($0) },
                        removeSamples: { removal = .samples },
                        editFolder: { navigation.dialog = .folder($0) },
                        deleteFolder: { removal = .folder($0) },
                        collapsedCategories: $collapsedCategories,
                        categoriesShowingFeedsWithoutUnread: $categoriesShowingFeedsWithoutUnread
                    )
                    .frame(width: widths.sidebar)
                    paneDivider(.sidebar, widths: baseWidths, palette: palette)
                }
                ArticleListPane(
                    title: scopeTitle, scope: scope, articles: listedArticles,
                    sources: sourceByID, selectedID: selection.id, searchRequest: navigation.searchRequest,
                    ignoreUpdatedArticles: library.snapshot.ignoreUpdatedArticles,
                    query: $query, sortOrder: $sortOrder, searchFocused: $searchFocused,
                    select: open, toggleRead: toggleRead, toggleSaved: { library.toggleSaved($0.id) },
                    requestMarkAllRead: { _ = requestMarkAllRead() },
                    editCategory: { navigation.dialog = .category($0) },
                    removeFeed: { removal = .feed($0) }
                )
                .alert("すべて既読にしますか？", isPresented: Binding(
                    get: { markAllReadRequest != nil }, set: { if !$0 { markAllReadRequest = nil } }
                ), presenting: markAllReadRequest) { request in
                    Button("すべて既読にする", role: .destructive) { library.markAllRead(in: request.scope) }
                    Button("キャンセル", role: .cancel) { }
                } message: { request in
                    Text("「\(request.title)」の未読記事をすべて既読にします。")
                }
                .frame(width: widths.list)
                paneDivider(.list, widths: baseWidths, palette: palette)
                let readerArticle = selection.openID == nil ? nil : selectedArticle
                ArticleReaderView(
                    article: readerArticle,
                    subscription: readerArticle.flatMap { sourceByID[$0.subscriptionID] },
                    summaries: library.articleSummaries,
                    onGoBack: historyAction(.back),
                    onGoForward: historyAction(.forward),
                    onToggleRead: { if let readerArticle { toggleRead(readerArticle) } },
                    onToggleSaved: { if let readerArticle { library.toggleSaved(readerArticle.id) } }
                )
                .frame(width: widths.reader)
                .frame(maxHeight: .infinity)
                .background(palette.paper)
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    ReaderToastView(message: toast.message, palette: palette)
                        .padding(.bottom, 24)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .task(id: toast?.id) {
                guard let id = toast?.id else { return }
                do {
                    try await Task.sleep(for: .milliseconds(2200))
                    if toast?.id == id { dismissToast() }
                } catch { }
            }
        }
    }

    private func importOPML(_ selection: Result<URL, any Error>) {
        Task {
            do {
                let url = try selection.get()
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                let folderCount = library.snapshot.folders.count
                let result = try await library.importOPMLIntoLibrary(Data(contentsOf: url))
                let foldersAdded = library.snapshot.folders.count - folderCount
                let folderMessage = foldersAdded > 0 ? "フォルダを \(foldersAdded) 件追加しました。" : ""
                opmlMessage = ("OPML の読み込み", "フィードを \(result.added) 件登録しました。スキップ \(result.skipped) 件。\(folderMessage)")
                if result.added > 0 { await library.refresh() }
            } catch {
                if library.canBrowse { opmlMessage = ("OPML の読み込み", error.localizedDescription) }
            }
        }
    }

    private func paneDivider(_ divider: ReaderPaneWidths.Divider, widths: ReaderPaneWidths, palette: FolioPalette) -> some View {
        let sidebarDivider = divider == .sidebar
        return ReaderPaneDivider(
            label: sidebarDivider ? "サイドバーの幅" : "記事一覧の幅", line: palette.line,
            left: sidebarDivider ? palette.sidebar : palette.list, right: sidebarDivider ? palette.list : palette.paper
        ) { translation, finished in
            if finished {
                paneDrag = nil
                let resized = widths.resized(divider, by: translation)
                if resized.sidebar != widths.sidebar { preferredSidebarWidth = Double(resized.sidebar) }
                if resized.list != widths.list { preferredListWidth = Double(resized.list) }
            } else {
                paneDrag = (divider, translation)
            }
        }
    }

    private func selectScope(_ destination: ReaderScope) {
        searchFocused = false
        guard scope != destination else { return }
        markAllReadRequest = nil
        dismissToast()
        scope = destination
        if !listedArticles.contains(where: { $0.id == selection.id }) {
            selection.clear()
        }
    }

    private func navigate(to destination: ReaderScope) {
        query = ""
        if case .subscription(let id) = destination, let source = sourceByID[id] {
            collapsedCategories.remove(source.category)
            if library.unreadCount(in: destination) == 0 {
                categoriesShowingFeedsWithoutUnread.insert(source.category)
            }
        }
        selectScope(destination)
    }

    private func open(_ article: Article) {
        searchFocused = false
        dismissToast()
        selection.select(article, opening: true, in: library)
    }

    private func historyAction(_ direction: ReaderHistoryDirection) -> (() -> Void)? {
        guard selection.canNavigateHistory(direction, in: library) else { return nil }
        return { _ = navigateHistory(direction) }
    }

    private func navigateHistory(_ direction: ReaderHistoryDirection) -> Bool {
        guard acceptsHistoryNavigation, selection.navigateHistory(direction, in: library) else { return false }
        searchFocused = false
        dismissToast()
        return true
    }

    private func handleShortcut(_ action: ReaderShortcut) -> Bool {
        guard acceptsShortcuts else { return false }
        switch action {
        case .goTo: navigation.dialog = .directory(.jump)
        case .goToday: navigate(to: .today)
        case .goAll: navigate(to: .all)
        case .goSaved: navigate(to: .saved)
        case .goIndex: navigation.dialog = .directory(.index)
        case .organizeFeeds: navigation.dialog = .directory(.organize)
        case .openSettings: openSettings()
        case .nextFeed, .previousFeed:
            let direction: ReaderArticleDirection = action == .nextFeed ? .next : .previous
            let feeds = SidebarFeeds(snapshot: library.snapshot)
            guard let destination = feeds.adjacentScope(direction, from: scope, categories: library.categories) else { return false }
            navigate(to: destination)
        case .refresh: return refreshFeeds()
        case .toggleSidebar: showsSidebar.toggle()
        case .nextArticle, .previousArticle, .selectNextArticle, .selectPreviousArticle:
            let direction: ReaderArticleDirection = action == .nextArticle || action == .selectNextArticle ? .next : .previous
            let opening = action == .nextArticle || action == .previousArticle
            switch selection.moveOutcome(direction, opening: opening, in: scope, search: query, order: sortOrder, library: library) {
            case .moved:
                dismissToast()
                return true
            case .reachedEnd where scope.isSubscriptionFeed:
                showToast("最後の記事です")
                return true
            case .reachedEnd, .none:
                return false
            }
        case .markAllRead: return requestMarkAllRead()
        case .toggleArticle: return selection.toggleOpen(in: library)
        case .openOriginal:
            guard let url = selectedArticle?.websiteURL else { return false }
            openURL(url)
        case .toggleRead:
            guard let selectedArticle else { return false }
            toggleRead(selectedArticle)
        case .markReadAndHide:
            guard selection.hide(in: scope, library: library) else { return false }
            dismissToast()
        case .toggleSaved:
            guard let selectedArticle else { return false }
            library.toggleSaved(selectedArticle.id)
        case .showHelp: navigation.dialog = .shortcutHelp
        }
        return true
    }

    private func requestMarkAllRead() -> Bool {
        guard acceptsHistoryNavigation, canMarkListRead else { return false }
        markAllReadRequest = (scope, scopeTitle)
        return true
    }

    private func toggleRead(_ article: Article) {
        library.markRead(article.id, read: !article.isRead)
    }

    private func refreshFeeds() -> Bool {
        guard !library.isRefreshing, library.snapshot.subscriptions.contains(where: { $0.url != nil }) else { return false }
        Task { await library.refresh() }
        return true
    }

    private func setCategory(_ category: String, for subscription: Subscription) async throws {
        try await library.moveSubscription(subscription.id, to: category)
        if case .category = scope { navigate(to: .subscription(subscription.id)) }
    }

    private func renameFolderSelection(_ folder: String, to name: String) {
        if collapsedCategories.remove(folder) != nil { collapsedCategories.insert(name) }
        if categoriesShowingFeedsWithoutUnread.remove(folder) != nil { categoriesShowingFeedsWithoutUnread.insert(name) }
        if scope == .category(folder) { selectScope(.category(name)) }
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

    private func remove(_ removal: LibraryRemoval) {
        Task { await removeFromLibrary(removal) }
    }

    private func removeFromLibrary(_ removal: LibraryRemoval) async {
        do {
            switch removal {
            case .feed(let source):
                try await library.unsubscribeFromLibrary(source.id)
            case .folder(let name):
                try await library.deleteFolderOnLibrary(name)
                collapsedCategories.remove(name)
                categoriesShowingFeedsWithoutUnread.remove(name)
            case .samples:
                library.removeSampleSubscriptions()
            }
        } catch {
            if library.canBrowse { library.errorMessage = error.localizedDescription }
            return
        }
        keepScopeAvailable()
        if selectedArticle == nil { selection.clear() }
    }

    private func keepScopeAvailable() {
        guard library.canBrowse else { return }
        switch scope {
        case .subscription(let id) where sourceByID[id] == nil: selectScope(.all)
        case .category(let name) where !library.categories.contains(name): selectScope(.all)
        default: break
        }
    }

    private func showToast(_ message: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            toast = ReaderToast(message: message)
        }
    }

    private func dismissToast() {
        guard toast != nil else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            toast = nil
        }
    }
}

private struct ReaderToast: Equatable {
    let id = UUID()
    let message: String
}

private struct ReaderToastView: View {
    let message: String
    let palette: FolioPalette

    var body: some View {
        Text(message)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.paper)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(palette.ink.opacity(0.92), in: Capsule())
            .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.16), radius: 10, y: 4)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(message)
            .accessibilityIdentifier("reader.toast")
    }
}
