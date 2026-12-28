#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-library.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build
native/swiftc.sh -D DESK_BUTTON_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 -import-objc-header native/Archive.h -larchive \
  native/LaTeXDesk.swift native/VSCodeInstallation.swift native/Project*.swift native/Codex*.swift \
  native/Writing*.swift native/DeskHistory.swift native/Manuscript*.swift tests/LibraryProbe.swift -o "$root/LibraryProbe"
export HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/desk" CODEX_HOME="$root/codex"
export DESK_PROBE_RESOURCES="$root/resources"
mkdir "$LATEX_DESK_HOME" "$CODEX_HOME" "$root/External" "$DESK_PROBE_RESOURCES"
ln -s "$PWD/runtime" "$DESK_PROBE_RESOURCES/runtime"
if test -f build/AppIcon.icns; then cp build/AppIcon.icns "$DESK_PROBE_RESOURCES/AppIcon.icns"; fi
python3 - "$root/Overleaf.zip" "$root/External/main.tex" <<'PY'
from io import BytesIO
from zipfile import ZipFile
import sys
with open(sys.argv[2], "x") as out:
    out.write("\\documentclass{article}\n\\begin{document}\nExternal source.\n\\end{document}\n")
with ZipFile(sys.argv[1], "w") as batch:
    for name, papers in [("Transport", ["main", "supplement"]), ("Optics", ["main"])]:
        buf = BytesIO()
        with ZipFile(buf, "w") as project:
            for paper in papers:
                project.writestr(paper + ".tex", "\\documentclass{article}\n\\begin{document}\n"
                                 + name + " " + paper + "\n\\end{document}\n")
        batch.writestr(name + ".zip", buf.getvalue())
PY
"$root/LibraryProbe" "$root"
