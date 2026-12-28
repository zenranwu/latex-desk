'use strict';
const fs=require('fs'),path=require('path'),cp=require('child_process'),assert=require('assert/strict');
const project=path.resolve(__dirname,'..');
process.env.LATEX_DESK_HOME=path.resolve(process.env.LATEX_DESK_TEST_STATE||path.join(__dirname,'state'));
const core=require('../runtime/core.cjs');
const report={date:new Date().toISOString(),checks:[]};
const check=(name,fn)=>{fn();report.checks.push(name);};
const run=(file,args=[],options={})=>cp.execFileSync(file,args,{encoding:'utf8',stdio:['ignore','pipe','pipe'],...options});
fs.mkdirSync(path.join(project,'build'),{recursive:true});
const probe=path.join(project,'build/VSCodeExecutableProbe');
run(path.join(project,'native/swiftc.sh'),['-target','arm64-apple-macos12.0','-module-cache-path',path.join(project,'build/module-cache'),path.join(project,'native/VSCodeInstallation.swift'),path.join(__dirname,'VSCodeExecutableProbe.swift'),'-o',probe]);
const fake=path.join(__dirname,'edge-state/Executable Discovery.app'),contents=path.join(fake,'Contents'),macos=path.join(contents,'MacOS');
fs.mkdirSync(macos,{recursive:true});
function bundle(name,format='xml1'){
 const plist=path.join(contents,'Info.plist');
 fs.writeFileSync(plist,JSON.stringify(name===null?{}:{CFBundleExecutable:name}));
 run('/usr/bin/plutil',['-convert',format,plist]);
}
for(const [name,format] of [['Code','xml1'],['Editor Runtime','binary1']]){
 const exe=path.join(macos,name);fs.writeFileSync(exe,'#!/bin/sh\nexit 0\n',{mode:0o755});bundle(name,format);
 check('Both resolvers read '+format+' bundle executable '+name,()=>{
  assert.equal(core.codeExecutable(fake),exe);assert.equal(run(probe,[fake]).trim(),exe);
  assert.equal(fs.existsSync(path.join(macos,'Electron')),false);
 });
}
for(const name of ['Missing Runtime',null,'../Code']){
 bundle(name);
 check('Both resolvers reject incomplete/invalid bundle '+name,()=>{
  assert.throws(()=>core.codeExecutable(fake),/bundle is incomplete/);
  const result=cp.spawnSync(probe,[fake],{encoding:'utf8'});
  assert.equal(result.status,1);assert.match(result.stderr,/bundle is incomplete/);
 });
}
bundle('Not Executable');fs.writeFileSync(path.join(macos,'Not Executable'),'test',{mode:0o644});
check('Both resolvers reject a non-executable file',()=>{
 assert.throws(()=>core.codeExecutable(fake),/bundle is incomplete/);
 assert.equal(cp.spawnSync(probe,[fake]).status,1);
});
const dep=core.dependencies(),resources=path.join(project,'LaTeX Desk.app/Contents/Resources');
report.dependencies=dep;
check('Native and JavaScript discover the same installed VS Code executable',()=>assert.equal(run(probe,[dep.code]).trim(),dep.executable));
check('Packaged launcher contains only arm64',()=>assert.equal(run('/usr/bin/lipo',['-archs',path.join(resources,'../MacOS/LaTeXDesk')]).trim(),'arm64'));
const env={...process.env,ELECTRON_RUN_AS_NODE:'1'};
check('Installed VS Code runs embedded Node natively on arm64',()=>assert.equal(run(dep.executable,['-p','process.arch'],{env}).trim(),'arm64'));
check('Packaged dependency check uses installed executable',()=>{
 const result=JSON.parse(run(dep.executable,[path.join(resources,'runtime/cli.cjs'),'check'],{env}));
 assert.equal(result.ok,true);assert.equal(result.result.executable,dep.executable);
});
check('Packaged recent-project entry works',()=>assert.equal(JSON.parse(run(dep.executable,[path.join(resources,'runtime/cli.cjs'),'recents'],{env})).ok,true));
const root=path.join(process.env.LATEX_DESK_TEST_FIXTURES||path.join(__dirname,'fixtures'),'Alpha Paper/Article Draft.tex');
const m=core.setup(core.inspect(root),root,'isolated',resources);
// Simulate an environment made by 0.1.0, then reopen it through the bundled CLI.
const stale=JSON.parse(core.read(m.workspace));
stale.settings['latex-workshop.latex.tools'][0].command=path.join(dep.code,'Contents/MacOS/Electron');
stale.settings['extensions.autoUpdate']=false;
core.atomic(m.workspace,stale);
const userSettings=path.join(m.userDir,'User/settings.json');
const oldUser=core.jsonc(core.read(userSettings));
core.atomic(userSettings,{...oldUser,'editor.fontFamily':'Desk Test Font','update.showReleaseNotes':true});
check('Reopening migrates the obsolete recipe while preserving project identity',()=>{
 const opened=JSON.parse(run(dep.executable,[path.join(resources,'runtime/cli.cjs'),'prepare',root,root,'isolated',resources],{env}));
 assert.equal(opened.ok,true);assert.equal(opened.result.session,m.session);
 const tool=JSON.parse(core.read(m.workspace)).settings['latex-workshop.latex.tools'][0];
 assert.equal(tool.command,dep.executable);
});
check('Existing profiles migrate app settings without erasing editing preferences',()=>{
 const workspace=JSON.parse(core.read(m.workspace)).settings,user=core.jsonc(core.read(userSettings));
 assert.equal(Object.hasOwn(workspace,'extensions.autoUpdate'),false);
 assert.equal(user['extensions.autoUpdate'],false);assert.equal(user['update.showReleaseNotes'],false);
 assert.equal(user['editor.fontFamily'],'Desk Test Font');
 core.atomic(userSettings,{...user,'editor.fontFamily':oldUser['editor.fontFamily']});
});
check('Generated Workshop tool compiles with the resolved embedded runtime',()=>{
 const tool=JSON.parse(core.read(m.workspace)).settings['latex-workshop.latex.tools'][0];
 run(tool.command,tool.args,{env:{...process.env,...tool.env},timeout:60000});
 assert.equal(JSON.parse(core.read(path.join(m.session,'status.json'))).state,'success');
});
fs.writeFileSync(path.join(__dirname,'launcher-report.json'),JSON.stringify(report,null,2)+'\n');
console.log(JSON.stringify({passed:report.checks.length,executable:dep.executable,architecture:'arm64'},null,2));
