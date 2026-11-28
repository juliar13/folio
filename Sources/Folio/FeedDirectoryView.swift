import AppKit
import FolioCore
import SwiftUI

enum FeedDirectoryMode: String {
    case jump, index, organize

    var title: String {
        switch self {
        case .jump: "移動"
        case .index: "購読一覧"
        case .organize: "購読を管理"
        }
    }
}

struct FeedDirectoryView: View {
    private struct Destination: Identifiable {
        let id: ReaderScope
        let title: String
        let icon: String
        var subscription: Subscription?
    }

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlighted: ReaderScope?
    @State private var editing: Subscription?
    @State private var removing: Subscription?
    let mode: FeedDirectoryMode
    let library: ReaderLibrary
    let select: (ReaderScope) -> Void
    let editCategory: (String, Subscription) -> Void
    let removeFeed: (Subscription) -> Void

    private var destinations: [Destination] {
        let snapshot = library.snapshot
        let subscriptions = Dictionary(snapshot.subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var entries: [Destination] = mode == .jump ? [
            .init(id: .all, title: "すべての記事", icon: "square.stack"),
            .init(id: .today, title: "今日の記事", icon: "calendar"),
            .init(id: .unread, title: "未読", icon: "circle"),
            .init(id: .saved, title: "保存済み", icon: "bookmark")
        ] : []
        entries += SidebarFeeds(snapshot: snapshot).destinations(categories: library.categories).compactMap { scope in
            switch scope {
            case .category(let title): return .init(id: scope, title: title, icon: "folder")
            case .subscription(let id):
                guard let source = subscriptions[id] else { return nil }
                return .init(id: scope, title: source.title, icon: "dot.radiowaves.up.forward", subscription: source)
            default: return nil
            }
        }
        let terms = query.split(whereSeparator: \.isWhitespace)
        return entries.filter { entry in
            let name = entry.title + " " + (entry.subscription?.category ?? "")
            return terms.allSatisfy { name.localizedStandardContains(String($0)) }
        }
    }

    var body: some View {
        let results = destinations
        let selected = results.first { $0.id == highlighted } ?? results.first
        VStack(alignment: .leading, spacing: 12) {
            Text(mode.title).font(.title2)
                .accessibilityAddTraits(.isHeader)
            FeedDirectorySearchField(query: $query, move: { move($0, in: results) }) {
                if let selected { open(selected.id) }
            }
            .onChange(of: query) { highlighted = nil }

            if results.isEmpty {
                Text(query.isEmpty ? "購読中のフィードはありません" : "フィードやフォルダが見つかりません")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(results) { result in
                                row(result, selected: result.id == selected?.id)
                                    .id(result.id)
                            }
                        }
                    }
                    .onChange(of: selected?.id) { _, id in
                        if let id { scroll.scrollTo(id) }
                    }
                }
            }

            HStack {
                Spacer()
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 500, height: 440)
        .sheet(item: $editing) { source in
            CategorySheet(subscription: source, categories: library.categories) { category in
                editCategory(category, source)
            }
        }
        .alert("購読を解除しますか？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { source in
            Button("購読を解除", role: .destructive) { removeFeed(source) }
            Button("キャンセル", role: .cancel) { }
        } message: { source in
            Text("「\(source.title)」の記事と、その既読・保存状態も削除されます。")
        }
    }

    private func row(_ result: Destination, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Button { open(result.id) } label: {
                HStack(spacing: 9) {
                    if let source = result.subscription {
                        SubscriptionIcon(subscription: source)
                    } else {
                        Image(systemName: result.icon)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title).lineLimit(1)
                        if let category = result.subscription?.category, !category.isEmpty {
                            Text(category).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if mode == .organize, let source = result.subscription {
                Button { editing = source } label: { Image(systemName: "folder") }
                    .help("カテゴリを編集")
                    .accessibilityLabel("\(source.title)のカテゴリを編集")
                Button { removing = source } label: { Image(systemName: "minus.circle") }
                    .help("購読を解除")
                    .accessibilityLabel("\(source.title)の購読を解除")
                    .padding(.trailing, 8)
            }
        }
        .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private func move(_ offset: Int, in results: [Destination]) -> Bool {
        guard !results.isEmpty else { return false }
        let index = results.firstIndex { $0.id == highlighted } ?? 0
        highlighted = results[min(max(0, index + offset), results.count - 1)].id
        return true
    }

    private func open(_ scope: ReaderScope) {
        select(scope)
        dismiss()
    }
}

private struct FeedDirectorySearchField: NSViewRepresentable {
    @Binding var query: String
    let move: (Int) -> Bool
    let open: () -> Void

    func makeNSView(context: Context) -> SearchField {
        let field = SearchField()
        field.placeholderString = "フィードやフォルダを検索"
        field.setAccessibilityLabel("フィードやフォルダを検索")
        field.setAccessibilityIdentifier("feed-directory.search")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: SearchField, context: Context) {
        context.coordinator.search = self
        if field.stringValue != query { field.stringValue = query }
    }

    func makeCoordinator() -> Coordinator { Coordinator(search: self) }

    final class SearchField: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
            window?.makeFirstResponder(self)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var search: FeedDirectorySearchField

        init(search: FeedDirectorySearchField) { self.search = search }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            search.query = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveUp(_:)): return search.move(-1)
            case #selector(NSResponder.moveDown(_:)): return search.move(1)
            case #selector(NSResponder.insertNewline(_:)):
                search.open()
                return true
            default: return false
            }
        }
    }
}
