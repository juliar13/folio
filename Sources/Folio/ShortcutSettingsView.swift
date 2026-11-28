import FolioCore
import SwiftUI

struct ShortcutSettingsView: View {
    let shortcuts: ReaderShortcuts

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Form {
                Section {
                    ForEach(ReaderShortcut.allCases) { action in
                        ShortcutSettingRow(action: action, shortcuts: shortcuts)
                    }
                } header: {
                    Text("キーボードショートカット")
                } footer: {
                    Text("キーをクリックして割り当てを変更できます。連続キーは順番に押します。")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            Button("既定値に戻す", action: shortcuts.reset)
                .disabled(ReaderShortcut.allCases.allSatisfy { shortcuts.key(for: $0) == $0.defaultKey })
                .accessibilityIdentifier("shortcut.reset")
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
        .frame(width: 480, height: 520)
    }
}

private struct ShortcutSettingRow: View {
    let action: ReaderShortcut
    let shortcuts: ReaderShortcuts
    @State private var isEditing = false

    var body: some View {
        let key = shortcuts.key(for: action).map(shortcutLabel)
        LabeledContent(action.title) {
            Button {
                isEditing = true
            } label: {
                Text(key ?? "無効")
                    .font(.system(.body, design: key == nil ? .default : .monospaced))
                    .frame(minWidth: 42)
            }
            .accessibilityLabel("\(action.title)のキーを変更")
            .accessibilityValue(key ?? "無効")
            .accessibilityIdentifier("shortcut.\(action.rawValue)")
            .popover(isPresented: $isEditing) {
                ShortcutKeyEditor(action: action, shortcuts: shortcuts)
            }
        }
    }
}

private struct ShortcutKeyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isKeyFocused: Bool
    let action: ReaderShortcut
    let shortcuts: ReaderShortcuts
    @State private var draft = ""
    @State private var message: String?

    private var hasInput: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(action.title).font(.headline)

            TextField("新しいキー", text: $draft, prompt: Text("U、Shift+J、G A など"))
                .textFieldStyle(.roundedBorder)
                .focused($isKeyFocused)
                .onChange(of: draft) { _, _ in message = nil }
                .onSubmit(save)
                .accessibilityIdentifier("shortcut.key")

            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("shortcut.error")
            }

            HStack {
                Button("無効にする") { assign(nil) }
                    .disabled(shortcuts.key(for: action) == nil)
                    .accessibilityIdentifier("shortcut.disable")
                Spacer()
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasInput)
                    .accessibilityIdentifier("shortcut.save")
            }
        }
        .padding(16)
        .frame(width: 320)
        .defaultFocus($isKeyFocused, true)
    }

    private func save() {
        if hasInput { assign(draft) }
    }

    private func assign(_ key: String?) {
        do {
            try shortcuts.assign(key, to: action)
            dismiss()
        } catch ReaderShortcutError.invalidKey {
            message = "半角英数字、[、?、Shift+英字、⌘K、またはスペースで区切った半角英数字2文字を入力してください。"
        } catch ReaderShortcutError.conflict(let other) {
            message = "「\(other.title)」に割り当て済みのキーです。"
        } catch {
            message = error.localizedDescription
        }
    }
}

private extension ReaderShortcut {
    var title: String {
        switch self {
        case .goTo: "フィードやフォルダに移動"
        case .goToday: "今日の記事に移動"
        case .goAll: "すべての記事に移動"
        case .goSaved: "保存済みに移動"
        case .goIndex: "購読一覧を開く"
        case .organizeFeeds: "購読を管理する"
        case .openSettings: "設定を開く"
        case .nextFeed: "次のフィードやフォルダへ"
        case .previousFeed: "前のフィードやフォルダへ"
        case .refresh: "フィードを更新する"
        case .toggleSidebar: "サイドバーの表示を切り替える"
        case .nextArticle: "次の記事を開く"
        case .previousArticle: "前の記事を開く"
        case .selectNextArticle: "次の記事を選ぶ"
        case .selectPreviousArticle: "前の記事を選ぶ"
        case .markAllRead: "この一覧をすべて既読にする"
        case .toggleArticle: "選んだ記事を開く・閉じる"
        case .openOriginal: "元の記事をブラウザで開く"
        case .toggleRead: "既読・未読を切り替える"
        case .markReadAndHide: "既読にして一覧から隠す"
        case .toggleSaved: "あとで読むへの保存・解除"
        case .showHelp: "キーボードショートカットを表示"
        }
    }
}

struct ShortcutHelpView: View {
    @Environment(\.dismiss) private var dismiss
    let shortcuts: ReaderShortcuts

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("キーボードショートカット").font(.title2)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(ReaderShortcut.allCases) { action in
                        LabeledContent(action.title) {
                            Text(shortcuts.key(for: action).map(shortcutLabel) ?? "無効")
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                        Divider()
                    }
                }
                .padding(.trailing, 8)
            }
            HStack {
                Spacer()
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 450, height: 500)
    }
}

private func shortcutLabel(_ key: String) -> String {
    if key == "cmd+k" { return "⌘K" }
    if key.hasPrefix("shift+") { return "Shift+" + key.dropFirst(6).uppercased() }
    return key.uppercased().replacingOccurrences(of: " ", with: " → ")
}

#Preview {
    if let defaults = UserDefaults(suiteName: "Folio.ShortcutSettings.Preview") {
        ShortcutSettingsView(shortcuts: ReaderShortcuts(defaults: defaults))
    }
}
