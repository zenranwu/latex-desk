'use strict';
const fs=require('fs'),path=require('path'),cp=require('child_process'),zlib=require('zlib');
const {read,atomic,hash}=require('./core.cjs');
function replace(s,m,out){
 const dir=path.dirname(m.root),base=path.parse(m.root).name;
 const map={'%DOC%':m.root.slice(0,-4),'%DOC_EXT%':m.root,'%DOCFILE%':base,'%DOCFILE_EXT%':path.basename(m.root),'%DIR%':dir,'%OUTDIR%':out,'%AUXDIR%':out,'%WORKSPACE_FOLDER%':m.project,'%RELATIVE_DIR%':path.relative(m.project,dir),'${workspaceFolder}':m.project};
 for(const [a,b] of Object.entries(map)) s=s.split(a).join(b);
 return s.replace(/\$\{env:([^}]+)\}/g,(_,key)=>process.env[key]||'');
}
function rcFiles(m){
 // Trust covers all candidate roots. Only the selected manuscript's settings
 // describe its output folder and job name.
 const dir=path.dirname(m.root),home=require('node:os').homedir();
 const dirs=new Set([m.project,dir,home,path.join(home,'.config','latexmk')]);
 const local=['.latexmkrc','latexmkrc'];
 return [...new Set([...m.configs.filter(p=>local.includes(path.basename(p))&&dirs.has(path.dirname(p))),
   ...local.map(n=>path.join(dir,n)).filter(fs.existsSync)])];
}
function privateWork(m){
 const work=path.join(m.cache,'work');fs.mkdirSync(work,{recursive:true});
 // RevTeX writes absolute bibliography paths; BibTeX cannot parse spaces there.
 // Keep durable caches in app data, but present a short path to all TeX tools.
 const parent=path.join('/private/tmp','latex-desk-build-'+process.getuid());
 fs.mkdirSync(parent,{recursive:true,mode:0o700});
 const st=fs.lstatSync(parent);
 if(!st.isDirectory()||st.uid!==process.getuid()||(st.mode&0o077))throw Error('Unsafe build cache alias directory: '+parent);
 const alias=path.join(parent,hash(m.session)+(m.chatWork?'-chat':''));
 if(!fs.existsSync(alias)){
  try{fs.lstatSync(alias);throw Error('Broken build cache alias: '+alias);}catch(e){if(e.code!=='ENOENT')throw e;}
  fs.symlinkSync(work,alias);
 }
 if(fs.realpathSync(alias)!==fs.realpathSync(work))throw Error('Incorrect build cache alias target: '+alias);
 return alias;
}
function plan(m){
 const dir=path.dirname(m.root),base=path.parse(m.root).name;
 const safeJob=/^[a-zA-Z0-9_-]+$/.test(base)?base:'desk-'+m.id;
 const engine=read(m.root).match(/^\s*%\s*!\s*TeX\s+(?:TS-)?program\s*=\s*(\S+)/im)?.[1]?.toLowerCase();
 const flags={pdflatex:'-pdf',xelatex:'-xelatex',lualatex:'-lualatex',latexmk:null};
 const rc=m.chatWork ? [] : rcFiles(m),texts=rc.map(read).join('\n');
 let out=replace(String(m.settings['latex-workshop.latex.outDir']||'%DIR%'),m,dir);
 if(out===dir) {
   const d=[...texts.matchAll(/\$out_dir\s*=\s*(['"])(.*?)\1/g)].pop();
   if(d) out=d[2];
 }
 out=path.resolve(dir,out);
 const job=m.settings['latex-workshop.latex.jobname'] || [...texts.matchAll(/\$jobname\s*=\s*(['"])(.*?)\1/g)].pop()?.[2]||base;
 if(m.mode==='existing' && Array.isArray(m.settings['latex-workshop.latex.recipes'])) {
   const recipes=m.settings['latex-workshop.latex.recipes'],tools=m.settings['latex-workshop.latex.tools']||[];
   const magicRecipe=read(m.root).match(/^\s*%\s*!\s*LW\s+recipe\s*=\s*(.+?)\s*$/im)?.[1];
   const selected=recipes.find(r=>r.name===(m.recipe||magicRecipe))||(!magicRecipe?recipes.find(r=>r.name===m.settings['latex-workshop.latex.recipe.default'])||recipes[0]:undefined);
   if(!selected) throw Error('No project recipe selected.');
   const steps=selected.tools.map(name=>{
     if(typeof name!=='string') throw Error('Inline/function recipe tools are not supported. Use a named local command.');
     const tool=tools.find(t=>t.name===name); if(!tool) throw Error('Project recipe tool not found: '+name);
     if(tool.command==='latex-desk') throw Error('Recursive LaTeX Desk recipe.');
     const args=(tool.args||[]).map(s=>replace(s,m,out));
     if(args.some(s=>/%(?:[A-Z_]+)%|\$\{/.test(s))) throw Error('Unsupported recipe placeholder; review the project recipe in Settings.');
     return {command:replace(tool.command,m,out),args,env:Object.fromEntries(Object.entries(tool.env||{}).map(([k,v])=>[k,replace(String(v),m,out)])),cwd:path.resolve(dir,replace(m.settings['latex-workshop.latex.build.fromFolder']||dir,m,out))};
   });
   return {steps,pdf:path.join(out,job+'.pdf'),aux:out,engine:'project recipe: '+selected.name};
 }
 if(engine && !(engine in flags)) throw Error('Unsupported TeX program "'+engine+'". Choose a project recipe or use pdfLaTeX, XeLaTeX, or LuaLaTeX.');
 const args=['-interaction=nonstopmode','-file-line-error','-synctex=1'];
 for(const file of rc){
  const parent=path.dirname(file);
  if(parent!==dir&&parent===m.project)args.push('-r',file);
 }
 try{if(JSON.parse(read(path.join(m.session,'status.json'))).state==='failed')args.push('-g');}catch{}
 // latexmk loads the author's rc files normally. Keep their engine selection unless a magic comment explicitly selects one.
 if(flags[engine]) args.push(flags[engine]);
 else args.push('-e','$pdf_mode = 1 if $pdf_mode == 0;');
 if(m.mode==='isolated') {
   const work=privateWork(m);
   out=work;
   // This scoped output override is selected explicitly when an existing configuration was detected.
   args.push('-outdir='+work,'-e','$aux_dir = $out_dir; $success_cmd = ""; $failure_cmd = "";');
   args.push('-jobname='+safeJob);
 }
 args.push(m.root);
 return {steps:[{command:m.tex+'/latexmk',args,cwd:dir,env:{}}],pdf:path.join(out,(m.mode==='isolated'?safeJob:job)+'.pdf'),job:m.mode==='isolated'?safeJob:job,aux:out,engine:engine||'latexmk project configuration'};
}
function parseErrors(text,dir){
 const result=[];
 for(const line of text.split(/\r?\n/)) {
   const m=line.match(/^(.+?\.(?:tex|sty|cls|bib)):(\d+):\s*(.*)$/);
   if(m) result.push({file:path.resolve(dir,m[1].replace(/^\.\//,'')),line:Math.max(1,Number(m[2])),message:m[3]});
 }
 return result.slice(0,100);
}
function copyAtomic(source,target){if(path.resolve(source)!==path.resolve(target)) atomic(target,fs.readFileSync(source));}
function normalizedSync(file,cwd){
 const raw=zlib.gunzipSync(fs.readFileSync(file)).toString('utf8');
 return zlib.gzipSync(raw.replace(/^Input:(\d+):(.+)$/gm,(_,tag,file)=>'Input:'+tag+':'+path.resolve(cwd,file)));
}
function publishAuxiliary(m,aux,job) {
  if(m.mode!=='isolated'||!m.output)return;
  const base=path.parse(m.root).name,files=[];
  function visit(dir){for(const e of fs.readdirSync(dir,{withFileTypes:true})){
    const file=path.join(dir,e.name);
    if(e.isDirectory())visit(file);
    else if(e.isFile()&&!/\.(?:pdf|synctex(?:\.gz)?)$/i.test(e.name))files.push(file);
  }}
  visit(aux);
  const names=[];
  for(const file of files){
    const rel=path.relative(aux,file),ext=path.extname(rel);
    // Keep the familiar root names. Includes get a root-specific, collision-safe filename.
    const name=path.dirname(rel)==='.'&&rel.startsWith(job+'.')?base+rel.slice(job.length):
      base+'.'+m.id.slice(0,8)+'.'+rel.slice(0,ext?-ext.length:undefined).replace(/[^a-zA-Z0-9_-]/g,'_')+'-'+hash(rel).slice(0,8)+ext;
    copyAtomic(file,path.join(m.output,name));names.push(name);
  }
  atomic(path.join(m.session,'exported-aux.json'),names);
}
// Chat can request a build, never a command, recipe or user-supplied flags.
// Keep normal builds and their trusted project settings unchanged.
function chatPlan(m) {
 const planForChat = plan({...m, chatWork:true, mode:'isolated', configs:[], settings:{},
   cache:path.join(m.cache,'project-chat')});
 const step=planForChat.steps[0];
 step.args.unshift('-norc','-g','-no-shell-escape');
 step.env={...step.env,shell_escape:'f',openout_any:'p',openin_any:'p'};
 step.args[step.args.length-1]='./'+path.basename(m.root);
 return planForChat;
}
async function build(manifestFile,output=()=>{},abortSignal,options={}){
 const m=JSON.parse(read(manifestFile)),lock=path.join(m.session,'build.lock');
 fs.mkdirSync(m.session,{recursive:true});
 try {fs.writeFileSync(lock,String(process.pid),{flag:'wx'});} catch(e){
   const pid=Number(read(lock));
   try{process.kill(pid,0);throw Error('This manuscript is already compiling. Wait for it to finish.');}catch(k){if(k.code!=='ESRCH')throw k;}
   fs.unlinkSync(lock);fs.writeFileSync(lock,String(process.pid),{flag:'wx'});
 }
 let child,log='',backup,finalExisted=fs.existsSync(m.final),logFile=path.join(m.session,'build.log');
 const previewSync=m.preview.slice(0,-4)+'.synctex.gz',savedPreview=[];
 const append=s=>{log+=s;fs.appendFileSync(logFile,s);output(s);};
 fs.writeFileSync(logFile,'');
 let result;
 try {
   if(finalExisted) {backup=path.join(m.session,'last-final.pdf');copyAtomic(m.final,backup);}
   // Author recipes may write directly to output/<root>.pdf. Roll back that
   // preview and its matching SyncTeX as well as the root-level deliverable.
   for(const [target,name] of [[m.preview,'last-preview.pdf'],[previewSync,'last-preview.synctex.gz']]){
     const existed=fs.existsSync(target),saved=path.join(m.session,name);
     if(existed)copyAtomic(target,saved);
     savedPreview.push({target,existed,saved});
   }
   const p=options.assistant ? chatPlan(m) : plan(m);
   // A successful exit alone is not proof of fresh output. Only discard
   // scratch products of a previous chat build, never the published PDF.
   if(options.assistant) {
     fs.rmSync(p.pdf,{force:true});
     fs.rmSync(p.pdf.slice(0,-4)+'.synctex.gz',{force:true});
   }
   fs.mkdirSync(p.aux,{recursive:true});fs.mkdirSync(path.dirname(m.preview),{recursive:true});
   // \include writes nested .aux files; pre-create only safe relative directories found in the source tree.
   const {walk}=require('./core.cjs');
   for(const file of walk(m.project)) {
     for(const mt of read(file).matchAll(/\\include\s*\{([^}]+)\}/g)) {
       const target=path.resolve(p.aux,path.dirname(mt[1]));
       if(target.startsWith(p.aux+path.sep)) fs.mkdirSync(target,{recursive:true});
     }
   }
   atomic(path.join(m.session,'status.json'),{state:'building',root:m.root,started:new Date().toISOString()});
   const stop=()=>{if(child?.pid){try{process.kill(-child.pid,'SIGTERM');}catch{}}};
   abortSignal?.addEventListener('abort',stop);
   try {
     for(const step of p.steps){
       if(abortSignal?.aborted) throw Error('Build cancelled.');
       append('LaTeX Desk: '+p.engine+'\n'+JSON.stringify([step.command,...step.args])+'\n');
       const code=await new Promise((resolve,reject)=>{
         const texCache=path.join(m.session,'texmf-var');fs.mkdirSync(texCache,{recursive:true});
         child=cp.spawn(step.command,step.args,{cwd:step.cwd,detached:true,env:{...process.env,PATH:m.tex+':/usr/bin:/bin:/usr/sbin:/sbin:'+process.env.PATH,LC_ALL:'C',TEXMFVAR:texCache,TEXMFCACHE:texCache,max_print_line:'10000',...step.env},stdio:['ignore','pipe','pipe']});
         child.stdout.on('data',b=>append(b.toString())); child.stderr.on('data',b=>append(b.toString()));
         child.once('error',reject);child.once('close',(code,signal)=>resolve(signal?1:code));
       });
       if(code!==0) throw Error(abortSignal?.aborted?'Build cancelled.':'LaTeX compilation failed. Open Problems for source locations or Build Log for details.');
     }
   } finally {abortSignal?.removeEventListener('abort',stop);}
   if(!fs.existsSync(p.pdf)) throw Error('Build finished but PDF was not found at '+p.pdf+'. Check the project output directory / job name.');
   if(!fs.readFileSync(p.pdf).subarray(0,5).equals(Buffer.from('%PDF-'))) throw Error('Compiler output is not a PDF.');
   const sync=p.pdf.slice(0,-4)+'.synctex.gz';
   // Stage the PDF and matching SyncTeX before refreshing the viewer.
   publishAuxiliary(m,p.aux,p.job);
   if(fs.existsSync(sync)) atomic(m.preview.slice(0,-4)+'.synctex.gz',normalizedSync(sync,path.dirname(m.root)));
   else fs.rmSync(m.preview.slice(0,-4)+'.synctex.gz',{force:true});
   copyAtomic(p.pdf,m.preview);copyAtomic(p.pdf,m.final);
   result={state:'success',root:m.root,preview:m.preview,pdf:m.final,synctex:fs.existsSync(sync),finished:new Date().toISOString(),engine:p.engine,errors:[]};
   append('\nLaTeX Desk: PDF published successfully.\n');
 } catch(e) {
   for(const {target,existed,saved} of savedPreview){if(existed)copyAtomic(saved,target);else fs.rmSync(target,{force:true});}
   if(backup&&fs.existsSync(backup)) copyAtomic(backup,m.final);
   else if(!finalExisted) fs.rmSync(m.final,{force:true});
   result={state:'failed',root:m.root,message:e.message,finished:new Date().toISOString(),errors:parseErrors(log,path.dirname(m.root)),pdf:finalExisted?m.final:null};
   append('\nLaTeX Desk: '+e.message+' Last successful PDF preserved.\n');
 } finally {fs.rmSync(lock,{force:true});}
 atomic(path.join(m.session,'status.json'),result);
 return result;
}
module.exports={plan,chatPlan,build,parseErrors,normalizedSync,replace};
if(require.main===module){
 const abort=new AbortController();process.on('SIGTERM',()=>abort.abort());process.on('SIGINT',()=>abort.abort());
 build(process.argv[2],s=>process.stdout.write(s),abort.signal).then(r=>{process.exitCode=r.state==='success'?0:1;}).catch(e=>{console.error(e.message);process.exitCode=1;});
}
