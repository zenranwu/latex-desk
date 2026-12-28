'use strict';
const fs = require('fs'), path = require('path'), os = require('os'), crypto = require('crypto');
const HOME = process.env.LATEX_DESK_HOME || path.join(os.homedir(), 'Library/Application Support/LaTeX Desk');
const hash = s => crypto.createHash('sha256').update(s).digest('hex').slice(0,16);
const read = f => fs.readFileSync(f, 'utf8');
function jsonc(s) {
  // Preserve strings (including URL // and escaped quotes); remove comments and trailing commas.
  let clean = '', quoted = false;
  for (let i=0; i<s.length; i++) {
    const c=s[i];
    if (quoted) { clean+=c; if(c==='\\') clean+=s[++i] || ''; else if(c==='"') quoted=false; }
    else if(c==='"') { quoted=true; clean+=c; }
    else if(c==='/' && s[i+1]==='/') { while(i<s.length && s[i]!=='\n') i++; clean+='\n'; }
    else if(c==='/' && s[i+1]==='*') { i+=2; while(i<s.length && !(s[i]==='*' && s[i+1]==='/')) i++; i++; clean+=' '; }
    else clean+=c;
  }
  let result=''; quoted=false;
  for(let i=0;i<clean.length;i++) {
    const c=clean[i];
    if(quoted) { result+=c; if(c==='\\') result+=clean[++i] || ''; else if(c==='"') quoted=false; }
    else if(c==='"') { quoted=true; result+=c; }
    else if(c===',' && /^[\s]*[}\]]/.test(clean.slice(i+1))) continue;
    else result+=c;
  }
  return JSON.parse(result);
}
function atomic(file, data) {
  fs.mkdirSync(path.dirname(file), {recursive:true});
  const temp = file + '.' + process.pid + '.tmp';
  fs.writeFileSync(temp, typeof data==='string'||Buffer.isBuffer(data)?data:JSON.stringify(data,null,2)+'\n');
  fs.renameSync(temp,file);
}
function removeRecent(root){
  const file=path.join(HOME,'recents.json');let items=[];
  try{items=JSON.parse(read(file));}catch(e){if(e.code!=='ENOENT')throw e;}
  const kept=items.filter(item=>item.root!==root);atomic(file,kept);return kept;
}
function recentProjects(){
  let items=[];try{items=JSON.parse(read(path.join(HOME,'recents.json')));}catch(e){if(e.code!=='ENOENT')throw e;}
  const names=projectNames();
  return items.map(item=>({...item,name:names[item.root]||path.basename(item.project||path.dirname(item.root))}));
}
function projectNames(){
  try{return JSON.parse(read(path.join(HOME,'project-names.json')));}catch(e){if(e.code==='ENOENT')return {};throw e;}
}
function renameRecent(root,name){
  if(!recentProjects().some(item=>item.root===root))throw Error('This project is no longer in Recents.');
  if(typeof name!=='string')throw Error('Enter a display name.');
  name=name.trim();
  if(name.length>120||/[\x00-\x1f\x7f]/.test(name))throw Error('Use a display name of up to 120 characters on one line.');
  const names=projectNames();if(name)names[root]=name;else delete names[root];
  atomic(path.join(HOME,'project-names.json'),names);
  return recentProjects();
}
function walk(dir, count={n:0}, depth=0) {
  if(depth>12) return [];
  const files=[];
  for(const e of fs.readdirSync(dir,{withFileTypes:true}).sort((a,b)=>a.name.localeCompare(b.name))) {
    if(++count.n>10000) throw Error('Project contains too many files. Open the main .tex directly.');
    if(e.name.startsWith('.') || ['output','node_modules','build','dist'].includes(e.name)||e.isSymbolicLink()) continue;
    const p=path.join(dir,e.name);
    if(e.isDirectory()) files.push(...walk(p,count,depth+1));
    else if(e.name.toLowerCase().endsWith('.tex')) files.push(p);
  }
  return files;
}
const stripComments = s => s.replace(/(?<!\\)%.*$/gm,'');
function declaredRoot(file, seen=new Set()) {
  if(seen.has(file)) throw Error('Circular % !TeX root declaration: '+file);
  seen.add(file);
  const m=read(file).match(/^\s*%\s*!\s*(?:TEX|TeX)\s+root\s*=\s*(.+?)\s*$/im);
  if(!m) return file;
  const target=path.resolve(path.dirname(file),m[1].replace(/^['"]|['"]$/g,''));
  if(!fs.existsSync(target)) throw Error('Declared root does not exist: '+target);
  return declaredRoot(fs.realpathSync(target),seen);
}
function includes(root, target, seen=new Set(), cwd=path.dirname(root)) {
  if(root===target) return true;
  if(seen.has(root)||!fs.existsSync(root)) return false;
  seen.add(root);
  for(const m of stripComments(read(root)).matchAll(/\\(?:input|include|subfile)\s*(?:\{([^}]+)\}|([^\s{}]+))/g)) {
    const name=m[1]||m[2],rel=name.toLowerCase().endsWith('.tex')?name:name+'.tex';
    const fromRoot=path.resolve(cwd,rel),child=fs.existsSync(fromRoot)?fromRoot:path.resolve(path.dirname(root),rel);
    if(includes(child,target,seen,cwd)) return true;
  }
  return false;
}
function inspect(input) {
  input=fs.realpathSync(input);
  let project, requested, workspace, settings={};
  if(input.endsWith('.code-workspace')) {
    workspace=input;
    const w=jsonc(read(input));
    const folders=(w.folders||[]).filter(f=>f.path);
    if(folders.length!==1) throw Error('Open a .tex inside the desired project. Multi-folder workspace files are not imported automatically.');
    project=path.resolve(path.dirname(input),folders[0].path); settings=w.settings||{};
  } else if(fs.statSync(input).isDirectory()) project=input;
  else { if(!input.toLowerCase().endsWith('.tex')) throw Error('Choose a .tex file or a project folder.'); requested=input; project=path.dirname(input); }
  const folderConfig=path.join(project,'.vscode/settings.json');
  if(fs.existsSync(folderConfig)) settings={...settings,...jsonc(read(folderConfig))};
  let candidates=[];
  if(requested) {
    const root=declaredRoot(requested);
    if(root!==requested) { candidates=[root]; project=path.dirname(root); }
    else if(/\\documentclass(?:\s*\[[\s\S]*?\])?\s*\{(?!subfiles\})/.test(stripComments(read(requested)))) candidates=[requested];
    else {
      for(let level=0;level<3;level++) {
        const files=walk(project);
        const roots=files.filter(f=>/\\documentclass(?:\s*\[[\s\S]*?\])?\s*\{(?!subfiles\})/.test(stripComments(read(f))));
        candidates=roots.filter(r=>includes(r,requested));
        if(candidates.length) break;
        if(fs.existsSync(path.join(project,'.git'))) break;
        project=path.dirname(project);
      }
    }
  } else candidates=walk(project).filter(f=>/\\documentclass(?:\s*\[[\s\S]*?\])?\s*\{(?!subfiles\})/.test(stripComments(read(f))));
  if(!candidates.length) throw Error('No unambiguous document root found. Open the intended main .tex or add a % !TeX root declaration to the subfile.');
  const actualConfig=path.join(project,'.vscode/settings.json');
  if(fs.existsSync(actualConfig)) settings={...settings,...jsonc(read(actualConfig))};
  const configs=[workspace,fs.existsSync(actualConfig)?actualConfig:null,
    ...['.latexmkrc','latexmkrc'].map(n=>path.join(project,n)).filter(fs.existsSync),
    ...['.latexmkrc','.config/latexmk/latexmkrc'].map(n=>path.join(os.homedir(),n)).filter(fs.existsSync)].filter(Boolean);
  const workspaceFiles=fs.readdirSync(project).filter(n=>n.endsWith('.code-workspace')).map(n=>path.join(project,n));
  // A root under a workspace subdirectory may load a second local rc.
  if (candidates.length === 1) {
    for (const name of ['.latexmkrc','latexmkrc']) {
      const file = path.join(path.dirname(candidates[0]),name);
      if (fs.existsSync(file) && !configs.includes(file)) configs.push(file);
    }
  }
  const configurationKey=hash(JSON.stringify(settings)+configs.map(f=>f+'\n'+read(f)).join('\n'));
  return {input,project,requested,workspace,settings,candidates,configs,workspaceFiles,configurationKey};
}
function codeApp() {
  const found=[process.env.LATEX_DESK_CODE,'/Applications/Visual Studio Code.app',path.join(os.homedir(),'Applications/Visual Studio Code.app')].filter(Boolean).find(p=>fs.existsSync(path.join(p,'Contents/Resources/app/bin/code')));
  if(!found) throw Error('VS Code is missing. Install Visual Studio Code from https://code.visualstudio.com and move it to Applications.');
  return found;
}
function codeExecutable(app=codeApp()) {
  const invalid=()=>Error("VS Code's executable is missing or its app bundle is incomplete. Reinstall Visual Studio Code in Applications, then reopen LaTeX Desk. Location: "+app);
  let name;
  try {
    name=require('child_process').execFileSync('/usr/bin/plutil',['-extract','CFBundleExecutable','raw','-o','-',path.join(app,'Contents/Info.plist')],{encoding:'utf8',stdio:['ignore','pipe','pipe']}).trim();
  } catch { throw invalid(); }
  if(!name || name==='.' || name==='..' || path.basename(name)!==name) throw invalid();
  const executable=path.join(app,'Contents/MacOS',name);
  try { if(!fs.statSync(executable).isFile()) throw invalid(); fs.accessSync(executable,fs.constants.X_OK); }
  catch { throw invalid(); }
  return executable;
}
function dependencies(native=false) {
  const missing=['latexmk','pdflatex','xelatex','lualatex','bibtex','biber','synctex','kpsewhich'].filter(t=>!fs.existsSync('/Library/TeX/texbin/'+t));
  if(missing.length) throw Error('MacTeX tools missing: '+missing.join(', ')+'.\nInstall the full MacTeX package from https://tug.org/mactex/ then reopen LaTeX Desk. No download has been started.');
  if (native) return {tex:'/Library/TeX/texbin', executable:process.execPath};
  const code=codeApp(), executable=codeExecutable(code);
  const version=JSON.parse(read(path.join(code,'Contents/Resources/app/package.json'))).version;
  const [major,minor]=version.split('.').map(Number);
  if(major===1&&minor<114)throw Error('Update VS Code to version 1.114 or newer, then reopen LaTeX Desk. Installed: '+version);
  return {code,executable,tex:'/Library/TeX/texbin',version};
}
function setup(info,root,mode,resources,native=false) {
  root=fs.realpathSync(root);
  const id=hash(root), session=path.join(HOME,'projects',id), dir=path.dirname(root), base=path.parse(root).name;
  fs.mkdirSync(session,{recursive:true});
  const manifestFile=path.join(session,'project.json');
  let previous={}; try {previous=JSON.parse(read(manifestFile));}catch{}
  const output=path.join(dir,'output'),cache=path.join(session,'cache');
  const dep=dependencies(native);
  const preview=path.join(output,base+'.pdf');
  const legacyCache=path.join(output,base.replace(/[^a-zA-Z0-9_-]/g,'_')+'-'+id.slice(0,8));
  // Only migrate the exact cache recorded by an older Desk version, never author folders.
  if(previous.schema===1&&previous.cache===legacyCache&&fs.existsSync(legacyCache)) {
    if(previous.preview===path.join(legacyCache,'preview',base+'.pdf')) {
      for(const suffix of ['.pdf','.synctex.gz']) {
        const old=previous.preview.slice(0,-4)+suffix;
        if(fs.existsSync(old))atomic(preview.slice(0,-4)+suffix,fs.readFileSync(old));
      }
    }
    const archive=fs.existsSync(cache)?path.join(session,'legacy-output-'+Date.now()):cache;
    fs.cpSync(legacyCache,archive,{recursive:true,dereference:false});
    fs.rmSync(legacyCache,{recursive:true});
  }
  const manifest={schema:2,id,root,project:info.project,requested:info.requested||root,input:info.input,
    mode:mode||previous.mode||'isolated',settings:info.settings,configs:info.configs,session,cache,output,
    preview,final:path.join(dir,base+'.pdf'),legacyPreview:previous.preview&&previous.preview!==preview?previous.preview:previous.legacyPreview,
    resources,tex:dep.tex,code:dep.code,recipe:previous.recipe||null,approved:previous.approved===true,configurationKey:info.configurationKey};
  atomic(manifestFile,manifest);
  let recents=[]; try{recents=JSON.parse(read(path.join(HOME,'recents.json')));}catch{}
  recents=recents.filter(r=>r.root!==root); recents.unshift({root,input:info.input,name:path.basename(info.project),project:info.project,mode:manifest.mode,configurationKey:info.configurationKey,opened:new Date().toISOString()});
  atomic(path.join(HOME,'recents.json'),recents.slice(0,20));
  if (native) return {...manifest, manifestFile, name:projectNames()[root] || path.basename(info.project)};
  const settings={...info.settings,
    'window.title':base+' — LaTeX Desk${separator}${activeEditorShort}',
    'workbench.colorTheme':'Light Modern','workbench.preferredLightColorTheme':'Light Modern','window.autoDetectColorScheme':false,
    'workbench.startupEditor':'none','workbench.tips.enabled':false,
    'workbench.secondarySideBar.defaultVisibility':'hidden','workbench.activityBar.location':'hidden',
    'workbench.sideBar.location':'left',
    'editor.minimap.enabled':false,'editor.wordWrap':'on','editor.fontSize':15,
    'window.restoreWindows':'all','files.hotExit':'onExitAndWindowClose',
    'workbench.editor.restoreViewState':true,'workbench.editor.enablePreview':false,
    'git.autofetch':false,
    'security.workspace.trust.enabled':true,'security.workspace.trust.startupPrompt':'always',
    'security.workspace.trust.emptyWindow':false,
    'latex-workshop.view.pdf.viewer':'tab','latex-workshop.view.pdf.tab.editorGroup':'right',
    'latex-workshop.view.pdf.internal.synctex.keybinding':'double-click',
    'latex-workshop.view.pdf.zoom':'page-width','latex-workshop.synctex.afterBuild.enabled':false,
    'latex-workshop.synctex.synctexjs.enabled':false,'latex-workshop.synctex.path':dep.tex+'/synctex',
    'latex-workshop.latex.autoBuild.run':'never','latex-workshop.latex.autoClean.run':'never',
    'latex-workshop.latex.outDir':path.dirname(manifest.preview),
    'latex-workshop.latex.auxDir':path.join(cache,'work'),
    'latex-workshop.latex.search.rootFiles.include':[path.relative(info.project,root)],
    'latex-workshop.latex.build.forceRecipeUsage':true,
    'latex-workshop.latex.recipes':[{name:'LaTeX Desk',tools:['latex-desk']}],
    'latex-workshop.latex.tools':[{name:'latex-desk',command:dep.executable,args:[path.join(resources,'runtime/build.cjs'),manifestFile],env:{ELECTRON_RUN_AS_NODE:'1'}}],
    'latexDesk.manifest':manifestFile,
  };
  // Application-scoped settings belong only in this manuscript's isolated User profile.
  // In newer VS Code, a workspace-level extensions.autoUpdate also breaks extension setup.
  const userDefaults={'telemetry.telemetryLevel':'off','chat.disableAIFeatures':true,
    'security.workspace.trust.enabled':true,'git.enabled':false,'workbench.startupEditor':'none',
    'extensions.autoUpdate':false,'extensions.autoCheckUpdates':false,'extensions.ignoreRecommendations':true,
    'update.mode':'none','update.showReleaseNotes':false};
  for(const key of Object.keys(userDefaults)) delete settings[key];
  // Multi-root workspace configuration has no resource-folder settings scope for these window-scoped preferences.
  const workspace=path.join(session,'LaTeX Desk.code-workspace');
  atomic(workspace,{folders:[{path:info.project,name:path.basename(info.project)}],settings});
  const userDir=path.join(session,'vscode');
  const userSettings=path.join(userDir,'User/settings.json');
  const previousSettings=fs.existsSync(userSettings)?jsonc(read(userSettings)):{};
  atomic(userSettings,{...previousSettings,...userDefaults});
  atomic(path.join(userDir,'User/keybindings.json'),[
    {key:'cmd+alt+j',command:'latexDesk.sync'}, {key:'cmd+alt+b',command:'latexDesk.build'},
    {key:'cmd+alt+v',command:'latexDesk.preview'}, {key:'cmd+b',command:'latexDesk.files'}]);
  return {...manifest,manifestFile,workspace,userDir};
}
module.exports={HOME,hash,read,jsonc,atomic,removeRecent,recentProjects,renameRecent,walk,declaredRoot,includes,inspect,codeApp,codeExecutable,dependencies,setup};
