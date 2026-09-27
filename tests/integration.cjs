'use strict';
const fs=require('fs'),path=require('path'),assert=require('assert/strict'),cp=require('child_process');
process.env.LATEX_DESK_HOME=path.resolve(process.env.LATEX_DESK_TEST_STATE||path.join(__dirname,'state'));
const core=require('../runtime/core.cjs'),{build,plan}=require('../runtime/build.cjs');
const dir=path.resolve(process.env.LATEX_DESK_TEST_FIXTURES||path.join(__dirname,'fixtures')), resources=path.resolve(__dirname,'../LaTeX Desk.app/Contents/Resources');
fs.mkdirSync(dir,{recursive:true});
function put(name,text){const p=path.join(dir,name);fs.mkdirSync(path.dirname(p),{recursive:true});fs.writeFileSync(p,text);return p;}
const bib='@article{desk2026, author={Ada Author}, title={A Local Test}, journal={Test Journal}, year={2026}, volume={1}, pages={1--3}}\n';
const a=put('Alpha Paper/Article Draft.tex',String.raw`\documentclass{article}
\usepackage{hyperref}
\title{Alpha: Local Writing Test}
\author{Test Author}
\begin{document}
\maketitle
\section{First page}\label{sec:first}
Alpha source marker. See Section~\ref{sec:second} and reference~\cite{desk2026}.
\include{chapters/shared}
\bibliographystyle{plain}
\bibliography{references}
\end{document}
`);
const as=put('Alpha Paper/chapters/shared.tex',String.raw`% !TeX root = ../Article Draft.tex
\newpage
\section{Second page}\label{sec:second}
This ALPHA second page maps back to this source line.
A deliberately independent source file for reverse SyncTeX.
\newpage
\section{Third page}
Alpha reading position can be restored on page three.
`);
put('Alpha Paper/references.bib',bib);
const b=put('Beta Paper 空格/Study Notes.tex',String.raw`% !TeX program = xelatex
\documentclass{article}
\usepackage{fontspec}
\usepackage[backend=biber,style=numeric]{biblatex}
\addbibresource{references.bib}
\begin{document}
\section{Beta first page}\label{first}
BETA local-only test. Citation~\cite{desk2026}. See Section~\ref{second}.
\include{chapters/shared}
\printbibliography
\end{document}
`);
const bs=put('Beta Paper 空格/chapters/shared.tex',String.raw`% !TeX root = ../Study Notes.tex
\newpage
\section{Beta second page}\label{second}
Beta has a different shared chapter from Alpha.
\newpage
\section{Beta third page}
Independent window and independent reading position.
`);
put('Beta Paper 空格/references.bib',bib);
const c=put('Two Roots/First.tex',String.raw`\documentclass{article}
\begin{document}
Lua first root with its own cache.
\setcounter{section}{2}
\include{common}
\end{document}
`);
const d=put('Two Roots/Second.tex',String.raw`\documentclass{article}
\begin{document}
Lua second independent root with its own cache.
\setcounter{section}{5}
\include{common}
\end{document}
`);
put('Two Roots/common.tex',String.raw`\section{Shared source}\label{common}
The same include filename must keep independent auxiliary files.
`);
put('Two Roots/.latexmkrc','$pdf_mode = 4;\n$out_dir = "author-output";\n');
put('Two Roots/.vscode/settings.json','{ // author comment\n "latex-workshop.latex.autoBuild.run":"onSave", "editor.fontSize":17, }');
const report={date:new Date().toISOString(),checks:[],projects:[]};
const check=(name,fn)=>{fn();report.checks.push(name);};
async function main(){
 check('JSONC strings/comments/trailing commas',()=>assert.deepEqual(core.jsonc('{"url":"https://test/a,}", /*x*/ "a":[1,],}'),{url:'https://test/a,}',a:[1]}));
 check('Explicit subfile roots with spaces',()=>assert.equal(core.inspect(as).candidates[0],a));
 check('Independent roots require choice',()=>assert.equal(core.inspect(path.dirname(c)).candidates.length,2));
 const manifests=[a,b,c,d].map(root=>core.setup(core.inspect(root),root,'isolated',resources));
 check('Separate sessions and caches, including roots in one folder',()=>{assert.equal(new Set(manifests.map(m=>m.session)).size,4);assert.equal(new Set(manifests.map(m=>m.cache)).size,4);});
 const before=fs.readFileSync(path.join(path.dirname(c),'.latexmkrc'),'utf8');
 const results=await Promise.all(manifests.map(m=>build(m.manifestFile)));
 for(let i=0;i<results.length;i++){
  const m=manifests[i],r=results[i];
  check('Real build '+path.basename(m.root),()=>assert.equal(r.state,'success',JSON.stringify(r)));
  check('Published PDF equals successful preview '+i,()=>assert.deepEqual(fs.readFileSync(m.final),fs.readFileSync(m.preview)));
  check('SyncTeX exists '+i,()=>assert.equal(r.synctex,true));
  check('Output is flat and private cache stays outside the manuscript '+i,()=>{
   assert.equal(path.dirname(m.preview),path.join(path.dirname(m.root),'output'));
   assert.ok(m.cache.startsWith(m.session+path.sep));
   assert.ok(fs.readdirSync(path.dirname(m.preview),{withFileTypes:true}).every(e=>e.isFile()));
   assert.ok(fs.existsSync(path.join(m.output,path.parse(m.root).name+'.aux')));
  });
  const file=i===0?as:i===1?bs:m.root,line=i<2?4:3;
  const forward=cp.execFileSync(m.tex+'/synctex',['view','-i',`${line}:1:${file}`,'-o',m.preview],{encoding:'utf8'});
  const page=forward.match(/^Page:(.+)$/m)?.[1],x=forward.match(/^x:(.+)$/m)?.[1],y=forward.match(/^y:(.+)$/m)?.[1];
  check('Forward SyncTeX '+i,()=>assert.ok(page&&x&&y,forward));
  const reverse=cp.execFileSync(m.tex+'/synctex',['edit','-o',`${page}:${x}:${y}:${m.preview}`],{encoding:'utf8'});
  check('Reverse SyncTeX '+i,()=>assert.ok(reverse.includes('Input:'+file),reverse));
  report.projects.push({root:m.root,session:m.session,cache:m.cache,result:r,forward,reverse});
 }
 check('Author rc not modified',()=>assert.equal(fs.readFileSync(path.join(path.dirname(c),'.latexmkrc'),'utf8'),before));
 check('LuaLaTeX selected by rc',()=>assert.match(fs.readFileSync(path.join(manifests[2].cache,'work/First.log'),'utf8'),/LuaHBTeX/));
 check('Same-directory include caches contain independent cross references',()=>{
  const first=fs.readFileSync(path.join(manifests[2].cache,'work/common.aux'),'utf8');
  const second=fs.readFileSync(path.join(manifests[3].cache,'work/common.aux'),'utf8');
  assert.match(first,/newlabel\{common\}\{\{3\}/);assert.match(second,/newlabel\{common\}\{\{6\}/);
  const out=manifests[2].output,files=fs.readdirSync(out);
  const a=files.find(f=>f.startsWith('First.'+manifests[2].id.slice(0,8)+'.common-')&&f.endsWith('.aux'));
  const b=files.find(f=>f.startsWith('Second.'+manifests[3].id.slice(0,8)+'.common-')&&f.endsWith('.aux'));
  assert.ok(a&&b&&a!==b);assert.equal(fs.readFileSync(path.join(out,a),'utf8'),first);assert.equal(fs.readFileSync(path.join(out,b),'utf8'),second);
 });
 check('XeLaTeX selected by magic comment',()=>assert.match(fs.readFileSync(path.join(plan(manifests[1]).aux,plan(manifests[1]).job+'.log'),'utf8'),/XeTeX/));
 check('BibTeX resolved reference',()=>assert.match(fs.readFileSync(path.join(plan(manifests[0]).aux,plan(manifests[0]).job+'.bbl'),'utf8'),/A Local Test|A local test/));
 check('Biber resolved reference',()=>assert.match(fs.readFileSync(path.join(plan(manifests[1]).aux,plan(manifests[1]).job+'.bbl'),'utf8'),/A Local Test/));
 const ma=manifests[0],final=fs.readFileSync(ma.final),preview=fs.readFileSync(ma.preview),source=fs.readFileSync(as,'utf8');
 put('Alpha Paper/chapters/shared.tex',source+'\n\\UndefinedDeskCommand\n');
 const failed=await build(ma.manifestFile);
 check('Compile error reported with source location',()=>{assert.equal(failed.state,'failed');assert.ok(failed.errors.some(e=>e.file===as),JSON.stringify(failed));});
 check('Failed build preserves final PDF',()=>assert.deepEqual(fs.readFileSync(ma.final),final));
 check('Failed build preserves preview',()=>assert.deepEqual(fs.readFileSync(ma.preview),preview));
 put('Alpha Paper/chapters/shared.tex',source);
 const recovered=await build(ma.manifestFile);check('Corrected document rebuilds',()=>assert.equal(recovered.state,'success'));
 const reopen=core.setup(core.inspect(a),a,'isolated',resources);
 check('Reopen retains project identity and state paths',()=>{assert.equal(reopen.session,ma.session);assert.equal(reopen.workspace,ma.workspace);});
 check('Existing configuration mode retains author output',()=>assert.equal(plan({...manifests[2],mode:'existing'}).pdf,path.join(path.dirname(c),'author-output/First.pdf')));
 fs.writeFileSync(path.join(__dirname,'integration-report.json'),JSON.stringify(report,null,2));
 console.log(JSON.stringify({passed:report.checks.length,projects:report.projects.map(p=>p.root)},null,2));
}
main().catch(e=>{console.error(e);fs.writeFileSync(path.join(__dirname,'integration-failure.json'),JSON.stringify({error:e.message,report},null,2));process.exitCode=1;});
