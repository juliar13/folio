import FolioCore
import Observation
import SwiftUI

@main
struct FolioApp: App {
    private static let libraryDirectory = URL.applicationSupportDirectory
        .appending(path: "Folio", directoryHint: .isDirectory)
    private static let sharedPreferences = SharedLibraryPreferences(
        directory: libraryDirectory.appending(path: "SharedConnection", directoryHint: .isDirectory)
    )

    @State private var navigation = ReaderNavigation()
    @State private var shortcuts = ReaderShortcuts()
    @AppStorage("ReaderShowsSidebar") private var showsSidebar = true
    @State private var library: ReaderLibrary
    @State private var sharedAddress: String

    init() {
        let connection = Self.sharedPreferences.load(
            legacyAddress: UserDefaults.standard.string(forKey: SharedLibraryPreferences.legacyAddressKey),
            legacyUseServerKey: UserDefaults.standard.object(forKey: SharedLibraryPreferences.legacySourceKey) as? Bool
        )
        _library = State(initialValue: Self.initialLibrary(connection))
        _sharedAddress = State(initialValue: connection?.endpoint.absoluteString ?? "")
    }

    private static func initialLibrary(_ connection: SharedLibraryPreferences.Connection?) -> ReaderLibrary {
        if let connection {
            return ReaderLibrary(shared: SharedLibraryClient(endpoint: connection.endpoint, key: connection.key))
        }
        return ReaderLibrary(
            fileURL: FolioApp.libraryDirectory.appending(path: "Library.json"),
            initial: DemoLibrary.make(),
            client: FeedClient(),
            articleSummaries: ArticleSummaryStore(
                directory: FolioApp.libraryDirectory.appending(path: "ArticleSummaries", directoryHint: .isDirectory),
                isAvailable: AppleArticleSummary.isAvailable,
                generate: AppleArticleSummary.generate
            )
        )
    }

    var body: some Scene {
        Window("Folio", id: "library") {
            ReaderWindow(
                library: library, navigation: navigation, shortcuts: shortcuts, showsSidebar: $showsSidebar,
                webURL: SharedLibraryPreferences.webURL(for: sharedAddress)
            )
                .id(ObjectIdentifier(library))
                .frame(minWidth: 930, minHeight: 610)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1240, height: 810)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("フィードを追加…") { navigation.dialog = .add }
                    .keyboardShortcut("n")
                    .disabled(!library.canBrowse)
                Button("フォルダを追加…") { navigation.dialog = .folder(.create) }
                    .disabled(!library.canBrowse)
                Button("OPML を読み込む…") { navigation.isImportingOPML = true }
                    .disabled(!library.canBrowse)
                Button("OPML に書き出す…") {
                    navigation.opmlExport = OPMLFile(data: library.exportOPML())
                    navigation.isExportingOPML = true
                }
                .disabled(!library.canBrowse)
                Button("フィードを更新") { Task { await library.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(library.isRefreshing || !library.snapshot.subscriptions.contains { $0.url != nil })
                Button("記事を検索") { navigation.searchRequest += 1 }
                    .keyboardShortcut("f")
                    .disabled(!library.canBrowse)
                Divider()
                Button("移動…") { navigation.dialog = .directory(.jump) }
                    .disabled(!library.canBrowse)
                Button("購読一覧…") { navigation.dialog = .directory(.index) }
                    .disabled(!library.canBrowse)
                Button("購読を管理…") { navigation.dialog = .directory(.organize) }
                    .disabled(!library.canBrowse)
            }
            CommandGroup(after: .sidebar) {
                Button(showsSidebar ? "サイドバーを隠す" : "サイドバーを表示") { showsSidebar.toggle() }
            }
            CommandGroup(after: .help) {
                Button("キーボードショートカット") { navigation.dialog = .shortcutHelp }
            }
        }
        Settings {
            TabView {
                FeedUpdateSettingsView(library: library)
                    .id(ObjectIdentifier(library))
                    .tabItem { Label("フィード更新", systemImage: "arrow.clockwise") }
                ShortcutSettingsView(shortcuts: shortcuts)
                    .tabItem { Label("ショートカット", systemImage: "keyboard") }
                SharedLibrarySettings(library: library, currentAddress: sharedAddress, connect: connect)
                    .tabItem { Label("共通サーバー", systemImage: "server.rack") }
            }
        }
    }

    private func connect(_ endpoint: URL, key: String) throws {
        do {
            try Self.sharedPreferences.save(endpoint, key: key)
        } catch let error as SharedLibraryError {
            throw error
        } catch {
            throw SharedLibraryError.rejected("共通サーバーの接続設定を保存できませんでした。")
        }
        sharedAddress = endpoint.absoluteString
        navigation = ReaderNavigation()
        library = ReaderLibrary(shared: SharedLibraryClient(endpoint: endpoint, key: key))
    }
}

@MainActor
@Observable
final class ReaderNavigation {
    var dialog: ReaderDialog?
    var searchRequest = 0
    var isImportingOPML = false
    var isExportingOPML = false
    var opmlExport: OPMLFile?
}

enum ReaderDialog: Identifiable {
    case add
    case category(Subscription)
    case folder(FolderNameAction)
    case directory(FeedDirectoryMode)
    case shortcutHelp

    var id: String {
        switch self {
        case .add: "add"
        case .category(let source): source.id.uuidString
        case .folder(let action): action.id
        case .directory(let mode): mode.rawValue
        case .shortcutHelp: "shortcutHelp"
        }
    }
}
