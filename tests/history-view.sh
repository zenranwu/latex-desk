#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-history-view.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build "$root/home" "$root/desk" "$root/project"
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
    native/DeskHistory.swift tests/HistoryViewProbe.swift -o "$root/probe"
export HOME="$root/home" CFFIXED_USER_HOME="$root/home" LATEX_DESK_HOME="$root/desk"
node - "$root" <<'NODE'
const fs = require('node:fs');
const {History} = require('./runtime/history.cjs');
// Space out the synthetic revisions without waiting between captures.
let stamp = new Date(2026, 10, 5, 9, 11, 4).getTime();
global.Date = class extends Date {
  static now() { return stamp; }
  constructor(...args) { super(...(args.length ? args : [stamp])); }
};
const folder = process.argv[2], project = folder + '/project', session = folder + '/desk';
const manifest = {project, session, root: project + '/main.tex', approved:true, name: 'Wave transport in layered media'};
fs.writeFileSync(session + '/project.json', JSON.stringify(manifest));
const store = new History(manifest), bib = project + '/works.bib';
const base = String.raw`\documentclass[11pt]{article}
\usepackage{amsmath,graphicx}
\usepackage[margin=25mm]{geometry}
\usepackage{booktabs}

\title{Wave transport in layered media}
\author{Laboratory for Optical Materials}
\date{}

\begin{document}
\maketitle

\begin{abstract}
We study wave propagation through a periodic array of thin films.
The transmission spectrum depends on the layer thickness.
We compare the model with a reference sample at normal incidence.
\end{abstract}

\section{Introduction}
A wave incident on an interface is partially reflected and transmitted.
Multiple internal reflections lead to a series of resonances.
Here we derive the transfer matrix for a single period and compare
the calculated spectrum with measurements from a multilayer stack.

\section{Methods}
\subsection{Transfer matrix}
For a layer of thickness $d$, the phase shift is
\begin{equation}
  \delta = \frac{2\pi n d}{\lambda} \cos\theta.
\end{equation}
The field at the second interface follows from the matrix product.
% 校对示例
\section{Results}
The first band gap appears near the design wavelength.
\end{document}
`;
(async()=>{
  fs.writeFileSync(bib, '% Bibliography\n');
  fs.writeFileSync(manifest.root, base);
  await store.capture('Project opened');
  stamp += 12 * 60000;
  fs.writeFileSync(bib, '% Revised bibliography\n');
  fs.writeFileSync(manifest.root, base.replace('first band gap', 'lowest band gap'));
  const named = await store.capture('Saved main.tex');
  await store.label(named.id, 'First complete draft');
  stamp += 7 * 60000;
  fs.unlinkSync(bib);
  await store.capture('External edit');
  stamp += 5 * 60000;
  const update = (await store.content(named.id, 'main.tex')).replace('wave propagation', 'coherent wave propagation');
  fs.writeFileSync(manifest.root, update);
  await store.capture('Autosaved main.tex');
  stamp += 2 * 60000;
  fs.writeFileSync(manifest.root, update.replace('layer thickness.', 'optical thickness of each layer.')
    .replace('A wave incident', 'A plane wave incident').replace('校对示例', '中文校对示例'));
  await store.capture('Autosaved main.tex');
})();
NODE
"$root/probe" "$root" "$PWD/build/history-preview.png"
