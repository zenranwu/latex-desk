'use strict';
const fs=require('fs'),path=require('path'),cp=require('child_process');
const core=require('./core.cjs');
function provision(resources) {
  const build=core.read(path.join(resources,'build-id')).trim();
  if(!/^[a-zA-Z0-9_-]+$/.test(build))throw Error('Invalid application build identifier.');
  // Never replace extensions that another open manuscript is using.
  const target=path.join(core.HOME,'extension-bundles',build); fs.mkdirSync(target,{recursive:true});
  for(const name of fs.readdirSync(path.join(resources,'extensions'))) {
    const dest=path.join(target,name),src=path.join(resources,'extensions',name);
    const version=JSON.parse(core.read(path.join(src,'package.json'))).version;
    const marker=path.join(dest,'.desk-build');
    if(!fs.existsSync(marker)||core.read(marker)!==build) {
      const staging=dest+'.installing'; fs.rmSync(staging,{recursive:true,force:true});
      fs.cpSync(src,staging,{recursive:true}); fs.writeFileSync(path.join(staging,'.desk-build'),build);
      fs.rmSync(dest,{recursive:true,force:true}); fs.renameSync(staging,dest);
    }
  }
  return target;
}
async function main(){
 const [action,...args]=process.argv.slice(2);
 if(action==='native-tool') return require('./native-tools.cjs').run(...args);
 if(action==='native-check') {
   if (parseInt(process.versions.node,10)<22) throw Error('Install Node.js 22+ or update Visual Studio Code.');
   return core.dependencies(true);
 }
 if(action==='native-open') {
   const [input, root, mode, resources, approval, fingerprint] = args;
   const info = core.inspect(input);
   if (approval !== 'approved' || !info.candidates.includes(root) || info.configurationKey !== fingerprint)
     throw Error('Project configuration changed. Reopen the manuscript and review its settings.');
   const m = core.setup(info, root, mode, resources, true);
   m.approved = true;
   core.atomic(m.manifestFile, JSON.parse(JSON.stringify(m)));
   const files = require('./manuscript.cjs').manuscriptFiles(m);
   const master = path.relative(m.project, m.root);
   if (!files.includes(master)) throw Error('Open a UTF-8 main file up to 2 MB inside the project, outside hidden or output folders.');
   return {...m, files, master, selected:path.relative(m.project, m.requested)};
 }
 if(action==='check') return core.dependencies();
 if(action==='inspect') return core.inspect(args[0]);
 if(action==='create') return require('./create.cjs').create(args[0],args[1],args[2]);
 if(action==='trust-status') {
   try {
     const root=fs.realpathSync(args[0]);
     const m=JSON.parse(core.read(path.join(core.HOME,'projects',core.hash(root),'project.json')));
     return m.root===root && m.approved===true && (!args[1] || args[1]===m.configurationKey);
   } catch {return false;}
 }
 if(action==='recents') return core.recentProjects();
 if(action==='library-index') return core.libraryIndex(args[0]);
 if(action==='forget-recent') return core.forgetRecent(args[0]);
 if(action==='rename-recent') return core.renameRecent(args[0],args[1]);
 if(action==='remove-recent') {core.removeRecent(args[0]);return core.recentProjects();}
 if(action==='favorite-project') return core.favoriteProject(...args);
 if(action==='group-project') return core.groupProject(...args);
 if(action==='rename-group') return core.renameGroup(...args);
 if(action==='add-to-library') return core.addToLibrary(args);
 if(action==='add-folders-to-library') return core.addFoldersToLibrary(args);
 if(action==='relocate-project') return core.relocateProject(...args);
 if(action==='register-copy') return core.registerCopy(...args);
 if(action==='relocate-library') return core.relocateLibrary(...args);
 if(action==='launch'||action==='prepare') {
  const [input,root,mode,resources]=args, info=core.inspect(input);
  const m=core.setup(info,root,mode,resources),extensions=provision(resources);
  // VS Code can use a cached manifest for the first launch after an app update.
  // Invalidate only this project's extension metadata, preserving Trust and editor state.
  const profileBuild=path.join(m.session,'extension-build'),build=core.read(path.join(resources,'build-id'));
  if(!fs.existsSync(profileBuild)||core.read(profileBuild)!==build){
    const cached=path.join(m.userDir,'CachedProfilesData');
    if(fs.existsSync(cached))for(const profile of fs.readdirSync(cached,{withFileTypes:true})){
      if(!profile.isDirectory())continue;
      const dir=path.join(cached,profile.name);
      for(const name of fs.readdirSync(dir))if(/^extensions\.user(?:\..*)?\.cache$/.test(name))fs.rmSync(path.join(dir,name),{force:true});
    }
    fs.writeFileSync(profileBuild,build);
  }
  if(args[4]==='approved'){m.approved=true;core.atomic(m.manifestFile,JSON.parse(JSON.stringify(m)));}
  if(action==='launch') {
   const env={...process.env,PATH:'/Library/TeX/texbin:/usr/bin:/bin:/usr/sbin:/sbin:'+process.env.PATH,LC_ALL:'C'};
   delete env.ELECTRON_RUN_AS_NODE;
   delete env.VSCODE_IPC_HOOK_CLI;
   // Darwin Unix sockets have a 103-byte limit. Keep durable data in Application Support,
   // but give VS Code a short, owner-only alias when the chosen home path is too long.
   let codeUserDir=m.userDir;
   if(Buffer.byteLength(codeUserDir+'/1.13-main.sock')>=100){
    const short=path.join('/private/tmp','latex-desk-'+process.getuid()+'-'+core.hash(core.HOME).slice(0,8));
    fs.mkdirSync(short,{recursive:true,mode:0o700});
    const st=fs.lstatSync(short);if(!st.isDirectory()||st.uid!==process.getuid()||(st.mode&0o077))throw Error('Unsafe temporary IPC directory: '+short);
    codeUserDir=path.join(short,m.id);
    if(!fs.existsSync(codeUserDir))fs.symlinkSync(m.userDir,codeUserDir);
    if(fs.realpathSync(codeUserDir)!==fs.realpathSync(m.userDir))throw Error('Incorrect IPC alias target.');
   }
   const log=fs.openSync(path.join(m.session,'launch.log'),'a');
   try {
    await new Promise((resolve,reject)=>{
     const p=cp.spawn('/bin/bash',[path.join(m.code,'Contents/Resources/app/bin/code'),'--user-data-dir',codeUserDir,'--extensions-dir',extensions,'--new-window','--do-not-sync','--locale','en','--disable-extension','vscode.git','--disable-extension','vscode.github','--disable-extension','github.copilot','--disable-extension','github.copilot-chat',m.workspace],{env,stdio:['ignore',log,log]});
     p.once('error',reject);p.once('exit',code=>code===0?resolve():reject(Error('VS Code could not open. See '+path.join(m.session,'launch.log'))));
    });
   } finally {fs.closeSync(log);}
  }
  return {...m,extensions};
 }
 throw Error('Unknown action: '+action);
}
// A window may close before its final asynchronous history capture returns.
process.stdout.on('error',e=>{ if (e.code==='EPIPE') process.exit(0); throw e; });
main().then(r=>process.stdout.write(JSON.stringify({ok:true,result:r}))).catch(e=>{process.stdout.write(JSON.stringify({ok:false,error:e.message}));process.exitCode=1;});
