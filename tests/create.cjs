'use strict';
const fs=require('fs'),path=require('path'),assert=require('assert/strict');
process.env.LATEX_DESK_HOME=path.join(__dirname,'edge-state');
const {create}=require('../runtime/create.cjs'),core=require('../runtime/core.cjs'),{build}=require('../runtime/build.cjs');
const dir=fs.mkdtempSync(path.join(__dirname,'fixtures/New Writing ')),resources=path.resolve(__dirname,'../LaTeX Desk.app/Contents/Resources');
const report={date:new Date().toISOString(),directory:dir,checks:[]};
const check=(name,fn)=>{fn();report.checks.push(name);};
(async()=>{
 for(const [kind,name,engine] of [['project','New Project 空格','pdflatex'],['tex','New Article.tex','xelatex'],['tex','Lua Draft.tex','lualatex']]){
  const target=path.join(dir,name),result=create(kind,target,engine),source=fs.readFileSync(result.file,'utf8');
  check('Created '+kind+' '+engine,()=>{assert.equal(core.inspect(result.file).candidates[0],result.file);assert.match(source,new RegExp('program = '+engine));});
  check('Creation does not generate PDF or configuration '+engine,()=>{assert.equal(fs.existsSync(result.file.replace(/\.tex$/,'.pdf')),false);if(kind==='project')assert.deepEqual(fs.readdirSync(target),['main.tex']);});
  check('Duplicate names never overwrite '+engine,()=>{assert.throws(()=>create(kind,target,engine),/already exists/);assert.equal(fs.readFileSync(result.file,'utf8'),source);});
  const m=core.setup(core.inspect(result.file),result.file,'isolated',resources);
  check('New documents still require consent '+engine,()=>assert.equal(m.approved,false));
  const built=await build(m.manifestFile);check('New template compiles with '+engine,()=>{assert.equal(built.state,'success',JSON.stringify(built));assert.equal(built.synctex,true);});
 }
 check('Invalid extension rejected',()=>assert.throws(()=>create('tex',path.join(dir,'file.pdf'),'pdflatex'),/\.tex/));
 check('Invalid engine rejected before creating a file',()=>{const p=path.join(dir,'Bad.tex');assert.throws(()=>create('tex',p,'bad'),/Choose/);assert.equal(fs.existsSync(p),false);});
 check('Relative destination rejected',()=>assert.throws(()=>create('project','relative','pdflatex'),/location/));
 fs.writeFileSync(path.join(__dirname,'create-report.json'),JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify({passed:report.checks.length,directory:dir}));
})().catch(e=>{console.error(e);process.exitCode=1;});
