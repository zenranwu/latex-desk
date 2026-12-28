'use strict';
const fs=require('fs'),path=require('path');
function article(engine='pdflatex') {
  if(!['pdflatex','xelatex','lualatex'].includes(engine)) throw Error('Choose pdfLaTeX, XeLaTeX or LuaLaTeX.');
  const fonts=engine==='pdflatex'?'\\usepackage[T1]{fontenc}\n\\usepackage[utf8]{inputenc}':'\\usepackage{fontspec}';
  return `% !TeX program = ${engine}\n`+String.raw`\documentclass[11pt]{article}
`+fonts+'\n'+String.raw`\usepackage{graphicx}
\usepackage{amsmath,amssymb}
\usepackage{hyperref}

\title{My Paper}
\author{Author Name}
\date{\today}

\begin{document}
\maketitle

\begin{abstract}
Write your abstract here.
\end{abstract}

\section{Introduction}
Start writing here.

\end{document}
`;
}
function create(kind,target,engine) {
  if(kind==='article') {
    if(!path.isAbsolute(target||'')||path.extname(target).toLowerCase()!=='.tex')
      throw Error('Choose a new .tex file name.');
    const name=path.parse(target).name;
    if(!name||name.startsWith('.')) throw Error('Choose a visible project name.');
    const folder=path.join(path.dirname(target),name);
    fs.mkdirSync(folder);
    try {return create('tex',path.join(folder,path.basename(target)),engine);}
    catch(e){try{fs.rmdirSync(folder);}catch{};throw e;}
  }
  if(!['project','tex'].includes(kind)||!path.isAbsolute(target||'')) throw Error('Choose a location for the new document.');
  target=path.resolve(target);
  if(kind==='tex'&&path.extname(target).toLowerCase()!=='.tex') throw Error('The new document must have a .tex filename.');
  const content=article(engine);
  if(fs.existsSync(target)) throw Error('That name already exists. Choose a new name; existing files will not be replaced.');
  let file=target;
  if(kind==='project') {fs.mkdirSync(target);file=path.join(target,'main.tex');}
  try {fs.writeFileSync(file,content,{flag:'wx'});}
  catch(e){if(kind==='project')try{fs.rmdirSync(target);}catch{};throw e;}
  return {file,project:path.dirname(file),engine};
}
module.exports={article,create};
