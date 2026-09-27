'use strict';
const fs=require('fs'),path=require('path'),cp=require('child_process'),assert=require('assert/strict');
process.env.LATEX_DESK_HOME=path.resolve(__dirname,'state/Upgrade With Spaces');
const core=require('../runtime/core.cjs'),{build,plan}=require('../runtime/build.cjs');
const resources=path.resolve(__dirname,'../LaTeX Desk.app/Contents/Resources'),dir=path.resolve(__dirname,'fixtures/Revtex With Spaces');
fs.mkdirSync(dir,{recursive:true});
const root=path.join(dir,'Paper With Spaces.tex');
fs.writeFileSync(root,String.raw`\documentclass[aps,pra]{revtex4-2}
\begin{document}
\title{Local bibliography regression}
\author{Test Author}\thanks{Local author note.}
\affiliation{Test Institute}
\maketitle
\textbf{A single paragraph can contain wrapped source lines.}
Reference~\cite{regression}.\footnote{A bibliography note.}
\bibliography{references}
\end{document}
`);
fs.writeFileSync(path.join(dir,'references.bib'),'@article{regression,author={Local Author},title={Local Reference},journal={Test},year={2026},volume={1},pages={1--2}}\n');
const checks=[];
(async()=>{
 const m=core.setup(core.inspect(root),root,'isolated',resources),cached=path.join(m.userDir,'CachedProfilesData/__default__profile__');fs.mkdirSync(cached,{recursive:true});
 fs.writeFileSync(path.join(m.session,'extension-build'),'previous-app-build');
 for(const name of ['extensions.user.cache','extensions.user.en.cache','extensions.user.zh-cn.cache'])fs.writeFileSync(path.join(cached,name),'stale metadata');
 fs.writeFileSync(path.join(cached,'extensions.builtin.en.cache'),'keep builtin');
 const env={...process.env,ELECTRON_RUN_AS_NODE:'1'};
 const prepared=JSON.parse(cp.execFileSync(core.codeExecutable(),[path.join(resources,'runtime/cli.cjs'),'prepare',root,root,'isolated',resources],{encoding:'utf8',env})).result;
 assert.ok(fs.readdirSync(cached).every(n=>!n.startsWith('extensions.user')));assert.equal(fs.readFileSync(path.join(cached,'extensions.builtin.en.cache'),'utf8'),'keep builtin');
 checks.push('All localized user-extension caches removed; builtin cache kept');
 assert.ok(prepared.extensions.includes('/extension-bundles/'));const pkg=JSON.parse(fs.readFileSync(path.join(prepared.extensions,'latex-desk-0.1.0/package.json')));assert.equal(pkg.version,require('../extension/package.json').version);
 const stamp=fs.statSync(path.join(prepared.extensions,'latex-desk-0.1.0/package.json')).mtimeMs;
 cp.execFileSync(core.codeExecutable(),[path.join(resources,'runtime/cli.cjs'),'prepare',root,root,'isolated',resources],{env});
 assert.equal(fs.statSync(path.join(prepared.extensions,'latex-desk-0.1.0/package.json')).mtimeMs,stamp);checks.push('Build-specific extension bundle is immutable on repeated launch');
 const p=plan(m);assert.ok(!/\s/.test(p.aux));assert.ok(!/\s/.test(p.job));assert.equal(fs.realpathSync(p.aux),path.join(m.cache,'work'));
 const result=await build(m.manifestFile);assert.equal(result.state,'success',JSON.stringify(result));
 // latexmk 4.77 can warn about the canonical symlink path even though BibTeX
 // receives a relative database name. Check actual bibliography completion.
 assert.doesNotMatch(fs.readFileSync(path.join(p.aux,p.job+'.blg'),'utf8'),/I couldn't open|error messages?\)/i);
 assert.match(fs.readFileSync(path.join(p.aux,p.job+'.bbl'),'utf8'),/Local Reference|Local reference/);
 assert.ok(fs.readdirSync(m.output,{withFileTypes:true}).every(e=>e.isFile()));checks.push('RevTeX, notes and BibTeX compile with spaced source/project/app-data paths and flat output');
 core.atomic(path.join(core.HOME,'recents.json'),[{root:'/test/Alpha/main.tex',name:'main',project:'/test/Alpha'},{root:'/test/Beta/main.tex',name:'main',project:'/test/Beta'}]);
 assert.deepEqual(core.recentProjects().map(r=>r.name),['Alpha','Beta']);checks.push('Old main.tex recent entries display distinct project folder names');
 fs.writeFileSync(path.join(__dirname,'upgrade-regression-report.json'),JSON.stringify({date:new Date().toISOString(),checks,result},null,2));console.log(checks.length+' upgrade / RevTeX checks passed');
})().catch(e=>{console.error(e);process.exitCode=1;});
