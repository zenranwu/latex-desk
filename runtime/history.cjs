'use strict';
// Saved-source history is independent of manuscript files and of Git.
const fs=require('fs'),fsp=fs.promises,path=require('path'),crypto=require('crypto');
const {atomic}=require('./core.cjs');
const EXTENSIONS=new Set(['.tex','.bib','.sty','.cls','.bst','.bbx','.cbx','.lbx','.def','.cfg','.ltx','.dtx','.ins','.tikz','.pgf','.md','.txt','.csv','.tsv']);
const SKIP=new Set(['output','build','dist','node_modules']);
const MAX_FILE=2*1024*1024,MAX_TOTAL=20*1024*1024,MAX_ENTRIES=10000,MAX_FILES=2000;
const digest=bytes=>crypto.createHash('sha256').update(bytes).digest('hex');
const revisionPattern=/^\d{13}-[a-f0-9]{16}$/;
function relativeSource(project,file,anyEntry=false){
 const rel=path.relative(project,file);
 if(!rel||path.isAbsolute(rel)||rel==='..'||rel.startsWith('..'+path.sep))return null;
 const parts=rel.split(path.sep);
 if(parts.some(p=>p.startsWith('.')||SKIP.has(p))||(!anyEntry&&!EXTENSIONS.has(path.extname(file).toLowerCase())))return null;
 return parts.join('/');
}
function changes(before,after){
 return [...new Set([...Object.keys(before),...Object.keys(after)])].sort().filter(file=>before[file]!==after[file]).map(file=>({file,kind:!before[file]?'Added':!after[file]?'Deleted':'Modified'}));
}
class History {
 constructor(manifest){
  this.project=path.resolve(manifest.project);this.dir=path.join(manifest.session,'history');
  this.root=manifest.root;this.queue=Promise.resolve();
  this.stableId=manifest.stableId;
  this.roots=new Set([this.root, ...(this.stableId ? manifest.previousRoots || [] : [])]);
 }
 run(fn){const job=this.queue.then(fn);this.queue=job.catch(()=>{});return job;}
 async scan(override){
  const files=Object.create(null),contents=new Map();let entries=0,total=0;
  const visit=async(dir,depth)=>{
   if(depth>24)throw Error('Source history paused: project nesting exceeds 24 levels.');
   for(const entry of await fsp.readdir(dir,{withFileTypes:true})){
    if(++entries>MAX_ENTRIES)throw Error('Source history paused: project contains more than 10,000 entries.');
    if(entry.name.startsWith('.')||SKIP.has(entry.name)||entry.isSymbolicLink())continue;
    const file=path.join(dir,entry.name);
    if(entry.isDirectory()){await visit(file,depth+1);continue;}
    const rel=relativeSource(this.project,file);if(!entry.isFile()||!rel)continue;
    // Reject races and symlinks instead of turning an incomplete scan into deletions.
    const handle=await fsp.open(file,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW);
    let bytes;
    try{
     const stat=await handle.stat();
     if(!stat.isFile()||stat.size>MAX_FILE)throw Error('Source history paused: '+rel+' exceeds the 2 MB text-file limit.');
     if(await fsp.realpath(file)!==file)throw Error('Source history paused: a source path changed during capture.');
     bytes=await handle.readFile();
     const after=await handle.stat();
     if(stat.size!==after.size||stat.mtimeMs!==after.mtimeMs)throw Error('Source history paused: '+rel+' changed during capture. Try Refresh.');
    }finally{await handle.close();}
    if(override?.file===file)bytes=override.bytes;
    if(bytes.length>MAX_FILE)throw Error('Source history paused: '+rel+' exceeds the 2 MB text-file limit.');
    try{new TextDecoder('utf-8',{fatal:true}).decode(bytes);}catch{throw Error('Source history paused: '+rel+' is not UTF-8 text.');}
    if(bytes.includes(0))throw Error('Source history paused: '+rel+' contains binary data.');
    total+=bytes.length;
    if(total>MAX_TOTAL||Object.keys(files).length>=MAX_FILES)throw Error('Source history paused: snapshot exceeds 20 MB or 2,000 source files.');
    const hash=digest(bytes);files[rel]=hash;contents.set(hash,bytes);
   }
  };
  await visit(this.project,0);
  if(override&&!Object.hasOwn(files,relativeSource(this.project,override.file)))throw Error('Saved source moved during capture. Try Refresh.');
  return {files,contents};
 }
 async revisionIds(){
  let names;try{names=await fsp.readdir(path.join(this.dir,'revisions'));}catch(e){if(e.code==='ENOENT')return [];throw e;}
  return names.filter(n=>revisionPattern.test(n.slice(0,-5))&&n.endsWith('.json')).sort().reverse().map(n=>n.slice(0,-5));
 }
 async list(){
  const result=[];
  for(const id of await this.revisionIds())result.push(await this.read(id));
  const labels=this.labels();return result.map(r=>({...r,label:labels[r.id]||''}));
 }
 async read(id){
  if(!revisionPattern.test(id))throw Error('Unknown history version.');
  const revision=JSON.parse(await fsp.readFile(path.join(this.dir,'revisions',id+'.json'),'utf8'));
  if(revision.schema!==1||revision.id!==id||!this.roots.has(revision.root)||
     (revision.stableId && revision.stableId!==this.stableId)||!revision.files||Array.isArray(revision.files))throw Error('Invalid history version.');
  for(const [file,hash] of Object.entries(revision.files))if(relativeSource(this.project,path.join(this.project,file))!==file||!/^[a-f0-9]{64}$/.test(hash))throw Error('Invalid history source entry.');
  return revision;
 }
 labels(){try{return JSON.parse(fs.readFileSync(path.join(this.dir,'labels.json'),'utf8'));}catch(e){if(e.code==='ENOENT')return {};throw e;}}
 label(id,value){return this.run(async()=>{
  await this.read(id);value=String(value).trim();
  if(value.length>120||/[\x00-\x1f\x7f]/.test(value))throw Error('Use a version name of up to 120 characters on one line.');
  const labels=this.labels();if(value)labels[id]=value;else delete labels[id];atomic(path.join(this.dir,'labels.json'),labels);
 });}
 capture(reason='Saved source',override,force=false){return this.run(async()=>{
  const {files,contents}=await this.scan(override),latest=(await this.revisionIds())[0],previous=latest?await this.read(latest):undefined;
  const changed=changes(previous?.files||{},files);
  if(previous&&!changed.length&&!force)return previous;
  await fsp.mkdir(path.join(this.dir,'objects'),{recursive:true,mode:0o700});
  await fsp.mkdir(path.join(this.dir,'revisions'),{recursive:true,mode:0o700});
  for(const [hash,bytes] of contents){
   const target=path.join(this.dir,'objects',hash);
   try{await fsp.writeFile(target,bytes,{flag:'wx',mode:0o600});}catch(e){if(e.code!=='EEXIST')throw e;if(digest(await fsp.readFile(target))!==hash)throw Error('A stored history object is damaged.');}
  }
  // Monotonic IDs preserve event order even if the wall clock moves backwards.
  const stamp=Math.max(Date.now(),previous?Number(previous.id.slice(0,13))+1:0);
  const revision={schema:1,id:stamp+'-'+crypto.randomBytes(8).toString('hex'),created:new Date().toISOString(),root:this.root,stableId:this.stableId,reason,files,changed};
  atomic(path.join(this.dir,'revisions',revision.id+'.json'),revision);
  return revision;
 });}
 async content(id,file){
  const revision=await this.read(id);if(!Object.hasOwn(revision.files,file))return '';
  const hash=revision.files[file],bytes=await fsp.readFile(path.join(this.dir,'objects',hash));
  if(digest(bytes)!==hash)throw Error('A stored history object is damaged.');
  return bytes.toString('utf8');
 }
}
module.exports={History,relativeSource,changes};
