'use strict';
const fs=require('fs'),path=require('path');const m=JSON.parse(fs.readFileSync(path.join(__dirname,'state/feature-ui-manifest.json')));
async function request(command,extra={}){
 const id=Date.now()+Math.random();fs.writeFileSync(path.join(m.session,'qa-request.json'),JSON.stringify({id,command,...extra}));
 const deadline=Date.now()+20000;while(Date.now()<deadline){try{const reply=JSON.parse(fs.readFileSync(path.join(m.session,'qa-response.json')));if(reply.id===id){if(reply.error)throw Error(reply.error);return reply;}}catch(e){if(e.code!=='ENOENT'&&!(e instanceof SyntaxError))throw e;}await new Promise(r=>setTimeout(r,100));}throw Error('Feature QA timeout: '+command);
}
module.exports={request,m};
if(require.main===module)request(process.argv[2]||'snapshot',process.argv[3]?JSON.parse(process.argv[3]):{}).then(r=>console.log(JSON.stringify(r,null,2))).catch(e=>{console.error(e);process.exitCode=1;});
