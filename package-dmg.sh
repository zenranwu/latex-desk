#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/LaTeX Desk.app"
[[ "$(lipo -archs "$app/Contents/MacOS/LaTeXDesk")" == arm64 ]]
codesign --verify --deep "$app"
staging="$(mktemp -d /private/tmp/latex-desk-dmg.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
ditto --norsrc --noextattr "$app" "$staging/LaTeX Desk.app"
ln -s /Applications "$staging/Applications"
codesign --verify --deep --strict "$staging/LaTeX Desk.app"
hdiutil create -volname 'LaTeX Desk' -srcfolder "$staging" -format UDZO -fs HFS+ -ov "$PWD/LaTeX Desk.dmg"
hdiutil verify "$PWD/LaTeX Desk.dmg"
echo "Packaged: $PWD/LaTeX Desk.dmg"
