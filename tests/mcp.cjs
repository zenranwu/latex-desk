'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const {check,dispatch} = require('../runtime/mcp.cjs');
const {manuscriptFiles} = require('../runtime/manuscript.cjs');
const project = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'desk-mcp-')));
async function main() {
  const root = path.join(project,'main.tex');
  fs.writeFileSync(root,String.raw`\documentclass{article}
% \input{unrelated}
\input{chapters/one}
\bibliography{a, b}
\input{.hidden}
\include{outside}
\input{output/log}
\include{big}
`);
  fs.mkdirSync(path.join(project,'chapters'));
  fs.mkdirSync(path.join(project,'output'));
  fs.writeFileSync(path.join(project,'chapters/one.tex'),'\\input{two}\\input{main}');
  fs.writeFileSync(path.join(project,'chapters/two.tex'),'\\addbibresource[location=local]{c.bib}');
  for(const file of ['a.bib','b.bib','c.bib','unrelated.tex','.hidden.tex','output/log.tex']) fs.writeFileSync(path.join(project,file),'data');
  fs.symlinkSync('unrelated.tex',path.join(project,'outside.tex'));
  fs.writeFileSync(path.join(project,'big.tex'),Buffer.alloc(2*1024*1024+1));
  assert.deepEqual(manuscriptFiles({root,project}),['main.tex','chapters/one.tex','chapters/two.tex','c.bib','a.bib','b.bib']);
  const message={jsonrpc:'2.0',id:1};
  const reply=await dispatch({...message,method:'initialize',params:{protocolVersion:'2025-06-18'}});
  assert.equal(reply.result.protocolVersion,'2025-06-18');
  assert.equal(await dispatch({jsonrpc:'2.0',method:'notifications/initialized'}),undefined);
  assert.equal((await dispatch({...message,method:'tools/list'})).result.tools.length,8);
  assert.equal((await dispatch({...message,method:'unsupported'})).error.code,-32601);
  assert.equal((await dispatch({...message,method:'tools/call',params:{name:'edit_source',arguments:{}}})).result.isError,true);
  const documentId='f'.repeat(32);
  const edit={documentId,path:'main.tex',revision:'a',edits:[{oldText:'x',newText:'y'}]};
  check('edit_source',edit);
  check('read_source',{documentId,startLine:2,maxLines:400});
  assert.throws(()=>check('edit_source',{...edit,documentId:'../other'}));
  assert.throws(()=>check('edit_source',{...edit,edits:[]}));
  assert.throws(()=>check('edit_source',{...edit,edits:[{oldText:'',newText:'anything'}]}));
  assert.throws(()=>check('edit_selection',edit));
  assert.throws(()=>check('show_source',{documentId,path:'main.tex',line:-1}));
  assert.throws(()=>check('read_source',{documentId,extra:0}));
  assert.throws(()=>check('read_source',{documentId,path:'\ud800'}));
  assert.throws(()=>check('run_command',{documentId}));
  console.log('MCP handshake, validation, source graph and project boundaries passed.');
}
main().finally(()=>fs.rmSync(project,{recursive:true,force:true}));
