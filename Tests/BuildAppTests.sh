#!/bin/bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
test_home="$(mktemp -d "${TMPDIR:-/tmp}/folio-install-test.XXXXXX")"
trap 'rm -rf -- "$test_home"' EXIT

app_path="$test_home/Applications/Folio.app"
bundle_id="dev.folio.reader"

HOME="$test_home" "$project_dir/Scripts/build-app.sh" --install
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist")" = "$bundle_id" ]
codesign --verify --deep --strict "$app_path"

touch "$app_path/old-build-marker"
HOME="$test_home" "$project_dir/Scripts/build-app.sh" --install
[ ! -e "$app_path/old-build-marker" ]
codesign --verify --deep --strict "$app_path"

other_app="$test_home/Other.app"
mkdir "$other_app"
mv "$app_path" "$test_home/Previous.app"
ln -s "$other_app" "$app_path"
if HOME="$test_home" "$project_dir/Scripts/build-app.sh" --install; then
    printf '既存のシンボリックリンクへのインストールが成功しました。\n' >&2
    exit 1
fi
[ "$(readlink "$app_path")" = "$other_app" ]

distribution_path="$("$project_dir/Scripts/build-app.sh" | tail -n 1)"
if [ "$distribution_path" != "$project_dir/dist.noindex/Folio.app" ]; then
    printf '配布用ビルドの出力先が想定と異なります: %s\n' "$distribution_path" >&2
    exit 1
fi
codesign --verify --deep --strict "$distribution_path"

printf 'Folio の初回インストール、更新、既存ファイルの保護、配布用ビルドを確認しました。\n'
