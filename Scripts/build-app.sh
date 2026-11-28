#!/bin/bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd -- "$script_dir/.." && pwd)"
app_dir="$project_dir/dist.noindex"
if [[ "${1:-}" == --install ]]; then
    app_dir="$HOME/Applications"
    shift
fi
configuration="${1:-release}"

if [[ $# -gt 1 || ( "$configuration" != release && "$configuration" != debug ) ]]; then
    printf '使い方: %s [--install] [release|debug]\n' "$0" >&2
    exit 2
fi

cd -- "$project_dir"
app_path="$app_dir/Folio.app"
mkdir -p -- "$app_dir"
exec 9>>"$app_dir/.folio-build.lock"
/usr/bin/lockf 9

if [[ -e "$app_path" || -L "$app_path" ]]; then
    if [[ -L "$app_path" || ! -d "$app_path" ]] ||
        [[ "$( /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Contents/Info.plist" 2>/dev/null )" != dev.folio.reader ]]; then
        printf '既存のファイルを確認してください: %s\n' "$app_path" >&2
        exit 1
    fi
fi

scratch_dir="$project_dir/.build/app-package"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$scratch_dir/clang-cache}"
mkdir -p -- "$CLANG_MODULE_CACHE_PATH"

build_flags=(--disable-sandbox --scratch-path "$scratch_dir" --configuration "$configuration")
if [[ "$configuration" == release ]]; then
    build_flags+=(-debug-info-format none)
fi
swift build "${build_flags[@]}" --product Folio
bin_dir="$(swift build "${build_flags[@]}" --show-bin-path)"

stage_dir="$(mktemp -d "$app_dir/.folio-stage.XXXXXX")"
cleanup() {
    if [[ -d "$stage_dir/previous.app" && ! -e "$app_path" ]]; then
        mv -- "$stage_dir/previous.app" "$app_path" || return
    fi
    rm -rf -- "$stage_dir"
}
trap cleanup EXIT

staged_app="$stage_dir/Folio.app"
contents_dir="$staged_app/Contents"
resources_dir="$contents_dir/Resources"

mkdir -p -- "$contents_dir/MacOS" "$resources_dir"
install -m 755 "$bin_dir/Folio" "$contents_dir/MacOS/Folio"
install -m 644 "$script_dir/App-Info.plist" "$contents_dir/Info.plist"
ditto "$bin_dir/Folio_Folio.bundle" "$resources_dir/Folio_Folio.bundle"

swift "$script_dir/MakeAppIcon.swift" "$resources_dir/Folio.icns"
plutil -lint "$contents_dir/Info.plist"
codesign --force --sign - --timestamp=none "$staged_app"
codesign --verify --deep --strict "$staged_app"

if [[ -d "$app_path" ]]; then
    mv -- "$app_path" "$stage_dir/previous.app"
fi
mv -- "$staged_app" "$app_path"
printf '%s\n' "$app_path"
