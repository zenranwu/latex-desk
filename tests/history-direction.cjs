'use strict';
const fs=require('fs'),path=require('path'),vm=require('vm'),assert=require('assert/strict');
process.env.LATEX_DESK_HOME=path.join(__dirname,'state/history-direction');
const {History}=require('../runtime/history.cjs');
const project=path.join(__dirname,'fixtures/History Direction'),session=path.join(process.env.LATEX_DESK_HOME,'projects/direction');
const checks=[];
function check(name,fn){fn();checks.push(name);}
// Execute the product webview script with a small DOM/VS Code bridge, without a browser dependency.
class Element {
 constructor(tag){this.tagName=tag;this.children=[];this.listeners={};this.value='';this.textContent='';}
 append(...nodes){this.children.push(...nodes);}
 replaceChildren(...nodes){this.children=nodes;this.textContent='';}
 setAttribute(name,value){this[name]=value;}
 addEventListener(name,fn){this.listeners[name]=fn;}
 fire(name){return this.listeners[name]?.();}
}
function webview(versions,state){
 const nodes=new Map(),messages=[],events={};let persisted;
 const el=id=>{if(!nodes.has(id))nodes.set(id,new Element('div'));return nodes.get(id);};
 const html=fs.readFileSync(path.join(__dirname,'../extension/history.html'),'utf8');
 const script=html.match(/<script nonce="__NONCE__">([\s\S]*?)<\/script>/)[1];
 vm.runInNewContext(script,{document:{getElementById:el,createElement:tag=>new Element(tag)},window:{addEventListener:(name,fn)=>events[name]=fn},acquireVsCodeApi:()=>({getState:()=>state,setState:value=>persisted=value,postMessage:value=>messages.push(value)})});
 const update=value=>events.message({data:{type:'state',versions:value}});update(versions);
 return {el,messages,update,state:()=>persisted};
}
async function run(){
 fs.rmSync(project,{recursive:true,force:true});fs.rmSync(process.env.LATEX_DESK_HOME,{recursive:true,force:true});fs.mkdirSync(project,{recursive:true});
 const root=path.join(project,'main.tex'),m={id:'direction',project,root,session,resources:path.resolve(__dirname,'..')};
 fs.writeFileSync(root,'Old draft with a sentence to remove.\n');fs.writeFileSync(path.join(project,'removed.tex'),'Old appendix.');
 const store=new History(m),older=await store.capture('Old draft');
 fs.writeFileSync(root,'New draft with a sentence added.\n');fs.unlinkSync(path.join(project,'removed.tex'));fs.writeFileSync(path.join(project,'added.tex'),'New appendix.');
 const newer=await store.capture('New draft'),versions=await store.list();
 const sourceBefore=fs.readFileSync(root),historyBefore=JSON.stringify(await store.list());
 for(const reverse of [false,true]){
  const ui=webview(versions,{selected:reverse?newer.id:older.id,target:reverse?older.id:newer.id});
  check('Webview file kinds stay chronological, reverse='+reverse,()=>assert.deepEqual(ui.el('files').children.map(row=>[row.children[1].textContent,row.children[0].textContent]),[['added.tex','Added'],['main.tex','Modified'],['removed.tex','Deleted']]));
  for(const row of ui.el('files').children)row.children[2].children[0].fire('click');
  check('Webview comparison messages use older → newer, reverse='+reverse,()=>{for(const msg of ui.messages.filter(x=>x.type==='compare')){assert.equal(msg.before,older.id);assert.equal(msg.after,newer.id);}});
  check('Webview displays both comparison endpoints, reverse='+reverse,()=>{assert.match(ui.el('direction').children[0].textContent,/^From \(older\):/);assert.match(ui.el('direction').children[1].textContent,/^To \(newer\):/);});
  ui.el('snapshotFiles').children[0].children[1].children[0].fire('click');
  check('Read-only browsing retains selected snapshot, reverse='+reverse,()=>assert.equal(ui.messages.at(-1).before,reverse?newer.id:older.id));
 }
 const same=webview(versions,{selected:newer.id,target:'latest'});
 check('Same-version comparison is explicit',()=>{assert.match(same.el('summary').textContent,/Same version selected/);assert.equal(same.el('files').children.length,0);});
 const forced=await store.capture('Named checkpoint',undefined,true);
 const unchanged=webview(await store.list(),{selected:newer.id,target:forced.id});
 check('Different snapshots with identical content remain distinguishable',()=>assert.equal(unchanged.el('summary').textContent,'No source changes between these versions.'));
 const backwardClock=versions.map(v=>({...v,created:v.id===older.id?'2030-01-01T00:00:00Z':'2020-01-01T00:00:00Z'}));
 const clockUI=webview(backwardClock,{selected:newer.id,target:older.id});clockUI.el('files').children[0].children[2].children[0].fire('click');
 check('Capture order survives wall-clock rollback',()=>assert.equal(clockUI.messages.at(-1).before,older.id));
 const latestUI=webview(versions,{selected:older.id,target:'latest'});latestUI.update(await store.list());latestUI.el('files').children[0].children[2].children[0].fire('click');
 check('Latest saved target follows new snapshots',()=>assert.equal(latestUI.messages.at(-1).after,forced.id));
 const switched=webview(versions,{selected:older.id,target:older.id});switched.el('versions').children[0].fire('click');switched.el('files').children[0].children[2].children[0].fire('click');
 check('Selecting the newer list item keeps chronological comparison',()=>{assert.equal(switched.state().selected,newer.id);assert.equal(switched.messages.at(-1).before,older.id);});
 switched.el('target').value=newer.id;switched.el('target').fire('change');
 check('Changing the target can report the same version explicitly',()=>assert.match(switched.el('summary').textContent,/Same version selected/));
 const calls=[],commands={},context={subscriptions:[]};let receive;
 const disposable={dispose(){}};
 const vscode={StatusBarAlignment:{Left:1},ViewColumn:{One:1,Beside:2},RelativePattern:class {},Uri:{from:value=>value},
  commands:{registerCommand:(name,fn)=>{commands[name]=fn;return disposable;},executeCommand:async(...args)=>calls.push(args)},
  workspace:{registerTextDocumentContentProvider:()=>disposable,onDidSaveTextDocument:()=>disposable,createFileSystemWatcher:()=>({...disposable,onDidChange:()=>disposable,onDidCreate:()=>disposable,onDidDelete:()=>disposable})},
  window:{createStatusBarItem:()=>({...disposable,show(){}}),showWarningMessage:message=>{throw Error(message);},showErrorMessage:message=>calls.push(['error',message]),showTextDocument:async uri=>calls.push(['open',uri]),
   createWebviewPanel:()=>({...disposable,webview:{postMessage:async()=>{},onDidReceiveMessage:fn=>{receive=fn;}},onDidDispose(){}})}};
 const installed=require('../extension/history.cjs').install(vscode,context,m);await installed.ready;await installed.show();
 for(const reverse of [false,true])for(const file of ['main.tex','added.tex','removed.tex']){
  await receive({type:'compare',before:reverse?newer.id:older.id,after:reverse?older.id:newer.id,file});
  const call=calls.at(-1);
  check('Native diff has old original / new modified for '+file+', reverse='+reverse,()=>{assert.equal(call[0],'vscode.diff');assert.equal(call[1].query,older.id);assert.equal(call[2].query,newer.id);assert.match(call[3],/ → /);});
 }
 await receive({type:'open',before:newer.id,file:'main.tex'});
 check('Native read-only open still uses selected version',()=>{assert.equal(calls.at(-1)[0],'open');assert.equal(calls.at(-1)[1].query,newer.id);});
 await receive({type:'compare',before:newer.id,after:newer.id,file:'main.tex'});
 check('Native same-version request does not open an empty diff',()=>assert.equal(calls.at(-1)[0],'error'));
 check('Comparison leaves manuscript bytes and snapshots intact',()=>assert.deepEqual(fs.readFileSync(root),sourceBefore));
 assert.equal(JSON.stringify((await store.list()).filter(v=>v.id!==forced.id)),historyBefore);
 context.subscriptions.forEach(value=>value.dispose());
 fs.writeFileSync(path.join(__dirname,'state/history-direction/report.json'),JSON.stringify({passed:checks.length,checks},null,2));
 console.log(checks.length+' history direction checks passed.');
}
run().catch(error=>{console.error(error);process.exitCode=1;});
