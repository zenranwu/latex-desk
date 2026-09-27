'use strict';
const path=require('path');
function install(vscode,context,m,adapter,isBuilding,log){
 const {PdfRefresh}=require(path.join(m.resources,'runtime/pdf-refresh.cjs'));
 const monitor=new PdfRefresh(m,{isBuilding,refresh:({source})=>{adapter.refresh();log.appendLine('PDF refreshed from disk: '+source);}});
 let reported='';
 const check=()=>monitor.check().then(()=>{reported='';}).catch(e=>{if(reported!==e.message){reported=e.message;log.appendLine('Could not refresh PDF: '+e.message);}});
 // Stat polling survives external editors' atomic replace/rename saves, including output exclusions.
 const timer=setInterval(()=>void check(),1200);timer.unref?.();
 context.subscriptions.push(monitor,{dispose(){clearInterval(timer);}},vscode.window.onDidChangeWindowState(state=>{if(state.focused)void check();}));
 return {check};
}
module.exports={install};
