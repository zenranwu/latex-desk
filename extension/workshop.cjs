'use strict';
// Small, version-checked adapter. No third-party files are modified. See docs/ARCHITECTURE.md.
// LW public commands do not accept an explicit PDF target for forward SyncTeX or expose build completion.
const path=require('path'),fs=require('fs');
const {refine}=require('./word-sync.cjs');
async function connect(vscode,m,build,stop){
 const ext=vscode.extensions.getExtension('James-Yu.latex-workshop');
 if(!ext||ext.packageJSON.version!=='10.19.0') throw Error('LaTeX Desk 0.1 requires its bundled LaTeX Workshop 10.19.0. Reopen LaTeX Desk to repair the isolated extensions.');
 await ext.activate();
 const {lw}=require(path.join(ext.extensionPath,'out/src/lw.js'));
 const {executor}=require(path.join(ext.extensionPath,'out/src/compile/executor.js'));
 if(typeof lw.locate.synctex.toPDF!=='function'||typeof lw.locate.synctex.components?.computeToTeX!=='function'||typeof lw.locate.synctex.components?.openTeX!=='function'||typeof lw.viewer.viewInWebviewPanel!=='function') throw Error('LaTeX Workshop adapter is incompatible.');
 // The PDF viewer otherwise follows the macOS language, independently of VS Code --locale.
 // Serve two derived locale overrides from app data; leave the bundled extension untouched.
 const frontend=path.join(m.session,'viewer-overrides');
 for(const [rel,from,to] of [
  ['out/viewer/latexworkshop.js','annotationEditorMode: -1,',"annotationEditorMode: -1, localeProperties: { lang: 'en-US' },"],
  ['out/viewer/components/l10n.js','const lang = navigator.language;',"const lang = 'en-US';"],
  ['out/viewer/components/synctex.js','textBeforeSelection, textAfterSelection });',"textBeforeSelection, textAfterSelection, deskSelectedText: selection?.toString() || '' });"]
 ]){
  const source=fs.readFileSync(path.join(ext.extensionPath,rel),'utf8');
  if(!source.includes(from))throw Error('PDF viewer locale adapter is incompatible.');
  const dest=path.join(frontend,rel);fs.mkdirSync(path.dirname(dest),{recursive:true});fs.writeFileSync(dest,source.replace(from,to));
 }
 let disposed=false;
 lw.server.setHandler(url=>!disposed&&['/out/viewer/latexworkshop.js','/out/viewer/components/l10n.js','/out/viewer/components/synctex.js'].includes(url.split('?')[0])?frontend:undefined);
 const original={run:executor.run,terminate:executor.terminate,pdf:lw.file.getPdfPath,toTeX:lw.locate.synctex.toTeX};
 let sequence=0,highlight,timer;
 lw.locate.synctex.toTeX=async(data,pdf)=>{
  if(pdf.fsPath!==m.preview)return original.toTeX(data,pdf);
  const request=++sequence;
  try {
   const record=await lw.locate.synctex.components.computeToTeX(data,pdf);if(!record||request!==sequence||disposed)return;
   const doc=await vscode.workspace.openTextDocument(vscode.Uri.file(record.input));
   const match=refine(doc.getText(),record.line,data.textBeforeSelection,data.textAfterSelection,data.deskSelectedText);
   if(!match){await lw.locate.synctex.components.openTeX(record.input,record.line,record.column,data.textBeforeSelection||'',data.textAfterSelection||'');return;}
   if(request!==sequence||disposed)return;
   const pos=doc.positionAt(match.offset),end=doc.positionAt(match.end);
   const editor=await vscode.window.showTextDocument(doc,{viewColumn:vscode.ViewColumn.One,preview:false});
   editor.selection=new vscode.Selection(pos,pos);editor.revealRange(new vscode.Range(pos,end),vscode.TextEditorRevealType.InCenterIfOutsideViewport);
   clearTimeout(timer);highlight?.dispose();
   highlight=vscode.window.createTextEditorDecorationType({backgroundColor:new vscode.ThemeColor('editor.wordHighlightStrongBackground')});
   editor.setDecorations(highlight,[new vscode.Range(pos,end)]);timer=setTimeout(()=>{highlight?.dispose();highlight=undefined;},1800);
   fs.writeFileSync(path.join(m.session,'last-word-sync.json'),JSON.stringify({file:doc.fileName,line:pos.line+1,column:pos.character+1,word:match.word,time:new Date().toISOString()}));
  } catch(e){console.warn('LaTeX Desk word sync fell back to SyncTeX:',e.message);return original.toTeX(data,pdf);}
 };
 executor.run=()=>build(); executor.terminate=()=>stop();
 // Keep all native Workshop preview and SyncTeX routes on the selected manuscript's successful snapshot.
 lw.file.getPdfPath=()=>m.preview;
 return {
  sync(editor){lw.previousActive=editor; lw.locate.synctex.toPDF(vscode.Uri.file(m.preview),{line:editor.selection.active.line+1,filePath:editor.document.fileName});},
  async preview(){await vscode.commands.executeCommand('vscode.openWith',vscode.Uri.file(m.preview),'latex-workshop-pdf-hook',{viewColumn:vscode.ViewColumn.Two,preserveFocus:true,preview:false});},
  refresh(){lw.viewer.refresh(vscode.Uri.file(m.preview));},
  state(){return lw.viewer.getViewerState(vscode.Uri.file(m.preview));},
  dispose(){disposed=true;sequence++;clearTimeout(timer);highlight?.dispose();executor.run=original.run;executor.terminate=original.terminate;lw.file.getPdfPath=original.pdf;lw.locate.synctex.toTeX=original.toTeX;}
 };
}
module.exports={connect};
