'use strict';
const fs=require('fs'),fsp=fs.promises,path=require('path'),crypto=require('crypto');
const {atomic}=require('./core.cjs');
const fingerprint=s=>s?[s.dev,s.ino,s.size,s.mtimeMs,s.ctimeMs].join(':'):'';
const hash=b=>crypto.createHash('sha256').update(b).digest('hex');
const valid=b=>b.subarray(0,5).toString()==='%PDF-'&&/%%EOF\s*$/.test(b.subarray(-2048).toString('latin1'));
class PdfRefresh {
 constructor(m,{isBuilding=()=>false,refresh=()=>{}}={}){this.m=m;this.isBuilding=isBuilding;this.refresh=refresh;this.seen=null;this.busy=false;this.disposed=false;}
 blocked(){return this.disposed||this.isBuilding()||fs.existsSync(path.join(this.m.session,'build.lock'));}
 async stats(){return Promise.all([this.m.final,this.m.preview].map(async file=>{try{const stat=await fsp.stat(file);return stat.isFile()?stat:null;}catch(e){if(e.code==='ENOENT')return null;throw e;}}));}
 async check(){
  if(this.busy||this.blocked())return false;this.busy=true;
  try{
   const stats=await this.stats(),signatures=stats.map(fingerprint);
   if(this.seen&&signatures.every((s,i)=>s===this.seen[i]))return false;
   const changed=signatures.map((s,i)=>!!s&&(!this.seen||s!==this.seen[i]));
   const indices=[0,1].filter(i=>changed[i]).sort((a,b)=>stats[b].mtimeMs-stats[a].mtimeMs||b-a);
   if(!indices.length)return false;
   // On first open choose the newest available copy. Thereafter use the file that changed.
   const index=indices[0],source=[this.m.final,this.m.preview][index];
   const bytes=await fsp.readFile(source);
   if(!valid(bytes))return false; // External editors may truncate and rewrite in stages.
   await new Promise(resolve=>setTimeout(resolve,180));
   const after=await this.stats();
   if(after.some((s,i)=>fingerprint(s)!==signatures[i])||this.blocked())return false;
   let copied=false;
   if(index===0&&path.resolve(this.m.final)!==path.resolve(this.m.preview)){
    let current;try{current=await fsp.readFile(this.m.preview);}catch(e){if(e.code!=='ENOENT')throw e;}
    // Recheck after I/O so compilation or a newer external preview always wins.
    const latest=await this.stats();
    if(latest.some((s,i)=>fingerprint(s)!==signatures[i])||this.blocked())return false;
    if(!current||hash(bytes)!==hash(current)){atomic(this.m.preview,bytes);copied=true;}
   }
   // Remember only the bytes we validated; a later source save must be retried.
   this.seen=signatures.slice();
   if(copied)this.seen[1]=fingerprint(fs.statSync(this.m.preview));
   if(!this.disposed){await this.refresh({source,copied});return true;}
   return false;
  }catch(e){if(e.code==='ENOENT')return false;throw e;}finally{this.busy=false;}
 }
 dispose(){this.disposed=true;}
}
module.exports={PdfRefresh};
