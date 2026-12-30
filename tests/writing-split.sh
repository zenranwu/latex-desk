#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/desk-writing-split.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build "$root/cache"
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/WritingWindow.swift native/WritingSource.swift native/WritingDictation.swift \
  native/WritingModelOptions.swift native/WritingChatView.swift tests/WritingSplitProbe.swift -o "$root/probe"
unset OPENAI_API_KEY CODEX_API_KEY
export HOME="$root" CFFIXED_USER_HOME="$root" TEXMFVAR="$root/cache" TEXMFHOME="$root/cache"
cat > "$root/main.tex" <<'TEX'
\documentclass[11pt]{article}
\usepackage[margin=0.75in]{geometry}
\usepackage{amsmath,xcolor}
\definecolor{pine}{HTML}{096B61}
\pagestyle{empty}

\begin{document}
\begin{center}
  \textcolor{pine}{\small\sffamily\bfseries PHOTONICS}

  \medskip
  {\LARGE\bfseries Tracking an optical resonance}
\end{center}

\begin{abstract}
We study how the wavelength of a transmission peak
changes with the length of an optical cavity.
At fixed refractive index and mode number, a longer
cavity shifts the peak to a longer wavelength.
\end{abstract}

\section{Resonance condition}
For a cavity of length $L$ and refractive index $n$,
the round-trip optical path is $2nL$. A resonance
occurs when this path spans an integer number of
wavelengths,
\begin{equation}
  m \lambda = 2 n L.
  \label{eq:resonance}
\end{equation}
Here $m$ is the longitudinal mode number and
$\lambda$ is the wavelength in vacuum.

\newpage
\section{A small change in length}
At fixed $n$ and $m$, a change in the cavity length
gives $\Delta\lambda / \lambda = \Delta L / L$.
\end{document}
TEX
(cd "$root" && /Library/TeX/texbin/pdflatex -no-shell-escape -halt-on-error -interaction=nonstopmode main.tex > build.log)
"$root/probe" "$root" "$PWD/build"
