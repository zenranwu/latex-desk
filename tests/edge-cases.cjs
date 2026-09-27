'use strict';
const fs=require('fs'),path=require('path'),assert=require('assert/strict'),vm=require('vm');
process.env.LATEX_DESK_HOME=path.resolve(__dirname,'edge-state');
const core=require('../runtime/core.cjs'),{build,plan}=require('../runtime/build.cjs');
const resources=path.resolve(__dirname,'../LaTeX Desk.app/Contents/Resources');
const dir=path.join(__dirname,'fixtures/Existing Recipe');fs.mkdirSync(path.join(dir,'.vscode'),{recursive:true});
const root=path.join(dir,'Chosen Root.tex');
fs.writeFileSync(root,'% !LW recipe = Author XeLaTeX\n\\documentclass{article}\n\\begin{document}\nExisting author recipe stays in control.\n\\end{document}\n');
const settings={
 'latex-workshop.latex.outDir':'%DIR%/author-output',
 'latex-workshop.latex.recipes':[{name:'Wrong default',tools:['never-run']},{name:'Author XeLaTeX',tools:['author-engine']}],
 'latex-workshop.latex.tools':[{name:'never-run',command:'/usr/bin/false',args:[]},{name:'author-engine',command:'/Library/TeX/texbin/latexmk',args:['-xelatex','-synctex=1','-interaction=nonstopmode','-outdir=%OUTDIR%','%DOC%'],env:{DESK_AUTHOR_ENV:'kept'}}]
};
const config=path.join(dir,'.vscode/settings.json');fs.writeFileSync(config,JSON.stringify(settings,null,2));const initial=fs.readFileSync(config);
let checks=[];const check=(name,fn)=>{fn();checks.push(name);};
async function main(){
 const m=core.setup(core.inspect(root),root,'existing',resources);
 check('New descriptors do not grant project consent',()=>assert.equal(m.approved,false));
 check('Magic recipe selects the author engine',()=>assert.match(plan(m).engine,/Author XeLaTeX/));
 check('Recipe environment retained',()=>assert.equal(plan(m).steps[0].env.DESK_AUTHOR_ENV,'kept'));
 const result=await build(m.manifestFile);check('Existing author recipe builds locally',()=>assert.equal(result.state,'success',JSON.stringify(result)));
 check('Author configuration unchanged byte for byte',()=>assert.deepEqual(fs.readFileSync(config),initial));
 const good=fs.readFileSync(m.final),preview=fs.readFileSync(m.preview);
 const broken={...m,recipe:'Deliberate failure',settings:{...settings,'latex-workshop.latex.recipes':[{name:'Deliberate failure',tools:['fail']}],'latex-workshop.latex.tools':[{name:'fail',command:process.execPath,args:['-e','require("fs").writeFileSync(process.argv[1],"invalid test PDF");process.exit(2)',m.final]}]}};
 core.atomic(m.manifestFile,broken);const failure=await build(m.manifestFile);
 check('Failed custom recipe reports failure',()=>assert.equal(failure.state,'failed'));
 check('Failed custom recipe restores its overwritten final',()=>assert.deepEqual(fs.readFileSync(m.final),good));
 check('Failed custom recipe keeps previous preview',()=>assert.deepEqual(fs.readFileSync(m.preview),preview));
 const syncFile=m.preview.slice(0,-4)+'.synctex.gz',sync=fs.readFileSync(syncFile);
 const overwritesPreview={...broken,settings:{...broken.settings,'latex-workshop.latex.tools':[{name:'fail',command:process.execPath,args:['-e','const fs=require("fs");fs.writeFileSync(process.argv[1],"invalid PDF");fs.writeFileSync(process.argv[2],"invalid SyncTeX");process.exit(2)',m.preview,syncFile]}]}};
 core.atomic(m.manifestFile,overwritesPreview);const failedPreview=await build(m.manifestFile);
 check('Author recipe failure restores flat preview and its matching SyncTeX',()=>{
  assert.equal(failedPreview.state,'failed');assert.deepEqual(fs.readFileSync(m.preview),preview);assert.deepEqual(fs.readFileSync(syncFile),sync);assert.deepEqual(fs.readFileSync(m.final),good);
 });
 core.atomic(m.manifestFile,m);
 for(const trusted of [false,true]){
  let compiled=false,informed=false;const mod={exports:{}};
  const fake={workspace:{isTrusted:trusted,getConfiguration:()=>({get:()=>m.manifestFile})},window:{showInformationMessage:()=>{informed=true;}}};
  vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../extension/extension.cjs'),'utf8'),{module:mod,require:name=>{if(name==='vscode')return fake;if(name.includes('build.cjs'))compiled=true;return require(name);},clearTimeout,setTimeout});
  await mod.exports.activate({subscriptions:[]});
  check(trusted?'No app consent means no auto-build':'Untrusted workspace means no auto-build',()=>{assert.equal(compiled,false);if(trusted)assert.equal(informed,true);});
 }
 // Existing root declarations are followed through an include without braces.
 const nested=path.join(dir,'chapter.tex');fs.writeFileSync(nested,'Just a test chapter.\n');
 fs.writeFileSync(root,'\\documentclass{article}\n\\begin{document}\n\\input chapter\n\\end{document}\n');
 check('Unbraced input root discovery',()=>assert.ok(core.includes(root,nested)));
 const cycleA=path.join(dir,'cycle-a.tex'),cycleB=path.join(dir,'cycle-b.tex');
 fs.writeFileSync(cycleA,'% !TeX root = cycle-b.tex\n');fs.writeFileSync(cycleB,'% !TeX root = cycle-a.tex\n');
 check('Circular root declarations fail explicitly',()=>assert.throws(()=>core.declaredRoot(cycleA),/Circular/));
 fs.writeFileSync(path.join(__dirname,'edge-report.json'),JSON.stringify({passed:checks.length,checks},null,2));console.log(checks.length+' edge-case checks passed.');
}
main().catch(e=>{console.error(e);process.exitCode=1;});
