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
                    Text("キーをクリックすると、半角英字または数字1文字に変更できます。")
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
        .frame(width: 460, height: 360)
    }
}

private struct ShortcutSettingRow: View {
    let action: ReaderShortcut
    let shortcuts: ReaderShortcuts
    @State private var isEditing = false

    var body: some View {
        let key = shortcuts.key(for: action)?.uppercased()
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

            TextField("新しいキー", text: $draft, prompt: Text("半角英字または数字1文字"))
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
            message = "半角英字または数字を1文字入力してください。"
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
        case .nextArticle: "次の記事を開く"
        case .previousArticle: "前の記事を開く"
        case .openOriginal: "元の記事をブラウザで開く"
        case .toggleRead: "既読・未読を切り替える"
        case .toggleSaved: "あとで読むへの保存・解除"
        case .refresh: "フィードを更新する"
        }
    }
}

#Preview {
    if let defaults = UserDefaults(suiteName: "Folio.ShortcutSettings.Preview") {
        ShortcutSettingsView(shortcuts: ReaderShortcuts(defaults: defaults))
    }
}
