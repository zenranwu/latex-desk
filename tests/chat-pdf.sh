#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-chat-pdf.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build "$root/session" "$root/cache"
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/ManuscriptChatPDF.swift tests/ChatPDFProbe.swift -o "$root/probe"
export HOME="$root" CFFIXED_USER_HOME="$root" TEXMFVAR="$root/cache" TEXMFHOME="$root/cache"
cd "$root"
cat > main.tex <<'TEX'
\documentclass{article}
\pagestyle{empty}
\pdfpagewidth=1600pt
\pdfpageheight=1600pt
\textwidth=1300pt
\textheight=1300pt
\begin{document}
First paragraph of a temporary manuscript. See Section~\ref{absent}.
\par\hbox to 1pt{An intentionally overfull box}
\newpage
\null
\newpage
\newcount\rows
\rows=0
\loop
  \noindent
  abcdefghijklmnopqrstuvwxyz abcdefghijklmnopqrstuvwxyz
  abcdefghijklmnopqrstuvwxyz abcdefghijklmnopqrstuvwxyz
  abcdefghijklmnopqrstuvwxyz abcdefghijklmnopqrstuvwxyz.\par
  \advance\rows by 1
\ifnum\rows<78
\repeat
\newpage
Last paragraph of the test document.
\end{document}
TEX
/Library/TeX/texbin/pdflatex -no-shell-escape -halt-on-error -interaction=nonstopmode main.tex > session/build.log
"$root/probe" "$root"
