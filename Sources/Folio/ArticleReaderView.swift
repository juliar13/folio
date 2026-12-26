import AppKit
import FolioCore
import SwiftUI

struct ArticleReaderView: View {
    private static let toolbarHeight: CGFloat = 56

    var article: Article?
    var subscription: Subscription?
    let summaries: ArticleSummaryStore?
    var onGoBack: (() -> Void)?
    var onGoForward: (() -> Void)?
    let onToggleRead: () -> Void
    let onToggleSaved: () -> Void
    var copyText: @MainActor (String) -> Void = Self.copyToPasteboard

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var heldSummary: (articleID: String, points: [String]?)?
    @State private var originalArticleID: Article.ID?

    var body: some View {
        VStack(spacing: 0) {
            if let article {
                readerContent(for: article)
                    .id(article.id)
                    .accessibilityIdentifier("article.reader")
            } else {
                toolbar
                emptyReader
            }
        }
        .background(palette.paper)
        .onChange(of: article?.id) {
            heldSummary = nil
            originalArticleID = nil
        }
    }

    private func readerContent(for article: Article) -> some View {
        let originalURL = originalArticleID == article.id ? article.websiteURL : nil

        return readerScroll(for: article)
            .opacity(originalURL == nil ? 1 : 0)
            .disabled(originalURL != nil)
            .accessibilityHidden(originalURL != nil)
            .overlay {
                if let originalURL {
                    VStack(spacing: 0) {
                        toolbar
                        ReaderOriginalPage(url: originalURL, palette: palette) { originalArticleID = nil }
                            .id(originalURL)
                    }
                }
            }
    }

    @ViewBuilder
    private func readerScroll(for article: Article) -> some View {
        let scroll = ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    articlePage(article)
                        .frame(maxWidth: 660, alignment: .leading)
                        .padding(.horizontal, 38)
                        .padding(.top, 39)
                        .padding(.bottom, 52)
                        .frame(maxWidth: .infinity, alignment: .top)
                } header: {
                    toolbar.background(palette.paper)
                }
            }
        }
        .contentMargins(.top, Self.toolbarHeight, for: .scrollIndicators)
        if #available(macOS 15, *) {
            scroll.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > geometry.contentInsets.top + 24
            } action: { _, isReading in
                // Hold the header layout while someone is reading further down the page.
                heldSummary = isReading ? (article.id, summaries?.points(for: article.id)) : nil
            }
        } else {
            scroll
        }
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            HStack(spacing: 4) {
                historyButton("戻る", symbol: "chevron.left", identifier: "article.historyBack", action: onGoBack)
                historyButton("進む", symbol: "chevron.right", identifier: "article.historyForward", action: onGoForward)
            }

            Text("ライブラリ")
                .foregroundStyle(palette.muted)

            if let subscription {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .accessibilityHidden(true)

                Text(subscription.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .foregroundStyle(palette.ink)
            }

            Spacer(minLength: 12)

            if let article {
                HStack(spacing: 4) {
                    ReaderToolbarButton(
                        symbol: article.isRead ? "checkmark.circle" : "circle",
                        label: article.isRead ? "未読にする" : "既読にする",
                        color: article.isRead ? palette.accent : palette.muted,
                        identifier: "article.toggleRead",
                        action: onToggleRead
                    )
                    ReaderToolbarButton(
                        symbol: article.isSaved ? "bookmark.fill" : "bookmark",
                        label: article.isSaved ? "保存を解除" : "あとで読むに保存",
                        color: article.isSaved ? palette.accent : palette.muted,
                        identifier: "article.toggleSaved",
                        action: onToggleSaved
                    )
                    let link = article.websiteURL
                    ReaderToolbarButton(
                        symbol: "arrow.up.right.square",
                        label: "ブラウザで開く",
                        color: palette.muted,
                        identifier: "article.openWebsite"
                    ) {
                        if let link {
                            openURL(link)
                        }
                    }
                    .disabled(link == nil)
                    .opacity(link == nil ? 0.4 : 1)
                }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 28)
        .frame(height: Self.toolbarHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.line)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func historyButton(_ label: String, symbol: String, identifier: String, action: (() -> Void)?) -> some View {
        ReaderToolbarButton(symbol: symbol, label: label, color: palette.muted, identifier: identifier) {
            action?()
        }
        .disabled(action == nil)
        .opacity(action == nil ? 0.4 : 1)
    }

    private func articlePage(_ article: Article) -> some View {
        let content = ArticleBodyText.plainText(from: article.entry.content)
        let summary = ArticleBodyText.readerExcerpt(article.entry.summary, body: content)
        let body = ArticleBodyText.readerBlocks(from: article.entry.content, articleURL: article.websiteURL,
                                                contentBaseURL: article.entry.contentBaseURL ?? article.websiteURL
                                                    ?? subscription?.websiteURL ?? subscription?.url)
        let inlineImages = Set(body.flatMap { block -> [URL] in
            guard case let .html(html) = block else { return [] }
            return Array(html.images)
        })
        let hasInlineCover = article.entry.imageURL.map { inlineImages.contains($0) } ?? false

        return VStack(alignment: .leading, spacing: 0) {
            sourceLine(article)
                .padding(.bottom, 17)

            ReaderArticleTitle(
                title: article.entry.title,
                url: article.websiteURL,
                palette: palette,
                onOpenInline: { originalArticleID = article.id },
                copyText: copyText
            )

            let points = heldSummary?.articleID == article.id ? heldSummary?.points : summaries?.points(for: article.id)
            if let points {
                generatedSummary(points)
                    .padding(.top, 18)
            }

            if let summary {
                Text(summary)
                    .font(.system(size: 15))
                    .foregroundStyle(palette.muted)
                    .lineLimit(content.isEmpty ? nil : 3)
                    .lineSpacing(6)
                    .padding(.top, 15)
            }

            if let author = article.entry.author, !author.isEmpty {
                authorLine(author)
                    .padding(.top, 20)
            }

            if !hasInlineCover || article.localImage != nil {
                ReaderHeroImage(article: article, hasInlineImages: !inlineImages.isEmpty)
            }

            if !body.isEmpty {
                ReaderArticleBody(blocks: body, palette: palette)
                    .padding(.top, 27)
            }

            if let link = article.websiteURL {
                HStack(spacing: 8) {
                    originalButton("ブラウザで開く", symbol: "arrow.up.right", identifier: "article.original.browser") {
                        openURL(link)
                    }
                    originalButton("Folio内で読む", symbol: "book", identifier: "article.original.inline") {
                        originalArticleID = article.id
                    }
                }
                .padding(.top, 27)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func originalButton(_ title: String, symbol: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .accessibilityIdentifier(identifier)
    }

    private func generatedSummary(_ points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AI要約")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.accent)
                .accessibilityAddTraits(.isHeader)

            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").foregroundStyle(palette.accent).accessibilityHidden(true)
                    Text(verbatim: point).foregroundStyle(palette.ink)
                }
                .font(.system(size: 13))
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("article.summary")
    }

    private func sourceLine(_ article: Article) -> some View {
        HStack(spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: subscription?.symbol ?? "dot.radiowaves.up.forward")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)

                Text(subscription?.title ?? "フィード")
                    .lineLimit(1)
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .foregroundStyle(palette.accent)
            .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 5))

            Circle()
                .fill(palette.muted.opacity(0.7))
                .frame(width: 3, height: 3)
                .accessibilityHidden(true)

            Text((article.entry.publishedAt ?? article.receivedAt).formatted(
                .dateTime.year().month().day().locale(Locale(identifier: "ja_JP"))
            ))
            .font(.system(size: 11))
            .foregroundStyle(palette.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func authorLine(_ author: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "person.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 24, height: 24)
                .background(palette.accentSoft, in: Circle())
                .accessibilityHidden(true)

            Text(author)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.ink)
        }
    }

    private var emptyReader: some View {
        VStack(spacing: 12) {
            Image(systemName: "book.pages")
                .font(.system(size: 25, weight: .light))
                .foregroundStyle(palette.accent)
                .frame(width: 62, height: 62)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 19))
                .accessibilityHidden(true)

            Text("記事を選択")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.ink)

            Text("一覧から記事を選ぶと、ここで読めます。")
                .font(.system(size: 12))
                .foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var palette: FolioPalette {
        FolioPalette(colorScheme)
    }

    private static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

extension Article {
    var websiteURL: URL? {
        guard let link = entry.link,
              link.host != nil,
              let scheme = link.scheme?.lowercased(),
              ["https", "http"].contains(scheme) else { return nil }
        return link
    }

}

private struct ReaderArticleTitle: View {
    let title: String
    let url: URL?
    let palette: FolioPalette
    let onOpenInline: () -> Void
    let copyText: @MainActor (String) -> Void

    @Environment(\.openURL) private var openURL
    @State private var isHovering = false

    var body: some View {
        Group {
            if let url {
                Link(destination: url) {
                    titleText
                        .underline(isHovering)
                }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
                .help(url.absoluteString)
                .accessibilityIdentifier("article.titleLink")
            } else {
                titleText
            }
        }
        .contentShape(Rectangle())
        .textSelection(.disabled)
        .accessibilityAddTraits(.isHeader)
        .contextMenu {
            if let url {
                Button("ブラウザで開く") {
                    openURL(url)
                }
                Button("Folio内で読む") {
                    onOpenInline()
                }
                Divider()
            }
            Button("タイトルをコピー") {
                copyText(title)
            }
            if let url {
                Button("リンクをコピー") {
                    copyText(url.absoluteString)
                }
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.custom("HiraMinProN-W6", size: 26, relativeTo: .title))
            .foregroundStyle(palette.ink)
            .lineSpacing(4)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ReaderToolbarButton: View {
    let symbol: String
    let label: String
    let color: Color
    let identifier: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(isHovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

private struct ReaderArticleBody: View {
    let blocks: [ArticleBodyBlock]
    let palette: FolioPalette

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(blocks.indices, id: \.self) { index in
                switch blocks[index] {
                case let .text(paragraph):
                    Text(paragraph)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.ink)
                        .lineSpacing(7)
                        .fixedSize(horizontal: false, vertical: true)
                case let .html(html):
                    ReaderHTMLBody(html: html, palette: palette)
                case let .xPost(post, fallback):
                    ReaderXPost(post: post, fallback: fallback, palette: palette)
                        .id(post.id)
                }
            }
        }
    }
}

private struct ReaderHeroImage: View {
    let article: Article
    let hasInlineImages: Bool
    @State private var preview: (page: URL, image: URL)?

    private var previewPage: URL? {
        guard article.localImage == nil, article.entry.imageURL == nil, !hasInlineImages else { return nil }
        return article.websiteURL
    }

    var body: some View {
        let page = previewPage
        let remoteImage = article.entry.imageURL ?? (page == preview?.page ? preview?.image : nil)
        VStack(spacing: 0) {
            if let file = article.localImage,
               let location = Bundle.module.url(forResource: file, withExtension: nil),
               let image = NSImage(contentsOf: location) {
                framedImage(Image(nsImage: image))
                    .accessibilityLabel("記事のカバー画像")
            } else if let url = remoteImage, url.host != nil, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                      url.user == nil, url.password == nil {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.top, 25)
                            .accessibilityLabel("記事のカバー画像")
                    }
                }
            }
        }
        .task(id: page) {
            guard let page, let image = await ArticlePreviewClient.shared.imageURL(for: page),
                  !Task.isCancelled else { return }
            preview = (page, image)
        }
    }

    private func framedImage(_ image: Image) -> some View {
        Color.clear
            .aspectRatio(2.16, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    image.resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.top, 25)
    }
}
