'use strict';
const vscode=require('vscode'),fs=require('fs'),path=require('path');
let controller,saveTimer;
async function activate(context){
 const file=vscode.workspace.getConfiguration('latexDesk').get('manifest');
 if(!file||!vscode.workspace.isTrusted) return;
 const m=JSON.parse(fs.readFileSync(file,'utf8'));
 if(!m.approved){vscode.window.showInformationMessage('Open this manuscript from LaTeX Desk and trust the project before compiling.');return;}
 const {build:compile}=require(path.join(m.resources,'runtime/build.cjs'));
 const {atomic}=require(path.join(m.resources,'runtime/core.cjs'));
 const log=vscode.window.createOutputChannel('LaTeX Desk Build');
 const diagnostics=vscode.languages.createDiagnosticCollection('LaTeX Desk');
 context.subscriptions.push(log,diagnostics);
 let adapter,running=false,pending=false,source,autoSaving=false;
 const buildItem=vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left,1000);
 buildItem.text='$(play) Build PDF';buildItem.command='latexDesk.build';buildItem.tooltip='Build selected manuscript: '+m.root;buildItem.show();
 for(const [text,command,tip,priority] of [['$(go-to-file) Show in PDF','latexDesk.sync','Source → PDF · ⌥⌘J',999],['$(files) Files','latexDesk.files','Show / hide project files · ⌘B',998]]){
  const item=vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left,priority);item.text=text;item.command=command;item.tooltip=tip;item.show();context.subscriptions.push(item);
 }
 context.subscriptions.push(buildItem);
 function trace(event,data={}){atomic(path.join(m.session,'desk-state.json'),{event,root:m.root,time:new Date().toISOString(),...data});}
 async function preview(){
  if(!fs.existsSync(m.preview)) {await build();return;}
  if(!source) source=await vscode.window.showTextDocument(vscode.Uri.file(m.requested),{viewColumn:vscode.ViewColumn.One,preview:false});
  const tabs=vscode.window.tabGroups.all.flatMap(g=>g.tabs);
  if(!tabs.some(t=>t.input?.uri?.fsPath===m.preview)) await adapter.preview();
 }
 async function build(){
  if(!vscode.workspace.isTrusted) return;
  if(running){pending=true;return;}
  running=true;autoSaving=true;
  await vscode.workspace.saveAll(false);autoSaving=false;
  buildItem.text='$(sync~spin) Building…';buildItem.command='latexDesk.stop';log.clear();diagnostics.clear();
  controller=new AbortController();
  try {
   const result=await compile(file,s=>log.append(s),controller.signal);
   if(result.state==='success'){
    buildItem.text='$(check) PDF up to date';
    await preview();adapter.refresh();
    if(!result.synctex) vscode.window.showWarningMessage('PDF built, but this recipe did not generate SyncTeX. Add -synctex=1 to its engine options.');
   } else {
    buildItem.text='$(error) Build failed — last PDF kept';
    const grouped=new Map();
    for(const err of result.errors){
     const uri=vscode.Uri.file(err.file),range=new vscode.Range(err.line-1,0,err.line-1,200);
     const d=new vscode.Diagnostic(range,err.message,vscode.DiagnosticSeverity.Error);d.source='LaTeX Desk';
     if(!grouped.has(err.file))grouped.set(err.file,[]);grouped.get(err.file).push(d);
    }
    for(const [f,d]of grouped)diagnostics.set(vscode.Uri.file(f),d);
    void vscode.window.showErrorMessage(result.message+' Last successful PDF kept.','Show Problems','Build Log').then(choice=>{if(choice==='Show Problems')vscode.commands.executeCommand('workbench.actions.view.problems');if(choice==='Build Log')log.show();});
   }
   trace('build-finished',result);
  } catch(e){buildItem.text='$(error) Build error';log.appendLine(e.stack||e.message);vscode.window.showErrorMessage(e.message);}
  finally{running=false;controller=undefined;buildItem.command='latexDesk.build';if(pending){pending=false;void build();}}
 }
 function stop(){pending=false;controller?.abort();}
 const register=(name,fn)=>context.subscriptions.push(vscode.commands.registerCommand(name,fn));
 const files=require('./files.cjs').install(vscode,context,m);
 require('./history.cjs').install(vscode,context,m);
 register('latexDesk.build',build);register('latexDesk.stop',stop);register('latexDesk.log',()=>log.show());
 register('latexDesk.files',()=>files.toggle());
 register('latexDesk.preview',async()=>{await vscode.commands.executeCommand('workbench.action.closePanel');await preview();});
 register('latexDesk.sync',async()=>{
  const active=vscode.window.activeTextEditor;
  const editor=active?.document.uri.scheme==='file'?active:source;if(!editor)return;
  if(!fs.existsSync(m.preview))await build();
  if(!fs.existsSync(m.preview.slice(0,-4)+'.synctex.gz')){vscode.window.showWarningMessage('Build a PDF with SyncTeX enabled first.');return;}
  source=editor;await preview();adapter.sync(editor);trace('forward-sync',{file:editor.document.fileName,line:editor.selection.active.line+1});
 });
 register('latexDesk.recipe',async()=>{
  if(m.mode!=='existing'){vscode.window.showInformationMessage('This manuscript uses isolated latexmk. Reopen it from LaTeX Desk and choose Existing Project Settings to use author recipes.');return;}
  const recipes=m.settings['latex-workshop.latex.recipes']||[];
  const picked=await vscode.window.showQuickPick(recipes.map(r=>r.name),{title:'Existing project recipe'});
  if(picked){m.recipe=picked;atomic(file,m);await build();}
 });
 adapter=await require('./workshop.cjs').connect(vscode,m,build,stop);context.subscriptions.push(adapter);
 const pdfRefresh=require('./pdf-refresh.cjs').install(vscode,context,m,adapter,()=>running,log);
 await pdfRefresh.check();
 if(m.legacyPreview){
  const legacy=vscode.window.tabGroups.all.flatMap(g=>g.tabs).filter(t=>t.input?.uri?.fsPath===m.legacyPreview);
  if(legacy.length)await vscode.window.tabGroups.close(legacy);
 }
 context.subscriptions.push(vscode.window.onDidChangeActiveTextEditor(e=>{if(e?.document.uri.scheme==='file'&&/\.(tex|bib)$/.test(e.document.fileName))source=e;}));
 context.subscriptions.push(vscode.window.onDidChangeTextEditorSelection(e=>{
  if(e.textEditor.document.uri.scheme==='file'&&/\.tex$/.test(e.textEditor.document.fileName))trace('source-position',{file:e.textEditor.document.fileName,line:e.selections[0].active.line+1});
 }));
 context.subscriptions.push(vscode.workspace.onDidSaveTextDocument(d=>{
  if(autoSaving||! /\.(tex|bib|sty|cls|bst|bbx|cbx)$/.test(d.fileName))return;
  if(!d.fileName.startsWith(m.project+path.sep))return;
  clearTimeout(saveTimer);saveTimer=setTimeout(()=>void build(),350);
 }));
 const first=!context.workspaceState.get('initialized');
 // Open the root once so Workshop builds its dependency graph; retain restored editors/cursors thereafter.
 if(first||!vscode.window.tabGroups.all.some(g=>g.tabs.some(t=>/\.tex$/.test(t.input?.uri?.fsPath||'')))) {
  source=await vscode.window.showTextDocument(vscode.Uri.file(m.root),{viewColumn:vscode.ViewColumn.One,preview:false});
  if(m.requested!==m.root)source=await vscode.window.showTextDocument(vscode.Uri.file(m.requested),{viewColumn:vscode.ViewColumn.One,preview:false});
 } else source=[vscode.window.activeTextEditor,...vscode.window.visibleTextEditors].find(e=>e?.document.uri.scheme==='file'&&/\.(tex|bib)$/.test(e.document.fileName));
 if(first){
  await vscode.commands.executeCommand('workbench.action.closeAuxiliaryBar');
  await vscode.commands.executeCommand('workbench.action.closePanel');
  await context.workspaceState.update('initialized',true);
 }
 if(context.workspaceState.get('filesNavigationVersion')!==1){
  try {if(await files.show())await context.workspaceState.update('filesNavigationVersion',1);}
  catch(e){log.appendLine('Could not show Files: '+e.message);void vscode.window.showWarningMessage('Files could not open. Reload this writing window to finish updating LaTeX Desk.');}
 }
 trace('activated',{first,tabs:vscode.window.tabGroups.all.map(g=>({column:g.viewColumn,files:g.tabs.map(t=>t.input?.uri?.fsPath||t.label)}))});
 // First use builds immediately after Workspace Trust. Reopen leaves the restored PDF reading position intact.
 if(first||!fs.existsSync(m.preview))void build();
 else await preview();
}
function deactivate(){clearTimeout(saveTimer);controller?.abort();}
module.exports={activate,deactivate};
