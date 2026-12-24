import FolioCore
import SwiftUI

struct SidebarFeeds {
    struct Group {
        let unread: [Subscription]
        let revealed: [Subscription]
        let countWithoutUnread: Int
    }

    private let subscriptionsByCategory: [String: [Subscription]]
    let unreadCounts: [UUID: Int]
    let savedCount: Int

    init(snapshot: LibrarySnapshot) {
        subscriptionsByCategory = Dictionary(grouping: snapshot.subscriptions, by: \.category)
        unreadCounts = snapshot.articles.reduce(into: [:]) { counts, article in
            if !article.isRead { counts[article.subscriptionID, default: 0] += 1 }
        }
        savedCount = snapshot.articles.count { $0.isSaved }
    }

    func unreadCount(in category: String) -> Int {
        let subscriptionIDs = Set(subscriptionsByCategory[category, default: []].map(\.id))
        return subscriptionIDs.reduce(0) { $0 + unreadCounts[$1, default: 0] }
    }

    func group(_ category: String, showsFeedsWithoutUnread: Bool) -> Group {
        let subscriptions = subscriptionsByCategory[category, default: []]
        var unread: [Subscription] = []
        var revealed: [Subscription] = []
        for subscription in subscriptions {
            if unreadCounts[subscription.id] != nil {
                unread.append(subscription)
            } else if showsFeedsWithoutUnread {
                revealed.append(subscription)
            }
        }
        return Group(unread: unread, revealed: revealed, countWithoutUnread: subscriptions.count - unread.count)
    }

    func destinations(categories: [String]) -> [ReaderScope] {
        var scopes: [ReaderScope] = []
        for category in categories + [""] {
            if !category.isEmpty { scopes.append(.category(category)) }
            scopes += subscriptionsByCategory[category, default: []].map { .subscription($0.id) }
        }
        return scopes
    }

    func adjacentScope(_ direction: ReaderArticleDirection, from scope: ReaderScope, categories: [String]) -> ReaderScope? {
        let scopes = destinations(categories: categories)
        guard let index = scopes.firstIndex(of: scope) else {
            return direction == .next ? scopes.first : scopes.last
        }
        let neighbor = direction == .next ? index + 1 : index - 1
        return scopes.indices.contains(neighbor) ? scopes[neighbor] : nil
    }
}

struct LibrarySidebar: View {
    @Environment(\.colorScheme) private var colorScheme
    let library: ReaderLibrary
    let scope: ReaderScope
    var webURL: URL = SharedLibraryPreferences.localEndpoint
    let select: (ReaderScope) -> Void
    let add: () -> Void
    let refresh: () -> Void
    let editCategory: (Subscription) -> Void
    let removeFeed: (Subscription) -> Void
    let removeSamples: () -> Void
    let editFolder: (FolderNameAction) -> Void
    let deleteFolder: (String) -> Void
    @Binding var collapsedCategories: Set<String>
    @Binding var categoriesShowingFeedsWithoutUnread: Set<String>

    private var palette: FolioPalette { FolioPalette(colorScheme) }
    private var sources: [Subscription] { library.snapshot.subscriptions }
    private var hasLiveFeeds: Bool { sources.contains { $0.url != nil } }

    var body: some View {
        let feeds = SidebarFeeds(snapshot: library.snapshot)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FolioMarkLink(url: webURL)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Folio")
                        .font(.system(size: 24, weight: .semibold, design: .serif))
                        .tracking(-0.6)
                        .foregroundStyle(palette.ink)
                    Text("RSS リーダー")
                        .font(.system(size: 10, weight: .medium))
                        .tracking(0.5)
                        .foregroundStyle(palette.muted)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 47)
            .padding(.bottom, 23)

            Button(action: add) {
                Label("フィードを追加", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.buttonText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 37)
            }
            .buttonStyle(FolioHoverStyle(fill: palette.buttonFill, hover: palette.buttonFill.opacity(0.88), radius: 8))
            .accessibilityIdentifier("add-feed")
            .help("フィードを追加（⌘N）")
            .padding(.horizontal, 15)
            .padding(.bottom, 24)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    sectionTitle("ライブラリ")
                    libraryRow("すべての記事", icon: "square.stack", destination: .all)
                    libraryRow("今日の記事", icon: "calendar", destination: .today)
                    libraryRow("未読", icon: "circle", destination: .unread, count: feeds.unreadCounts.values.reduce(0, +))
                    libraryRow("保存済み", icon: "bookmark", destination: .saved, count: feeds.savedCount)

                    HStack(alignment: .top) {
                        sectionTitle("購読フィード")
                        Spacer(minLength: 0)
                        Button { editFolder(.create) } label: {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.muted)
                                .frame(width: 24, height: 18)
                        }
                        .buttonStyle(FolioHoverStyle(fill: .clear, hover: palette.selected))
                        .accessibilityLabel("フォルダを追加")
                        .accessibilityIdentifier("add-folder")
                        .help("フォルダを追加")
                    }
                    .padding(.top, 21)
                    ForEach(library.categories, id: \.self) { category in
                        categoryRow(category, unreadCount: feeds.unreadCount(in: category))
                        if !collapsedCategories.contains(category) {
                            feedRows(feeds, in: category)
                        }
                    }
                    feedRows(feeds, in: "")
                }
                .padding(.horizontal, 11)
                .padding(.bottom, 14)
            }
            footer
        }
        .background(palette.sidebar)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.65)
            .foregroundStyle(palette.faint)
            .padding(.leading, 9)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func libraryRow(_ title: String, icon: String, destination: ReaderScope, count: Int? = nil) -> some View {
        sidebarButton(destination: destination) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 19)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12, weight: scope == destination ? .semibold : .medium))
                Spacer(minLength: 3)
                if let count { countLabel(count, kind: title, prominent: true) }
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
        }
    }

    private func categoryRow(_ category: String, unreadCount: Int) -> some View {
        let expanded = !collapsedCategories.contains(category)
        return HStack(spacing: 1) {
            Button {
                toggleCategory(category)
            } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .frame(width: 18, height: 28)
            }
            .buttonStyle(FolioHoverStyle(fill: .clear, hover: palette.selected))
            .accessibilityLabel(expanded ? "\(category)を折りたたむ" : "\(category)を展開")

            sidebarButton(destination: .category(category), onSelect: { toggleCategory(category) }) {
                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .accessibilityHidden(true)
                    Text(category).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if unreadCount > 0 { countLabel(unreadCount) }
                }
                .padding(.horizontal, 5)
                .padding(.trailing, 3)
                .frame(height: 29)
            }
        }
        .contextMenu {
            Button("フォルダ名を変更…") { editFolder(.rename(category)) }
            Button("フォルダを削除…", role: .destructive) { deleteFolder(category) }
        }
    }

    private func toggleCategory(_ category: String) {
        if collapsedCategories.remove(category) == nil {
            collapsedCategories.insert(category)
        }
    }

    @ViewBuilder
    private func feedRows(_ feeds: SidebarFeeds, in category: String) -> some View {
        let indented = !category.isEmpty
        let expanded = categoriesShowingFeedsWithoutUnread.contains(category)
        let group = feeds.group(category, showsFeedsWithoutUnread: expanded)

        ForEach(group.unread) { source in
            subscriptionRow(source, unreadCount: feeds.unreadCounts[source.id, default: 0], indented: indented)
        }
        if group.countWithoutUnread > 0 {
            let count = group.countWithoutUnread
            let moreTitle = count == 1 ? "1 more feed" : "\(count.formatted()) more feeds"
            Button {
                if expanded {
                    categoriesShowingFeedsWithoutUnread.remove(category)
                } else {
                    categoriesShowingFeedsWithoutUnread.insert(category)
                }
            } label: {
                Text(expanded ? "Show fewer feeds" : moreTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, indented ? 23 : 8)
                    .frame(height: 30)
            }
            .buttonStyle(FolioHoverStyle(fill: .clear, hover: palette.selected))
        }
        ForEach(group.revealed) { source in
            subscriptionRow(source, unreadCount: 0, indented: indented)
        }
    }

    private func subscriptionRow(_ source: Subscription, unreadCount: Int, indented: Bool) -> some View {
        sidebarButton(destination: .subscription(source.id)) {
            HStack(spacing: 8) {
                SubscriptionIcon(subscription: source)
                Text(source.title)
                    .font(.system(size: 11, weight: scope == .subscription(source.id) ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if unreadCount > 0 { countLabel(unreadCount) }
            }
            .padding(.horizontal, 8)
            .padding(.leading, indented ? 15 : 0)
            .frame(height: 30)
        }
        .help(source.title)
        .contextMenu {
            Button("フィードを移動…") { editCategory(source) }
            Button("購読を解除…", role: .destructive) { removeFeed(source) }
        }
    }

    private func sidebarButton<Content: View>(
        destination: ReaderScope, onSelect: (() -> Void)? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        let active = scope == destination
        return Button {
            select(destination)
            onSelect?()
        } label: {
            content().foregroundStyle(active ? palette.accent : palette.ink)
        }
        .buttonStyle(FolioHoverStyle(fill: active ? palette.accentSoft : .clear, hover: palette.selected))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func countLabel(_ count: Int, kind: String = "未読", prominent: Bool = false) -> some View {
        Text(count.formatted())
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(prominent ? palette.accent : palette.faint)
            .padding(.horizontal, prominent ? 6 : 1)
            .padding(.vertical, 2)
            .background(prominent ? palette.accentSoft : .clear, in: Capsule())
            .accessibilityLabel("\(kind) \(count) 件")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true)

            if let message = library.persistenceError ?? library.errorMessage {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.feedColors(.rose).foreground)
                    .lineLimit(3)
                    .help(message)
            }

            HStack(spacing: 5) {
                if library.isRefreshing {
                    ProgressView().controlSize(.mini).frame(width: 26)
                    Text("更新中…").font(.system(size: 10)).foregroundStyle(palette.muted)
                } else {
                    Button(action: refresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.muted)
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(FolioHoverStyle(fill: .clear, hover: palette.selected))
                    .disabled(!hasLiveFeeds)
                    .accessibilityLabel("フィードを更新")
                    .help("フィードを更新（⌘R）")

                    if let lastRefresh = library.snapshot.lastRefresh {
                        Text("更新 \(lastRefresh.formatted(.dateTime.hour().minute()))")
                            .font(.system(size: 10)).foregroundStyle(palette.muted).lineLimit(1)
                    } else if !hasLiveFeeds && !sources.isEmpty {
                        Text("サンプルライブラリ")
                            .font(.system(size: 10)).foregroundStyle(palette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if sources.contains(where: { $0.url == nil }) {
                    Menu {
                        Button("サンプルフィードを削除…", role: .destructive, action: removeSamples)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.muted)
                            .frame(width: 22, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("ライブラリのオプション")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

private struct FolioMarkLink: View {
    let url: URL
    @State private var isHovering = false

    var body: some View {
        Link(destination: url) {
            FolioMark()
                .opacity(isHovering ? 0.85 : 1)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Web 版を開く（\(url.absoluteString)）")
        .accessibilityLabel("Web 版を開く")
        .accessibilityIdentifier("open-web-app")
    }
}

struct SubscriptionIcon: View {
    let subscription: Subscription
    var client: FaviconClient = .shared
    var size: CGFloat = 19
    @State private var loaded: (page: URL, image: CGImage)?

    var body: some View {
        let page = FaviconClient.page(for: subscription)
        Group {
            if let loaded, loaded.page == page {
                Image(decorative: loaded.image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size - 3, height: size - 3)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .frame(width: size, height: size)
            } else {
                FeedMark(subscription: subscription, size: size)
            }
        }
        .accessibilityHidden(true)
        .task(id: page) {
            guard let page else { return }
            let icon = await client.icon(for: page)
            guard !Task.isCancelled else { return }
            loaded = icon.map { (page, $0) }
        }
    }
}

struct FolioHoverStyle: ButtonStyle {
    var fill: Color
    var hover: Color
    var radius: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        HoverSurface(configuration: configuration, fill: fill, hover: hover, radius: radius)
    }

    private struct HoverSurface: View {
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        let configuration: Configuration
        let fill: Color
        let hover: Color
        let radius: CGFloat

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(hovering && isEnabled ? hover : fill, in: RoundedRectangle(cornerRadius: radius))
                .opacity(configuration.isPressed ? 0.75 : isEnabled ? 1 : 0.42)
                .onHover { hovering = $0 }
        }
    }
}
