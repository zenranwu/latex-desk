'use strict';
// Test-only Extension Host integration probe. Never packaged in the product.
const vscode=require('vscode'),fs=require('fs'),path=require('path');
async function activate(context){
 const manifest=vscode.workspace.getConfiguration('latexDesk').get('manifest');if(!manifest)return;
 const m=JSON.parse(fs.readFileSync(manifest,'utf8'));
 const {lw}=require(path.join(vscode.extensions.getExtension('James-Yu.latex-workshop').extensionPath,'out/src/lw.js'));
 const request=path.join(m.session,'qa-request.json'),response=path.join(m.session,'qa-response.json');
 let seen;try{seen=JSON.parse(fs.readFileSync(response,'utf8')).id;}catch{}
 let busy=false;
 async function poll(){
  if(busy)return;let r;try{r=JSON.parse(fs.readFileSync(request,'utf8'));}catch{return;}
  if(r.id===seen)return;seen=r.id;busy=true;
  try{
   if(r.command==='cursor'){
    const ed=await vscode.window.showTextDocument(vscode.Uri.file(r.file||m.root),{viewColumn:1,preview:false});
    ed.selection=new vscode.Selection(r.line-1,0,r.line-1,0);ed.revealRange(ed.selection);
   }
   if(r.command==='save'){
    const doc=await vscode.workspace.openTextDocument(r.file||m.root);
    const edit=new vscode.WorkspaceEdit();edit.insert(doc.uri,new vscode.Position(doc.lineCount,0),'\n% '+r.marker+'\n');
    await vscode.workspace.applyEdit(edit);await doc.save();
   }
   if(r.command==='forward')await vscode.commands.executeCommand('latexDesk.sync');
   if(r.command==='history')await vscode.commands.executeCommand('latexDesk.history');
   if(r.command==='history-diff'){
    const {History}=require(path.join(m.resources,'runtime/history.cjs')),history=new History(m),versions=await history.list();
    const file=path.basename(m.root),old=versions.at(-1),latest=versions[0];
    const uri=id=>vscode.Uri.from({scheme:'latex-desk-history',authority:m.id,path:'/'+file,query:id});
    await vscode.commands.executeCommand('vscode.diff',uri(old.id),uri(latest.id),'History QA comparison',{viewColumn:1,preview:false});
   }
   if(r.command==='build')await vscode.commands.executeCommand('latexDesk.build');
   if(r.command==='open-file')await vscode.commands.executeCommand('latexDesk.openFile',vscode.Uri.file(r.file));
   if(r.command==='files')await vscode.commands.executeCommand('workbench.view.extension.latexDesk');
   if(r.command==='cleanTabs'){
    const legacy=vscode.window.tabGroups.all.flatMap(g=>g.tabs).filter(t=>t.input instanceof vscode.TabInputWebview);
    if(legacy.length)await vscode.window.tabGroups.close(legacy);
    await vscode.commands.executeCommand('latexDesk.preview');
   }
   const result={id:r.id,command:r.command,isTrusted:vscode.workspace.isTrusted,
    tabs:vscode.window.tabGroups.all.map(g=>({column:g.viewColumn,tabs:g.tabs.map(t=>({label:t.label,uri:t.input?.uri?.fsPath,kind:t.input?.constructor?.name,active:t.isActive}))})),
    active:vscode.window.activeTextEditor?{file:vscode.window.activeTextEditor.document.fileName,line:vscode.window.activeTextEditor.selection.active.line+1}:null,
    visible:vscode.window.visibleTextEditors.map(e=>({file:e.document.fileName,line:e.selection.active.line+1})),
    viewer:lw.viewer.getViewerState(vscode.Uri.file(m.preview)),root:lw.root.file.path,
    settings:{theme:vscode.workspace.getConfiguration().get('workbench.colorTheme'),trust:vscode.workspace.getConfiguration().get('security.workspace.trust.enabled'),doubleClick:vscode.workspace.getConfiguration().get('latex-workshop.view.pdf.internal.synctex.keybinding')},
    time:new Date().toISOString()};
   if(r.command.startsWith('history')){
    const {History}=require(path.join(m.resources,'runtime/history.cjs'));result.history=await new History(m).list();
    result.virtualDocuments=vscode.workspace.textDocuments.filter(d=>d.uri.scheme==='latex-desk-history').map(d=>({uri:d.uri.toString(),text:d.getText(),dirty:d.isDirty}));
   }
   fs.writeFileSync(response,JSON.stringify(result,null,2));
   if(r.command==='close')await vscode.commands.executeCommand('workbench.action.closeWindow');
   if(r.command==='reload')await vscode.commands.executeCommand('workbench.action.reloadWindow');
  }catch(e){fs.writeFileSync(response,JSON.stringify({id:r.id,error:e.stack}));}finally{busy=false;}
 }
 const timer=setInterval(poll,200);context.subscriptions.push({dispose(){clearInterval(timer);}});
 await poll();
}
module.exports={activate};
