'use strict';
const fs=require('fs'),path=require('path'),assert=require('assert/strict');
const {PdfRefresh}=require('../runtime/pdf-refresh.cjs');
const base=path.join(__dirname,'fixtures/PDF Refresh'),session=path.join(__dirname,'state/pdf-refresh');
fs.rmSync(base,{force:true,recursive:true});fs.mkdirSync(base,{recursive:true});fs.mkdirSync(session,{recursive:true});fs.rmSync(path.join(session,'build.lock'),{force:true});
const m={session,final:path.join(base,'main.pdf'),preview:path.join(base,'output/main.pdf')};fs.mkdirSync(path.dirname(m.preview),{recursive:true});
const pdf=text=>Buffer.from('%PDF-1.7\n'+text+'\n%%EOF\n');
let stamp=Date.now(),count=0,building=false;const checks=[];
function put(file,bytes){fs.writeFileSync(file,bytes);stamp+=1000;fs.utimesSync(file,stamp/1000,stamp/1000);}
async function settle(watcher){const deadline=Date.now()+6000;while(Date.now()<deadline){if(await watcher.check())return true;await new Promise(r=>setTimeout(r,60));}throw Error('PDF did not refresh before deadline');}
async function run(){
 put(m.preview,pdf('old'));put(m.final,pdf('external while closed'));
 const watcher=new PdfRefresh(m,{isBuilding:()=>building,refresh:()=>count++});
 assert.equal(await settle(watcher),true);assert.deepEqual(fs.readFileSync(m.preview),pdf('external while closed'));checks.push('First open displays the newest final PDF');
 assert.equal(await watcher.check(),false);assert.equal(count,1);checks.push('Unchanged files do not repeatedly refresh');
 put(m.final,pdf('external save'));await settle(watcher);assert.deepEqual(fs.readFileSync(m.preview),pdf('external save'));checks.push('External final PDF save updates the preview');
 put(m.final+'.new',pdf('atomic replacement'));fs.renameSync(m.final+'.new',m.final);await settle(watcher);assert.deepEqual(fs.readFileSync(m.preview),pdf('atomic replacement'));checks.push('External atomic rename saves are detected');
 const good=fs.readFileSync(m.preview);put(m.final,Buffer.from('%PDF-1.7\nincomplete'));assert.equal(await watcher.check(),false);assert.deepEqual(fs.readFileSync(m.preview),good);checks.push('Partial external writes keep the previous good preview');
 put(m.final,pdf('finished write'));await settle(watcher);assert.deepEqual(fs.readFileSync(m.preview),pdf('finished write'));checks.push('Completed external write is picked up on retry');
 put(m.preview,pdf('edited output copy'));await settle(watcher);assert.deepEqual(fs.readFileSync(m.final),pdf('finished write'));assert.deepEqual(fs.readFileSync(m.preview),pdf('edited output copy'));checks.push('Direct preview edits refresh without overwriting the final');
 put(m.final,pdf('deferred'));building=true;assert.equal(await watcher.check(),false);building=false;fs.writeFileSync(path.join(session,'build.lock'),'test');assert.equal(await watcher.check(),false);fs.unlinkSync(path.join(session,'build.lock'));await settle(watcher);assert.deepEqual(fs.readFileSync(m.preview),pdf('deferred'));checks.push('Build activity and build locks defer PDF mirroring');
 put(m.final,pdf('race'));const pending=watcher.check();setTimeout(()=>{building=true;},40);assert.equal(await pending,false);assert.deepEqual(fs.readFileSync(m.preview),pdf('deferred'));building=false;await settle(watcher);checks.push('Build beginning during stability check cannot be overwritten');
 fs.unlinkSync(m.final);assert.equal(await watcher.check(),false);assert.deepEqual(fs.readFileSync(m.preview),pdf('race'));checks.push('Deleted final does not remove the preview');
 put(m.final,pdf('return'));await settle(watcher);assert.deepEqual(fs.readFileSync(m.preview),pdf('return'));checks.push('A recreated final resumes refreshing');
 const before=count;watcher.dispose();put(m.final,pdf('after disposal'));assert.equal(await watcher.check(),false);assert.equal(count,before);checks.push('Disposed monitors stop refreshing');
 fs.writeFileSync(path.join(__dirname,'pdf-refresh-report.json'),JSON.stringify({passed:checks.length,checks},null,2));console.log(checks.length+' PDF refresh checks passed.');
}
run().catch(e=>{console.error(e);process.exitCode=1;});
