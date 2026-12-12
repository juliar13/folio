import AppKit
import FolioCore
import SwiftUI

struct ArticleListPane: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let scope: ReaderScope
    let articles: [Article]
    let sources: [UUID: Subscription]
    let selectedID: String?
    let searchRequest: Int
    var ignoreUpdatedArticles = false
    @Binding var query: String
    @Binding var sortOrder: ReaderArticleOrder
    @FocusState.Binding var searchFocused: Bool
    let select: (Article) -> Void
    let toggleRead: (Article) -> Void
    let toggleSaved: (Article) -> Void
    let requestMarkAllRead: () -> Void
    let editCategory: (Subscription) -> Void
    let removeFeed: (Subscription) -> Void

    private var palette: FolioPalette { FolioPalette(colorScheme) }
    private var hasSearch: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(palette.line).frame(height: 1).accessibilityHidden(true)
            if articles.isEmpty {
                emptyState
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(articles) { article in
                                ArticleListRow(
                                    article: article, source: sources[article.subscriptionID],
                                    selected: selectedID == article.id, ignoreUpdatedArticles: ignoreUpdatedArticles
                                ) {
                                    select(article)
                                }
                                .contextMenu {
                                    Button(article.isRead ? "未読にする" : "既読にする") { toggleRead(article) }
                                    Button(article.isSaved ? "保存を解除" : "あとで読む") { toggleSaved(article) }
                                }
                                .id(article.id)
                                if selectedID != article.id {
                                    Rectangle().fill(palette.line.opacity(0.8))
                                        .frame(height: 1).padding(.horizontal, 12).accessibilityHidden(true)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                    }
                    .onChange(of: selectedID) { _, id in
                        guard let id, articles.contains(where: { $0.id == id }) else { return }
                        scroll.scrollTo(id)
                    }
                }
                .id(scope)
            }
        }
        .frame(maxHeight: .infinity)
        .background(palette.list)
        .onChange(of: searchRequest) { _, _ in searchFocused = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .help(title)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.muted)
                    .accessibilityHidden(true)
                TextField("記事を検索", text: $query, prompt: Text("記事を検索").foregroundStyle(palette.faint))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink)
                    .focused($searchFocused)
                    .accessibilityIdentifier("article-search")
                    .onSubmit { searchFocused = false }
                    .onExitCommand {
                        if query.isEmpty { searchFocused = false } else { query = "" }
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(palette.faint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("検索をクリア")
                } else {
                    Text("⌘F")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 33)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocused ? palette.accent : palette.line))

            ViewThatFits(in: .horizontal) {
                HStack {
                    articleCountAndMarkAllRead
                    Spacer(minLength: 5)
                    sortMenu
                }
                VStack(alignment: .leading, spacing: 7) {
                    articleCountAndMarkAllRead
                    sortMenu.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 31)
        .padding(.bottom, 12)
    }

    private var articleCountAndMarkAllRead: some View {
        HStack(spacing: 8) {
            Text(hasSearch ? "検索結果 \(articles.count) 件" : "\(articles.count) 件の記事")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
            markAllReadButton
        }
    }

    private var markAllReadButton: some View {
        Button(action: requestMarkAllRead) {
            Label("すべて既読にする", systemImage: "checkmark")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .help("この一覧をすべて既読にする")
        .disabled(hasSearch || !articles.contains(where: { !$0.isRead }))
    }

    private var sortMenu: some View {
        Menu {
            Picker("並び順", selection: $sortOrder) {
                ForEach(ReaderArticleOrder.allCases, id: \.self) { order in Text(order.label).tag(order) }
            }
            if case .subscription(let id) = scope, let source = sources[id] {
                Divider()
                Button("カテゴリを編集…") { editCategory(source) }
                Button("購読を解除…", role: .destructive) { removeFeed(source) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: sortOrder == .newest ? "arrow.down" : "arrow.up")
                    .font(.system(size: 9, weight: .semibold))
                Text(sortOrder.label).font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(palette.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("記事の並び順と操作")
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: hasSearch ? "magnifyingglass" : scope == .saved ? "bookmark" : "tray")
                .font(.system(size: 23, weight: .regular))
                .foregroundStyle(palette.accent)
                .frame(width: 47, height: 47)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Text(emptyTitle).font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.ink)
            Text(emptyText).font(.system(size: 12)).foregroundStyle(palette.muted)
                .multilineTextAlignment(.center)
        }
        .padding(19)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        if hasSearch { return "記事が見つかりません" }
        switch scope {
        case .saved: return "保存済みの記事はありません"
        case .all where sources.isEmpty: return "まだ記事がありません"
        default: return "未読の記事はありません"
        }
    }

    private var emptyText: String {
        if hasSearch { return "別のキーワードで検索してください。" }
        switch scope {
        case .saved: return "記事のブックマークから保存できます。"
        case .all where sources.isEmpty: return "フィードを追加して記事を読み始めましょう。"
        default: return "新着記事はここに表示されます。"
        }
    }
}

private extension ReaderArticleOrder {
    var label: String {
        switch self {
        case .newest: "新しい順"
        case .oldest: "古い順"
        }
    }
}

struct ArticleListRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let article: Article
    let source: Subscription?
    let selected: Bool
    var ignoreUpdatedArticles = false
    var faviconClient: FaviconClient = .shared
    let open: () -> Void

    private static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    var body: some View {
        let palette = FolioPalette(colorScheme)
        let detailColor = article.isRead ? palette.readRowDetail : palette.muted
        let readFill = selected ? palette.readRowSelected : palette.readRow
        let unreadFill = selected ? palette.selected : Color.clear

        Button(action: open) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    if let source {
                        SubscriptionIcon(subscription: source, client: faviconClient, size: 17)
                        Text(source.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    if article.isSaved {
                        Image(systemName: "bookmark.fill").font(.system(size: 9)).foregroundStyle(palette.accent)
                            .accessibilityLabel("保存済み")
                    }
                    Text(dateLabel).font(.system(size: 10, weight: .medium)).monospacedDigit()
                }
                .foregroundStyle(detailColor)

                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(article.entry.title)
                            .font(.system(size: 14, weight: article.isRead ? .medium : .semibold))
                            .foregroundStyle(article.isRead ? palette.readRowTitle : palette.ink)
                            .lineLimit(2)
                        if !article.entry.summary.isEmpty {
                            Text(article.entry.summary)
                                .font(.system(size: 11))
                                .foregroundStyle(detailColor)
                                .lineLimit(2)
                                .lineSpacing(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let image = localThumbnail {
                        Image(nsImage: image)
                            .resizable().scaledToFill()
                            .frame(width: 56, height: 40)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityHidden(true)
                    }
                    if !article.isRead {
                        Circle().fill(palette.accent).frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 69, alignment: .topLeading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .overlay(alignment: .leading) {
                if selected {
                    Capsule().fill(palette.accent).frame(width: 2, height: 35)
                        .padding(.leading, 2).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(FolioHoverStyle(
            fill: article.isRead ? readFill : unreadFill,
            hover: article.isRead ? palette.readRowSelected : palette.accentSoft,
            radius: 8
        ))
        .accessibilityValue(article.isRead ? "既読" : "未読")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dateLabel: String {
        let date = article.dateForList(ignoringUpdates: ignoreUpdatedArticles)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今日" }
        if calendar.isDateInYesterday(date) { return "昨日" }
        return Self.shortDate.string(from: date)
    }

    private var localThumbnail: NSImage? {
        guard let name = article.localImage, let url = Bundle.module.url(forResource: name, withExtension: nil) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}
