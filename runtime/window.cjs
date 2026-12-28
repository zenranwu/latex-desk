'use strict';
// One child per native window. The app is the sole authority on editor state.
// Keep socket creation, TeX, and filesystem polling off the AppKit thread.
const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const readline = require('node:readline');
const {socketDir,check} = require('./mcp.cjs');
const {build} = require('./build.cjs');
const {PdfRefresh} = require('./pdf-refresh.cjs');
const {manuscriptFiles} = require('./manuscript.cjs');
const {read,hash} = require('./core.cjs');

function run(manifest) {
  const m = JSON.parse(read(manifest));
  if (!m.approved || path.join(m.session,'project.json') !== manifest) throw Error('Untrusted manuscript.');
  let server, shared, controller, stopped=false, next=0;
  const connections = new Set(), pending = new Map();
  const send = event=>{ if (!stopped) process.stdout.write(JSON.stringify(event)+'\n'); };
  const watcher = new PdfRefresh(m,{isBuilding:()=>!!controller,refresh:()=>send({type:'refresh'})});

  // Watch only the manuscript graph, not the whole project folder. Changes
  // made outside the app invalidate the badge even if another chapter is open.
  let sources = manuscriptFiles(m);
  function stamps() {
    return sources.map(rel=>{
      const st=fs.lstatSync(path.join(m.project,rel),{throwIfNoEntry:false});
      return st ? [st.ino,st.size,st.mtimeMs,st.ctimeMs].join(':') : '-';
    }).join('|');
  }
  let observed=stamps();
  function track(external) {
    sources=manuscriptFiles(m);
    observed=stamps();
    send({type:'files',files:sources,external});
  }
  function checkSources() {
    if (observed !== stamps()) track(true);
  }
  function revoke() {
    shared = null;
    server?.close();
    server = null;
    for (const socket of connections) socket.destroy();
    pending.clear();
  }
  function share(documentId) {
    revoke();
    if (!documentId) return;
    if (!/^[a-f0-9]{32}$/.test(documentId)) throw Error('Invalid window identifier.');
    shared = documentId;
    server = net.createServer(socket=>{
      connections.add(socket);
      let data='', key=++next;
      socket.setTimeout(12000,()=>socket.destroy());
      socket.on('error',()=>socket.destroy());
      socket.on('close',()=>{ connections.delete(socket); pending.delete(key); });
      socket.setEncoding('utf8');
      socket.on('data',chunk=>{
        data+=chunk;
        if (data.length > 5000000) return socket.destroy();
        if (!data.includes('\n')) return;
        socket.pause();
        try {
          const {name,args} = JSON.parse(data);
          check(name,args);
          if (documentId !== shared || (name!=='list_documents' && args.documentId !== shared))
            throw Error('Stale manuscript. Use list_documents.');
          checkSources();
          const files = manuscriptFiles(m);
          if (args.path && !files.includes(args.path)) throw Error('File is not part of this manuscript.');
          pending.set(key,socket);
          send({type:'request',key,documentId,name,args,files});
        } catch(e) {socket.end(JSON.stringify({error:e.message}));}
      });
    });
    server.on('error',e=>{ if (documentId === shared) { revoke(); send({type:'shareError',message:e.message}); } });
    server.listen(path.join(socketDir(),documentId+'.sock'));
  }
  async function compile(assistant) {
    if (controller) return;
    controller = new AbortController();
    let result;
    try {
      const latest = JSON.parse(read(manifest));
      if (!latest.approved || latest.root !== m.root || latest.configurationKey !== m.configurationKey)
        throw Error('Reopen this manuscript to review changed project settings.');
      const fingerprint=hash(JSON.stringify(m.settings)+m.configs.map(f=>f+'\n'+read(f)).join('\n'));
      if (fingerprint!==m.configurationKey || ['.latexmkrc','latexmkrc'].some(name=>{
        const file=path.join(path.dirname(m.root),name);
        return fs.existsSync(file) && !m.configs.includes(file);
      })) throw Error('Compiler settings changed. Reopen this manuscript to review them.');
      result = await build(manifest,undefined,controller.signal,{assistant});
      checkSources();
    } catch (e) {result={state:'failed',message:e.message,errors:[]};}
    controller=null;
    send({type:'built',result});
    if (stopped) process.exit();
  }
  const timer = setInterval(async()=>{
    try {checkSources();await watcher.check();}
    catch(e) {send({type:'warning',message:e.message});}
  },1200);
  function shutdown() {
    if (stopped) return;
    stopped=true;
    clearInterval(timer);
    watcher.dispose();
    revoke();
    if (controller) controller.abort();
    else process.exit();
  }
  const lines = readline.createInterface({input:process.stdin,crlfDelay:Infinity});
  lines.on('line',line=>{
    try {
      const command=JSON.parse(line);
      switch (command.type) {
        case 'share': share(command.documentId); break;
        case 'reply': {
          const socket=pending.get(command.key);
          if (socket) socket.end(JSON.stringify({result:command.result,error:command.error}));
          pending.delete(command.key);
          break;
        }
        case 'build': void compile(command.assistant === true); break;
        case 'stop': controller?.abort(); break;
        case 'refresh': void watcher.check().catch(()=>{}); break;
        case 'files': track(false); break;
      }
    } catch(e) {send({type:'warning',message:e.message});}
  });
  lines.on('close',shutdown);
  process.on('SIGTERM',shutdown);
  process.stdout.on('error',shutdown);
}
if (require.main===module) run(process.argv[2]);
