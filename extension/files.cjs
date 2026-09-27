'use strict';
const fs=require('fs'),path=require('path');
function install(vscode,context,m){
 const changed=new vscode.EventEmitter();let timer;
 const provider={
  onDidChangeTreeData:changed.event,
  async getChildren(node){
   const dir=node?.uri.fsPath||m.project;
   try{return (await fs.promises.readdir(dir,{withFileTypes:true}))
    .filter(e=>!['.git','.DS_Store','node_modules'].includes(e.name))
    .sort((a,b)=>Number(b.isDirectory())-Number(a.isDirectory())||a.name.localeCompare(b.name,undefined,{numeric:true}))
    .map(e=>({uri:vscode.Uri.file(path.join(dir,e.name)),directory:e.isDirectory()}));}
   catch(e){vscode.window.showWarningMessage('Cannot read project folder: '+e.message);return [];}
  },
  getTreeItem(node){
   const item=new vscode.TreeItem(node.uri,node.directory?vscode.TreeItemCollapsibleState.Collapsed:vscode.TreeItemCollapsibleState.None);
   item.id=node.uri.toString();item.resourceUri=node.uri;item.tooltip=node.uri.fsPath;
   item.iconPath=new vscode.ThemeIcon(node.directory?'folder':'file');
   if(!node.directory)item.command={command:'latexDesk.openFile',title:'Open File',arguments:[node.uri]};
   return item;
  }
 };
 const view=vscode.window.createTreeView('latexDesk.projectFiles',{treeDataProvider:provider,showCollapseAll:true});
 view.description=path.basename(m.project);
 const refresh=()=>{clearTimeout(timer);timer=setTimeout(()=>changed.fire(),200);};
 const watcher=vscode.workspace.createFileSystemWatcher(new vscode.RelativePattern(m.project,'**/*'));
 context.subscriptions.push(changed,view,watcher,watcher.onDidCreate(refresh),watcher.onDidDelete(refresh),
  {dispose(){clearTimeout(timer);}},
  vscode.commands.registerCommand('latexDesk.refreshFiles',()=>changed.fire()),
  vscode.commands.registerCommand('latexDesk.openFile',async uri=>{
   if(!uri||!uri.fsPath.startsWith(m.project+path.sep))return;
   // Explicit column is essential: clicking from the PDF must never replace it.
   const options={viewColumn:vscode.ViewColumn.One,preview:false,preserveFocus:false};
   if(/\.(png|jpe?g|gif|webp|bmp|ico|svg)$/i.test(uri.fsPath))
    await vscode.commands.executeCommand('vscode.openWith',uri,'imagePreview.previewEditor',options);
   else await vscode.commands.executeCommand('vscode.open',uri,options);
  })
 );
 return {
  async show(){
   await vscode.commands.executeCommand('latexDesk.projectFiles.focus');
   if(!view.visible)await new Promise(resolve=>{
    const sub=view.onDidChangeVisibility(e=>{if(e.visible){clearTimeout(wait);sub.dispose();resolve();}});
    const wait=setTimeout(()=>{sub.dispose();resolve();},1000);
   });
   return view.visible;
  },
  async toggle(){if(view.visible)await vscode.commands.executeCommand('workbench.action.closeSidebar');else await this.show();},
 };
}
module.exports={install};
