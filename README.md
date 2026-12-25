# Folio

Folio は、購読先・記事一覧・本文を 1 つのウインドウで読める RSS リーダーです。macOS 14 以降のアプリと、自宅 LAN 内で使う Web 版があります。

## 使い方

1. `./Scripts/build-app.sh --install` で Folio をインストールします。⌘Space で Spotlight を開き、「Folio」と入力して起動します。初回は操作を試せるサンプルが表示されます。
2. 「フィードを追加」（⌘N）から RSS・Atom フィード、または配信元サイトの URL を入力します。必要に応じてフォルダも設定できます。
3. 記事を開くと既読になります。本文上部のボタンで既読を切り替えたり、記事を保存したりできます。配信元に記事へのリンクがある場合はブラウザで開けます。
4. 「購読フィード」見出しのフォルダアイコンから空のフォルダを追加できます。フォルダの右クリックで名前変更・削除、購読先の右クリックで移動・購読解除ができます。「ファイル」メニューの「購読を管理…」でも操作できます。フォルダを削除すると配下のフィードはフォルダなしに移ります。
5. `j` / `k` で次 / 前の記事に移動します。`v` で元の記事を開き、`m` で既読・未読を切り替え、`s` で保存・解除、`r` でフィードを更新できます。Folio の「設定…」（⌘,）でキーを変更、無効化、初期化できます。

フィードはウインドウを開いている間に 15 分間隔で更新されます。⌘R でいつでも手動更新できます。購読先、取得した記事、既読・保存の状態は `~/Library/Application Support/Folio/Library.json` に保存されます。フィードが抜粋だけを配信している場合は、本文ペインにその抜粋が表示されます。

### 更新された記事の扱い

同じ配信元の記事 ID を再取得したときは、タイトルや本文、公開日を更新し、既読・未読と保存の状態を引き継ぎます。既定では、配信元が公開日を新しくすると、未読の記事はその日付で一覧に並びます。公開日が今日になれば「今日」にも表示されます。

Mac 版の「設定… → フィード更新 → 更新された記事を新着として扱わない」（既定はオフ）をオンにすると、一覧の日付、並び順、「今日」の判定には最初に記録した日付を使います。基準日は配信元の公開日です。Atom で公開日が省略されている場合は更新日、配信元から記事の日付を取得できない場合は初回取得日を使います。

タイトルや本文、記事詳細の公開日は引き続き最新の値に更新され、初めて取得した記事は通常どおり一覧に加わります。設定はすぐに反映されます。機能の導入前に取得した記事の基準日は、導入時点で Folio に保存されていた日付です。共通サーバーに接続中は同じライブラリの Mac 版と Web 版に設定が反映されます。

⌘F で一覧の検索欄に移動します。サンプルは左下の「…」からまとめて削除できます。

Feedly などの購読リストは「ファイル」メニューの「OPML を読み込む…」から取り込めます。フォルダを引き継ぎ、登録済みのフィード URL はスキップします。

「ファイル」メニューの「OPML に書き出す…」で現在の購読リストを保存できます。OPML 2.0 ファイルにはフィード名、フィード URL、配信元サイト、空のフォルダを含むフォルダ構成が入ります。

## 自宅 LAN の Web 版と既読同期

Node.js 22.13 以降を用意し、共通サーバーを動かす Mac のプロジェクトルートで実行します。

```sh
npm --prefix web ci
npm --prefix web run build
npm --prefix web start
```

1. 同じ Mac のブラウザで `http://127.0.0.1:8787` を開きます。初回起動時に作成される `~/Library/Application Support/Folio/SharedServer/connection-key` の内容を「接続キー」として入力します。
2. 以前のフォルダと購読を使う場合は、Mac 版の「ファイル」メニューから OPML を書き出し、Web 版の「購読を管理」で読み込みます。OPML の移行対象は購読とフォルダです。
3. Mac 版の「設定…」→「共通サーバー」に同じアドレスと接続キーを入力します。同じタブの「接続状況」に「接続済み」と表示されたら、同じ記事を両方から開けます。既読・未読と保存状態が約 5 秒ごとに反映されます。

同じ Mac の標準アドレス `http://127.0.0.1:8787` では、Folio は起動時にサーバーの `connection-key` を直接読みます。キーチェーンの許可操作は不要です。別の接続先や、標準アドレスで別のキーを新たに設定した場合はキーチェーンを使います。保存したキーを読み込めない場合は「接続設定」で再入力してください。

以前の `~/Library/Application Support/Folio/SharedConnection/settings.json` に保存した接続設定も引き継ぎます。標準アドレスではサーバーの現在のキーを優先し、ほかのアドレスでは以前のファイルにあるキーを使います。次に設定を保存すると、ファイルには接続先とキーの取得方法だけが残ります。

スマホや別の PC から接続するときは、サーバーを動かす Mac のプライベート IPv4 アドレスと、自宅 LAN のサブネットを指定します。下記のアドレスは例です。起動中のサーバーがあれば Ctrl+C で終了してから実行します。

```sh
FOLIO_HOST=192.168.1.23 FOLIO_LAN_CIDR=192.168.1.0/24 npm --prefix web start
```

この例では、同じ LAN の端末のブラウザや、その端末からの Mac 版の接続設定で `http://192.168.1.23:8787` を使います。サーバーを動かす Mac では、引き続き `http://127.0.0.1:8787` を使えます。どちらも同じ接続キーとライブラリを使います。Mac のファイアウォールは Folio のポートへの接続元を自宅 LAN に限定し、ルーターのポート転送と公開トンネルを無効にします。macOS が「ローカルネットワーク」へのアクセスを尋ねた場合は、接続に必要な許可を与えます。

LAN 内の TLS を使う場合は、端末で信頼済みの証明書と秘密鍵のパスを `FOLIO_TLS_CERT` と `FOLIO_TLS_KEY` で指定し、接続先を `https://` にします。HTTP での使用は信頼できる自宅 LAN を前提とします。

共通サーバーの停止を検知すると、接続済みの Mac 版と Web 版は記事一覧と本文を接続エラーに切り替えます。再接続後は保存済みの状態から閲覧を再開します。サーバーと LAN が動いている間はインターネット回線を切っても取得済み記事を読めます。新着フィードはサーバーが 15 分間隔で配信元から取得します。

記事と既読・保存状態のバックアップは、共通サーバーを終了してから `SharedServer` ディレクトリをコピーします。復元時もサーバー停止中にコピーを戻します。接続キーも含まれるため、コピーは本人だけが読める場所に保存してください。

## ビルドとテスト

Xcode 16 以降、または Swift 6 のツールチェーンを使います。外部パッケージは不要です。

```sh
swift test
bash Tests/BuildAppTests.sh
./Scripts/build-app.sh --install
```

アプリを編集したら、`./Scripts/build-app.sh --install` を実行して `~/Applications/Folio.app` を更新します。Folio を開いている場合は終了してから起動し直すと、新しいビルドが開きます。

配布用にビルドする場合は `./Scripts/build-app.sh` を実行します。ビルドした Mac の CPU に対応する `.app` が Spotlight の索引対象外の `dist.noindex/Folio.app` に生成されます。`./Scripts/build-app.sh debug` でデバッグ用のアプリも作れます。

Web 版の検証は次のコマンドで実行します。ブラウザ検証では固定の RSS データとループバック専用のテストサーバーを使用します。

```sh
npm --prefix web run typecheck
npm --prefix web test
npm --prefix web run build
npm --prefix web exec -- playwright install chromium webkit
npm --prefix web run test:browser
FOLIO_BROWSER=webkit npm --prefix web run test:browser
npm --prefix web run test:swift-api
```

### GitHub Actions の実行環境

実行環境は [test.yml](.github/workflows/test.yml) で指定します。Mac の通常テストは macOS 26 と Xcode 26.6 を使います。macOS 15 と Xcode 16.4 でもアプリをビルドし、Swift 6.1.2 で発生した設定画面のコンパイルエラーの再発を検出します。Xcode を更新するときは [GitHub のランナー一覧](https://github.com/actions/runner-images#available-images) から対象イメージの収録版を確認し、`runs-on` と `DEVELOPER_DIR` を合わせて見直してください。

Web のテストは Ubuntu 24.04 上で、`npm ci` が `web/package-lock.json` から復元した Playwright を使います。Ubuntu または Playwright の更新時は、PR 上で Chromium と WebKit のインストールと両方の操作テストが通ることを確認してください。

### シークレット検出（gitleaks）

API キーや秘密鍵、認証情報を含む DB 接続文字列、HTTP 認証ヘッダーの誤コミットを防ぐため、[.gitleaks.toml](.gitleaks.toml) のルールでローカルの pre-commit フックと GitHub Actions（[secret-scan.yml](.github/workflows/secret-scan.yml)）の両方から `gitleaks` を実行します。

ローカルでフックを有効にするには、次を実行します。

```sh
brew install gitleaks
./Scripts/setup-hooks.sh
```
