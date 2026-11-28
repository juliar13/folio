import FolioCore
import SwiftUI

struct AddSubscriptionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var urlFocused: Bool
    let library: ReaderLibrary
    let onAdded: (Subscription) -> Void
    @State private var url = ""
    @State private var category = ""
    @State private var error: String?
    @State private var submission: Task<Void, Never>?

    private var palette: FolioPalette { FolioPalette(colorScheme) }
    private var isLoading: Bool { submission != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SheetHeading(title: "フィードを追加", icon: "dot.radiowaves.up.forward", description: "RSS・Atom フィード、または Web サイトの URL を入力してください。")

            VStack(alignment: .leading, spacing: 7) {
                Text("URL").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.ink)
                TextField("https://example.com/feed.xml", text: $url)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .modifier(SheetInputStyle(palette: palette, focused: urlFocused))
                    .focused($urlFocused)
                    .accessibilityLabel("フィードの URL")
                    .accessibilityIdentifier("feed-url")
                    .disabled(isLoading)
                    .onChange(of: url) { _, _ in error = nil }
                    .onSubmit(add)
            }

            CategoryInput(category: $category, categories: library.categories)
                .disabled(isLoading)

            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundStyle(palette.feedColors(.rose).foreground)
                    .accessibilityIdentifier("feed-error")
            }

            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().controlSize(.small)
                    Text("フィードを取得中…").font(.system(size: 11)).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 0)
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("購読する", action: add)
                    .keyboardShortcut(.defaultAction)
                    .tint(palette.accent)
                    .disabled(isLoading || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("subscribe")
            }
            .controlSize(.large)
            .padding(.top, 3)
        }
        .padding(24)
        .frame(width: 442)
        .background(palette.paper)
        .onAppear { urlFocused = true }
        .onDisappear { submission?.cancel() }
    }

    private func add() {
        guard !isLoading, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        error = nil
        submission = Task {
            defer { submission = nil }
            do {
                let subscription = try await library.add(url, category: category)
                onAdded(subscription)
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct CategorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let subscription: Subscription
    let categories: [String]
    let onSave: (String) -> Void
    @State private var category: String

    init(subscription: Subscription, categories: [String], onSave: @escaping (String) -> Void) {
        self.subscription = subscription
        self.categories = categories
        self.onSave = onSave
        _category = State(initialValue: subscription.category)
    }

    var body: some View {
        let palette = FolioPalette(colorScheme)
        VStack(alignment: .leading, spacing: 17) {
            SheetHeading(title: "カテゴリを編集", icon: "folder", description: subscription.title)
            CategoryInput(category: $category, categories: categories)
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    onSave(category)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .tint(palette.accent)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 412)
        .background(palette.paper)
    }
}

private struct CategoryInput: View {
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @Binding var category: String
    let categories: [String]

    var body: some View {
        let palette = FolioPalette(colorScheme)
        VStack(alignment: .leading, spacing: 7) {
            Text("カテゴリ（任意）")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.ink)
            HStack(spacing: 5) {
                TextField("カテゴリ名", text: $category).textFieldStyle(.plain)
                    .font(.system(size: 13)).focused($focused)
                    .accessibilityLabel("カテゴリ名")
                if !categories.isEmpty {
                    Menu {
                        Button("カテゴリなし") { category = "" }
                        Divider()
                        ForEach(categories, id: \.self) { name in
                            Button(name) { category = name }
                        }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.muted)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("既存のカテゴリを選択")
                }
            }
            .modifier(SheetInputStyle(palette: palette, focused: focused))
        }
    }
}

private struct SheetHeading: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let icon: String
    let description: String

    var body: some View {
        let palette = FolioPalette(colorScheme)
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(description).font(.system(size: 12)).foregroundStyle(palette.muted)
            }
        }
    }
}

private struct SheetInputStyle: ViewModifier {
    let palette: FolioPalette
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? palette.accent : palette.line))
    }
}
