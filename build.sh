#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export LC_ALL=C
export CLANG_MODULE_CACHE_PATH="$PWD/build/module-cache"
app="$PWD/LaTeX Desk.app"
resources="$app/Contents/Resources"
workshop="${LATEX_DESK_WORKSHOP:-$HOME/.vscode/extensions/james-yu.latex-workshop-10.19.0}"
[[ -f "$workshop/package.json" ]] || { echo 'LaTeX Workshop 10.19.0 is required to build this package.' >&2; exit 1; }
[[ "$(/usr/bin/plutil -extract version raw -o - "$workshop/package.json")" == "10.19.0" ]] || { echo 'The bundled LaTeX Workshop version must be 10.19.0.' >&2; exit 1; }
mkdir -p "$app/Contents/MacOS" "$resources/runtime" "$resources/extensions/latex-desk-0.1.0" build
native/build-dictation.sh
cp build/speech/DictationWorker "$app/Contents/MacOS/DictationWorker.new"
mv -f "$app/Contents/MacOS/DictationWorker.new" "$app/Contents/MacOS/DictationWorker"
codesign --force --sign - "$app/Contents/MacOS/DictationWorker"
cp build/speech/ggml-large-v3-turbo-q5_0.bin "$resources/"
native/swiftc.sh -O -module-cache-path "$CLANG_MODULE_CACHE_PATH" -target arm64-apple-macos12.0 native/VSCodeInstallation.swift native/LaTeXDesk.swift native/Codex*.swift -import-objc-header native/Archive.h -larchive native/Project*.swift native/Writing*.swift native/DeskHistory.swift native/Manuscript*.swift -o build/LaTeXDesk-arm64
cp build/LaTeXDesk-arm64 "$app/Contents/MacOS/LaTeXDesk.new"
mv -f "$app/Contents/MacOS/LaTeXDesk.new" "$app/Contents/MacOS/LaTeXDesk"
[[ "$(lipo -archs "$app/Contents/MacOS/LaTeXDesk")" == "arm64" ]] || { echo 'The launcher must be arm64 only.' >&2; exit 1; }
rm -f build/LaTeXDesk-x86_64
cp native/Info.plist "$app/Contents/Info.plist"
cp runtime/*.cjs runtime/latex-desk-mcp "$resources/runtime/"
cp extension/*.cjs extension/package.json "$resources/extensions/latex-desk-0.1.0/"
cp extension/*.svg "$resources/extensions/latex-desk-0.1.0/"
cp extension/*.html "$resources/extensions/latex-desk-0.1.0/"
if [[ ! -d "$resources/extensions/james-yu.latex-workshop-10.19.0" ]]; then ditto "$workshop" "$resources/extensions/james-yu.latex-workshop-10.19.0"; fi
native/swiftc.sh -module-cache-path "$CLANG_MODULE_CACHE_PATH" native/Icon.swift -o build/make-icon
build/make-icon build/AppIcon.iconset
iconutil -c icns -o build/AppIcon.icns build/AppIcon.iconset
cp build/AppIcon.icns "$resources/AppIcon.icns"
cp docs/USER_GUIDE.html "$resources/USER_GUIDE.html"
mkdir -p "$resources/images"
for picture in icon library project-chat quick-edit custom-edit selection-review history chat-models chat-dictation chat-continue writing-split; do
  cp "docs/images/$picture.png" "$resources/images/"
done
cp THIRD_PARTY_NOTICES.md "$resources/THIRD_PARTY_NOTICES.md"
cp LICENSE "$resources/LICENSE"
date -u +%Y%m%dT%H%M%SZ > "$resources/build-id"
staging="$(mktemp -d /private/tmp/latex-desk-sign.XXXXXX)"
ditto --norsrc --noextattr "$app" "$staging/LaTeX Desk.app"
xattr -cr "$staging/LaTeX Desk.app"
codesign --force --deep --sign - "$staging/LaTeX Desk.app"
codesign --verify --deep --strict "$staging/LaTeX Desk.app"
ditto --norsrc --noextattr "$staging/LaTeX Desk.app" "$app"
codesign --verify --deep "$app"
rm -rf "$staging"
echo "Built: $app"
