'use strict';
const fs=require('fs'),path=require('path');
async function request(project,command,extra={}){
 const session=path.join(__dirname,'state/projects',project),id=Date.now()+Math.random();
 fs.writeFileSync(path.join(session,'qa-request.json'),JSON.stringify({id,command,...extra}));
 const deadline=Date.now()+20000;
 while(Date.now()<deadline){
  try{const reply=JSON.parse(fs.readFileSync(path.join(session,'qa-response.json'),'utf8'));if(reply.id===id){if(reply.error)throw Error(reply.error);return reply;}}catch(e){if(!['ENOENT'].includes(e.code)&&!(e instanceof SyntaxError))throw e;}
  await new Promise(resolve=>setTimeout(resolve,100));
 }
 throw Error('Test probe did not reply: '+project+' '+command);
}
module.exports={request};
if(require.main===module)request(process.argv[2],process.argv[3]||'snapshot',process.argv[4]?JSON.parse(process.argv[4]):{}).then(r=>console.log(JSON.stringify(r,null,2))).catch(e=>{console.error(e);process.exitCode=1;});
