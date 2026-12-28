'use strict';
// macOS desktop smoke test. All app data, fixtures and consent are disposable.
const fs = require('node:fs');
const path = require('node:path');
const cp = require('node:child_process');
const readline = require('node:readline');
const assert = require('node:assert/strict');
const {once} = require('node:events');
const {setTimeout:delay} = require('node:timers/promises');
const base = fs.mkdtempSync('/private/tmp/desk-window-');
Object.assign(process.env, {HOME: base, CFFIXED_USER_HOME: base, CODEX_HOME: path.join(base,'codex'),
  LATEX_DESK_HOME: path.join(base,'state')});
const {inspect,hash,atomic} = require('../runtime/core.cjs');
const bundle = process.argv[2] || path.resolve(__dirname,'../LaTeX Desk.app');
const app = path.join(bundle,'Contents/MacOS/LaTeXDesk');
const cli = path.join(bundle,'Contents/Resources/runtime/latex-desk-mcp');
const processes = new Set();
function launch(exe, args) {
  const p = cp.spawn(exe,args,{stdio:['pipe','pipe','inherit']});
  processes.add(p);
  p.on('exit',()=>processes.delete(p));
  return p;
}
function fixture(name, grant) {
  const dir = path.join(base,name);
  const root = path.join(dir,'main.tex');
  fs.mkdirSync(path.join(dir,'parts'),{recursive:true});
  fs.writeFileSync(root,'\\documentclass{article}\n\\begin{document}\nInitial draft.\\input{parts/chapter}\n\\end{document}\n');
  fs.writeFileSync(path.join(dir,'parts/chapter.tex'),'Chapter marker. Text text.\nText text.\n');
  fs.writeFileSync(path.join(dir,'private.tex'),'Unrelated draft.');
  fs.symlinkSync(path.join(dir,'private.tex'),path.join(dir,'outside.tex'));
  const dirState = path.join(process.env.LATEX_DESK_HOME,'projects',hash(root));
  atomic(path.join(dirState,'project.json'),{root,approved:true,configurationKey:inspect(root).configurationKey});
  if (grant) atomic(path.join(dirState,'mcp-access'),root);
  return root;
}
async function until(probe, timeout=30000) {
  for (let end=Date.now()+timeout;Date.now()<end;await delay(200)) {
    const value = await probe();
    if (value) return value;
  }
  throw Error('Timed out waiting for desktop. Fixture: '+base);
}
async function main() {
  const server = launch(cli,[]);
  const replies = readline.createInterface({input:server.stdout});
  let id=0;
  async function rpc(method,params) {
    const next = once(replies,'line',{signal:AbortSignal.timeout(12000)});
    server.stdin.write(JSON.stringify({jsonrpc:'2.0',method,id:++id,params})+'\n');
    const res = JSON.parse((await next)[0]);
    assert.equal(res.id,id);
    assert.ok(!res.error);
    return res.result;
  }
  async function call(name,args={}) {
    const r=await rpc('tools/call',{name,arguments:args});
    if (r.isError) throw Error(r.content[0].text);
    return r.structuredContent;
  }
  assert.equal((await rpc('initialize',{protocolVersion:'2025-06-18'})).protocolVersion,'2025-06-18');
  server.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');
  assert.equal((await rpc('tools/list',{})).tools.length,8);
  const list = async()=> (await call('list_documents')).documents;
  assert.deepEqual(await list(),[]);
  const root=fixture('Paper A 中文',true);
  const first=launch(app,['--open',root]);
  const paper=await until(async()=> (await list()).find(d=>d.root===root));
  assert.deepEqual(paper.files,['main.tex','parts/chapter.tex']);
  const doc={documentId:paper.documentId}, source={...doc,path:'main.tex'};
  const status=async expected=>until(async()=>{
    const state=await call('pdf_status',doc);
    if (state.state==='building') return false;
    assert.equal(state.state,expected,JSON.stringify(state));return state;
  });
  await status('success');
  console.log('Connected and compiled isolated manuscript');
  const hidden=fixture('Paper B',false);
  const denied=launch(app,['--open',hidden]);
  await until(()=>fs.existsSync(path.join(base,'Paper B/main.pdf')));
  assert.equal((await list()).length,1);
  denied.kill();
  const other=fixture('Paper C',true);
  const another=launch(app,['--open',other]);
  await until(async()=> (await list()).length===2);
  const read=()=>call('read_source',source);
  const initial=await read();
  assert.equal(initial.text,fs.readFileSync(root,'utf8'));
  await assert.rejects(call('read_source',{...doc,path:'../private.tex'}),/not part/);
  await assert.rejects(call('read_source',{...doc,path:'private.tex'}),/not part/);
  await assert.rejects(call('read_source',{...doc,path:'outside.tex'}),/not part/);
  const edit=(revision,oldText,newText)=>call('edit_source',{...source,revision,edits:[{oldText,newText}]});
  await assert.rejects(edit(initial.revision,'document','unrelated'),/more than once/);
  const result=await edit(initial.revision,'Initial draft','Updated manuscript');
  assert.equal(result.saved,true);
  assert.match((await read()).text,/Updated manuscript/);
  assert.match(fs.readFileSync(other,'utf8'),/Initial draft/);
  await assert.rejects(edit(initial.revision,'Updated manuscript','Stale'),/changed/);
  assert.equal((await status('success')).upToDate,true);
  assert.match((await call('read_pdf',{...doc,page:1})).text,/Updated manuscript/);
  console.log('Verified native buffer edit, preview text, stale revision and same-name isolation');
  const chapterRef={...doc,path:'parts/chapter.tex'};
  await call('show_source',{...chapterRef,line:2,select:'Text text'});
  const chosen=await call('read_source',doc);
  assert.equal(chosen.selection,'Text text');
  const selectionEdit={...chapterRef,revision:chosen.revision,selectionId:chosen.selectionId,newText:'Highlighted passage',build:false};
  await call('show_source',{...chapterRef,line:1,select:'Text text'});
  await assert.rejects(call('edit_selection',selectionEdit),/selection changed/);
  await call('show_source',{...chapterRef,line:2,select:'Text text'});
  await call('edit_selection',selectionEdit);
  assert.equal((await call('read_source',doc)).text,'Chapter marker. Text text.\nHighlighted passage.\n');
  console.log('Verified changes to selection and repeated passages');
  const chapter=await call('read_source',doc);
  assert.equal(chapter.path,'parts/chapter.tex');
  await call('edit_source',{...doc,path:chapter.path,revision:chapter.revision,edits:[{oldText:'Chapter marker',newText:'Revised section'}],build:false});
  await status('outdated');
  await call('build_pdf',doc);
  await status('success');
  assert.match((await call('read_pdf',{...doc,page:1})).text,/Revised section/);
  await edit(result.revision,'Updated manuscript','\\UndefinedDeskCommand');
  const failure=await status('failed');
  assert.ok(failure.build.errors.length>0);
  assert.match((await call('read_pdf',{...doc,page:1})).text,/Updated manuscript/);
  await edit((await read()).revision,'\\UndefinedDeskCommand','Fixed manuscript');
  await status('success');
  await call('show_source',{...source,line:3});
  const fresh=await read();
  fs.appendFileSync(root,'% outside change\n');
  await assert.rejects(edit(fresh.revision,'Fixed manuscript','Overwritten'),/changed|changes/);
  assert.match(fs.readFileSync(root,'utf8'),/outside change/);
  console.log('Verified chapter, build, failure, last-good preview, recovery and external edits');
  first.kill();
  another.kill();
  await until(async()=> (await list()).length===0);
  await assert.rejects(read(),/closed|disabled/);
  const reopened=launch(app,['--open',root]);
  const latest=await until(async()=> (await list())[0]);
  assert.equal(latest.root,root);
  assert.notEqual(latest.documentId,doc.documentId);
  await assert.rejects(read(),/closed|disabled/);
  await until(async()=> (await call('pdf_status',{documentId:latest.documentId})).state==='success');
  reopened.kill();
  console.log('Verified closed windows, persisted grant and invalidation of previous window IDs');
}
main().then(()=>{process.exitCode=0;},error=>{console.error(error);process.exitCode=1;}).finally(async()=>{
  for (const p of processes) p.kill();
  await delay(800);
  if (!process.exitCode) fs.rmSync(base,{recursive:true,force:true});
});
