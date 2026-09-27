'use strict';
const fs=require('fs'),path=require('path'),crypto=require('crypto');
function install(vscode,context,m){
 const {History,relativeSource,changes}=require(path.join(m.resources,'runtime/history.cjs'));
 const store=new History(m),scheme='latex-desk-history';let panel,timer,disposed=false,lastError='',warned=false;
 const item=vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left,997);
 item.text='$(history) History';item.command='latexDesk.history';item.tooltip='Browse saved source versions and compare changes';item.show();
 const register=(name,fn)=>context.subscriptions.push(vscode.commands.registerCommand(name,fn));
 function uri(id,file){return vscode.Uri.from({scheme,authority:m.id,path:'/'+file,query:id});}
 function report(error){
  lastError=error.message;item.text='$(warning) History';item.tooltip=lastError;
  if(!warned){warned=true;void vscode.window.showWarningMessage(lastError+' Existing history is kept. Open History and Refresh to retry.');}
 }
 async function render(){
  if(!panel||disposed)return;
  const versions=await store.list();
  await panel.webview.postMessage({type:'state',versions:versions.map(({id,created,reason,label,files,changed})=>({id,created,reason,label,files,changed})),error:lastError});
 }
 async function capture(reason,override,force=false){
  try{
   const revision=await store.capture(reason,override,force);lastError='';warned=false;
   item.text='$(history) History';item.tooltip='Browse saved source versions and compare changes';
   await render();return revision;
  }catch(e){report(e);try{await render();}catch{}return undefined;}
 }
 context.subscriptions.push(item,vscode.workspace.registerTextDocumentContentProvider(scheme,{
  async provideTextDocumentContent(value){
   if(value.authority!==m.id)throw Error('This history belongs to another project.');
   return store.content(value.query,value.path.slice(1));
  }
 }));
 async function nameVersion(id){
  let version=id?await store.read(id):undefined;
  const value=await vscode.window.showInputBox({title:id?'Name this version':'Save a named version',prompt:id?'Leave empty to remove the name.':'Names the current saved source files. Save your edits first (⌘S).',value:id?(store.labels()[id]||''):'',placeHolder:'e.g. Submitted draft',validateInput:s=>s.trim().length>120||/[\x00-\x1f\x7f]/.test(s)?'Use up to 120 characters on one line.':(!id&&!s.trim()?'Enter a version name.':undefined)});
  if(value===undefined)return;
  if(!version)version=await capture('Named version',undefined,true);
  if(version){await store.label(version.id,value);await render();}
 }
 async function handle(message){
  try{
   if(message.type==='ready'){await render();return;}
   if(message.type==='refresh'){await capture('Refreshed saved source');return;}
   if(message.type==='name'){await nameVersion(message.id);return;}
   if(!['compare','open'].includes(message.type))return;
   let old=await store.read(message.before);const file=message.file;
   if(typeof file!=='string')throw Error('Choose a source file.');
   if(message.type==='open'){
    if(!Object.hasOwn(old.files,file))throw Error('This file is absent in the selected version.');
    await vscode.window.showTextDocument(uri(old.id,file),{viewColumn:vscode.ViewColumn.One,preview:false});return;
   }
   let next=await store.read(message.after);
   // Revision IDs preserve capture order even when the wall clock moves backwards.
   if(old.id>next.id)[old,next]=[next,old];
   if(!changes(old.files,next.files).some(change=>change.file===file))throw Error('This file has no changes in the selected comparison.');
   const labels=store.labels(),title=id=>labels[id]||new Date(id===old.id?old.created:next.created).toLocaleString();
   await vscode.commands.executeCommand('vscode.diff',uri(old.id,file),uri(next.id,file),path.basename(file)+' · '+title(old.id)+' → '+title(next.id),{viewColumn:vscode.ViewColumn.One,preview:false});
  }catch(e){void vscode.window.showErrorMessage('History: '+e.message);}
 }
 async function show(){
  if(panel){panel.reveal(panel.viewColumn);await capture('Refreshed saved source');return;}
  panel=vscode.window.createWebviewPanel('latexDesk.history','Source History',{viewColumn:vscode.ViewColumn.Beside,preserveFocus:false},{enableScripts:true,retainContextWhenHidden:true,localResourceRoots:[]});
  panel.webview.onDidReceiveMessage(handle,undefined,context.subscriptions);
  panel.onDidDispose(()=>{panel=undefined;},undefined,context.subscriptions);
  const nonce=crypto.randomBytes(18).toString('base64');
  panel.webview.html=fs.readFileSync(path.join(__dirname,'history.html'),'utf8').replaceAll('__NONCE__',nonce);
  await capture('Refreshed saved source');
 }
 register('latexDesk.history',show);
 register('latexDesk.nameVersion',()=>handle({type:'name'}));
 context.subscriptions.push(vscode.workspace.onDidSaveTextDocument(document=>{
  if(document.uri.scheme!=='file'||!relativeSource(m.project,document.uri.fsPath))return;
  // Read at the save event so fast consecutive saves keep their individual bytes.
  try{
   if(fs.statSync(document.uri.fsPath).size>2*1024*1024)throw Error('Source history paused: saved file exceeds 2 MB.');
   const bytes=fs.readFileSync(document.uri.fsPath);
   void capture('Saved '+relativeSource(m.project,document.uri.fsPath),{file:document.uri.fsPath,bytes});
  }catch(e){report(e);void render();}
 }));
 const watcher=vscode.workspace.createFileSystemWatcher(new vscode.RelativePattern(m.project,'**/*'));
 const changed=value=>{
  // Directory rename/delete events may not include every child URI.
  if(!relativeSource(m.project,value.fsPath,true))return;
  clearTimeout(timer);timer=setTimeout(()=>{if(!disposed)void capture('Files changed on disk');},700);
 };
 context.subscriptions.push(watcher,watcher.onDidChange(changed),watcher.onDidCreate(changed),watcher.onDidDelete(changed),{dispose(){disposed=true;clearTimeout(timer);panel?.dispose();}});
 const ready=capture('Project opened');
 return {store,ready,capture,show};
}
module.exports={install};
