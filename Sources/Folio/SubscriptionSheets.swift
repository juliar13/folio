import FolioCore
import SwiftUI

enum FolderNameAction: Identifiable {
    case create
    case rename(String)

    var id: String {
        switch self {
        case .create: "folder.create"
        case .rename(let name): "folder.rename.\(name)"
        }
    }

    var title: String {
        switch self {
        case .create: "フォルダを追加"
        case .rename: "フォルダ名を変更"
        }
    }

    var initialName: String {
        switch self {
        case .create: ""
        case .rename(let name): name
        }
    }
}

enum LibraryRemoval {
    case feed(Subscription)
    case folder(String)
    case samples

    var title: String {
        switch self {
        case .feed(let source): "「\(source.title)」の購読を解除しますか？"
        case .folder(let name): "フォルダ「\(name)」を削除しますか？"
        case .samples: "サンプルフィードを削除しますか？"
        }
    }

    var confirmation: String {
        switch self {
        case .feed: "購読を解除"
        case .folder: "フォルダを削除"
        case .samples: "削除"
        }
    }

    var message: String {
        switch self {
        case .folder: "配下のフィードはフォルダなしに移動し、記事と既読・保存状態は保持されます。"
        case .feed: "このフィードの記事と、その既読・保存状態も削除されます。"
        case .samples: "サンプルフィードの記事と、その既読・保存状態も削除されます。"
        }
    }
}

extension View {
    func libraryRemovalAlert(_ removal: Binding<LibraryRemoval?>,
                             perform: @escaping (LibraryRemoval) -> Void) -> some View {
        alert(removal.wrappedValue?.title ?? "削除", isPresented: Binding(
            get: { removal.wrappedValue != nil }, set: { if !$0 { removal.wrappedValue = nil } }
        ), presenting: removal.wrappedValue) { item in
            Button(item.confirmation, role: .destructive) { perform(item) }
            Button("キャンセル", role: .cancel) { }
        } message: { item in
            Text(item.message)
        }
    }
}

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

            FolderInput(category: $category, categories: library.categories)
                .disabled(isLoading)

            if let error {
                SheetError(message: error)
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

struct SubscriptionFolderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let subscription: Subscription
    let library: ReaderLibrary
    let onSave: (String, Subscription) async throws -> Void
    @State private var category: String
    @State private var error: String?
    @State private var isSaving = false

    init(subscription: Subscription, library: ReaderLibrary, onSave: @escaping (String, Subscription) async throws -> Void) {
        self.subscription = subscription
        self.library = library
        self.onSave = onSave
        _category = State(initialValue: subscription.category)
    }

    var body: some View {
        let palette = FolioPalette(colorScheme)
        VStack(alignment: .leading, spacing: 17) {
            SheetHeading(title: "フィードを移動", icon: "folder", description: subscription.title)
            FolderInput(category: $category, categories: library.categories)
                .onChange(of: category) { _, _ in error = nil }
            if let error { SheetError(message: error) }
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .tint(palette.accent)
                    .disabled(isSaving)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 412)
        .background(palette.paper)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await onSave(category, subscription)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct FolderNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var nameFocused: Bool
    let action: FolderNameAction
    let library: ReaderLibrary
    let onRename: (String, String) -> Void
    @State private var name: String
    @State private var error: String?
    @State private var isSaving = false

    init(action: FolderNameAction, library: ReaderLibrary, onRename: @escaping (String, String) -> Void) {
        self.action = action
        self.library = library
        self.onRename = onRename
        _name = State(initialValue: action.initialName)
    }

    var body: some View {
        let palette = FolioPalette(colorScheme)
        VStack(alignment: .leading, spacing: 17) {
            SheetHeading(title: action.title, icon: "folder", description: nil)
            TextField("フォルダ名", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .modifier(SheetInputStyle(palette: palette, focused: nameFocused))
                .focused($nameFocused)
                .accessibilityIdentifier("folder-name")
                .onChange(of: name) { _, _ in error = nil }
            if let error { SheetError(message: error) }
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .tint(palette.accent)
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("save-folder")
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 412)
        .background(palette.paper)
        .onAppear { nameFocused = true }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                switch action {
                case .create:
                    try await library.createFolderOnLibrary(name)
                case .rename(let folder):
                    let renamed = try await library.renameFolderOnLibrary(folder, to: name)
                    if renamed != folder { onRename(folder, renamed) }
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct FolderInput: View {
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @Binding var category: String
    let categories: [String]

    var body: some View {
        let palette = FolioPalette(colorScheme)
        VStack(alignment: .leading, spacing: 7) {
            Text("フォルダ（任意）")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.ink)
            HStack(spacing: 5) {
                TextField("フォルダ名", text: $category).textFieldStyle(.plain)
                    .font(.system(size: 13)).focused($focused)
                    .accessibilityLabel("フォルダ名")
                if !categories.isEmpty {
                    Menu {
                        Button("フォルダなし") { category = "" }
                        Divider()
                        ForEach(categories, id: \.self) { name in
                            Button(name) { category = name }
                        }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.muted)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("既存のフォルダを選択")
                }
            }
            .modifier(SheetInputStyle(palette: palette, focused: focused))
        }
    }
}

private struct SheetError: View {
    @Environment(\.colorScheme) private var colorScheme
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.system(size: 12)).foregroundStyle(FolioPalette(colorScheme).feedColors(.rose).foreground)
    }
}

private struct SheetHeading: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let icon: String
    let description: String?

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
                if let description { Text(description).font(.system(size: 12)).foregroundStyle(palette.muted) }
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
