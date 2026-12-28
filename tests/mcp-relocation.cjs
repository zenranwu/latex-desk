'use strict';
// macOS integration test. Launch only this build's child processes with a
// disposable home, one synthetic paper and a private MCP socket namespace.
const assert = require('node:assert/strict');
const cp = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const readline = require('node:readline');
const {setTimeout: delay} = require('node:timers/promises');

const bundle = path.resolve(process.argv[2] || path.join(__dirname, '../LaTeX Desk.app'));
const app = path.join(bundle, 'Contents/MacOS/LaTeXDesk');
const runtime = path.join(bundle, 'Contents/Resources/runtime');
assert(fs.existsSync(path.join(runtime, 'locations.cjs')), 'Build the app with location resources before running this test.');
const base = fs.mkdtempSync('/private/tmp/desk-mcp-move-');
const home = path.join(base, 'state');
Object.assign(process.env, {
  HOME: base, CFFIXED_USER_HOME: base, CODEX_HOME: path.join(base, 'codex'), LATEX_DESK_HOME: home
});
const {hash, atomic, inspect} = require(path.join(runtime, 'core.cjs'));
const session = root => path.join(home, 'projects', hash(root));
const from = path.join(base, 'Old paper'), to = path.join(base, '新的位置', 'New paper');
const oldRoot = path.join(from, 'main.tex'), newRoot = path.join(to, 'main.tex');
const source = '\\documentclass{article}\n\\begin{document}\nRelocation probe.\n\\end{document}\n';
const processes = new Map();

function launch(exe, args, pipe = false) {
  const child = cp.spawn(exe, args, {cwd: base, stdio: [pipe ? 'pipe' : 'ignore', 'pipe', 'pipe']});
  if (!pipe) child.stdout.resume();
  child.stderr.pipe(process.stderr, {end: false});
  child.on('error', e => console.error('Could not launch fixture:', e.message));
  processes.set(child, new Promise(resolve => child.once('close', () => {
    processes.delete(child);
    resolve();
  })));
  return child;
}

async function stop(child) {
  const closed = processes.get(child);
  if (!closed) return;
  child.kill('SIGTERM');
  const timer = setTimeout(() => child.kill('SIGKILL'), 5000);
  try { await closed; } finally { clearTimeout(timer); }
}

function runCLI(...args) {
  const reply = JSON.parse(cp.execFileSync(process.execPath, [path.join(runtime, 'cli.cjs'), ...args],
    {cwd: base, encoding: 'utf8', timeout: 15000}));
  assert(reply.ok, reply.error);
  return reply.result;
}

function trustFixture(root) {
  assert([oldRoot, newRoot].includes(root));
  const file = path.join(session(root), 'project.json');
  const manifest = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : {root};
  assert.equal(manifest.root, root);
  const {configurationKey, configs} = inspect(root);
  assert.deepEqual(configs, []);
  atomic(file, {...manifest, configurationKey, approved: true});
}

async function until(label, probe) {
  for (let end = Date.now() + 30000; Date.now() < end; await delay(150)) {
    const value = await probe();
    if (value) return value;
  }
  throw Error('Timeout waiting for ' + label);
}

// A server notification can arrive before a pending RPC response, even when
// there is only one outstanding request. Match by JSON-RPC ID, never by order.
function connect(server) {
  let serial = 0;
  const events = [], pending = new Map();
  const lines = readline.createInterface({input: server.stdout});
  lines.on('line', line => {
    const message = JSON.parse(line);
    if (!Object.hasOwn(message, 'id')) { events.push(message); return; }
    const waiter = pending.get(message.id);
    assert(waiter, 'Unknown response ID');
    pending.delete(message.id);
    if (message.error) waiter.reject(Object.assign(Error(message.error.message), {code: message.error.code}));
    else waiter.resolve(message.result);
  });
  lines.on('close', () => {
    for (const waiter of pending.values()) waiter.reject(Error('MCP server stopped before replying.'));
  });
  function rpc(method, params = {}) {
    const id = ++serial;
    const timer = setTimeout(() => pending.get(id)?.reject(Error('Timeout in ' + method)), 15000);
    return new Promise((resolve, reject) => {
      pending.set(id, {resolve, reject});
      server.stdin.write(JSON.stringify({jsonrpc: '2.0', id, method, params}) + '\n');
    }).finally(() => clearTimeout(timer));
  }
  async function call(name, args = {}) {
    const reply = await rpc('tools/call', {name, arguments: args});
    if (reply.isError) throw Error(reply.content[0].text);
    return reply.structuredContent;
  }
  return {rpc, call, events};
}

async function main() {
  fs.mkdirSync(from);
  fs.writeFileSync(oldRoot, source, {flag: 'wx'});
  trustFixture(oldRoot);
  atomic(path.join(session(oldRoot), 'mcp-access'), oldRoot);

  const server = launch(path.join(runtime, 'latex-desk-mcp'), [], true);
  const {rpc, call, events} = connect(server);
  const hello = await rpc('initialize', {protocolVersion: '2025-06-18', capabilities: {},
    clientInfo: {name: 'desk-relocation-test', version: '1'}});
  assert.equal(hello.capabilities.resources.subscribe, true);
  server.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');
  const documents = async () => (await call('list_documents')).documents;
  const resources = async () => (await rpc('resources/list')).resources;
  const lookup = root => until('shared window', async () => (await documents()).find(d => d.root === root));
  const open = root => launch(app, ['-ApplePersistenceIgnoreState', 'YES', '--open', root]);
  async function ready(doc) {
    await until('completed PDF', async () => {
      const status = await call('pdf_status', {documentId: doc.documentId});
      if (status.state === 'building') return false;
      assert.equal(status.state, 'success', JSON.stringify(status));
      return true;
    });
  }
  assert.deepEqual(await documents(), []);
  assert.deepEqual(await resources(), []);
  const first = open(oldRoot);
  const before = await lookup(oldRoot);
  await ready(before);
  assert.deepEqual(before.previousRoots, []);
  assert.match(before.projectId, /^[0-9a-f]{16}$/);
  const uri = 'latex-desk://location/' + before.projectId;
  const update = {jsonrpc: '2.0', method: 'notifications/resources/updated', params: {uri}};
  async function readLocation(doc) {
    const entries = await resources();
    assert.deepEqual(entries.map(item => item.uri), [uri]);
    const {contents} = await rpc('resources/read', {uri});
    assert.equal(contents.length, 1);
    assert.equal(contents[0].mimeType, 'application/json');
    assert.equal(contents[0].uri, uri);
    const {projectId, documentId, root, previousRoots} = doc;
    assert.deepEqual(JSON.parse(contents[0].text), {projectId, documentId, root, previousRoots});
  }
  async function unavailable() {
    assert.deepEqual(await documents(), []);
    assert.deepEqual(await resources(), []);
    for (const method of ['resources/read', 'resources/subscribe']) {
      await assert.rejects(rpc(method, {uri}), e => e.code === -32002 && !e.message.includes(base));
    }
  }
  async function notification(index) {
    await until('location notification', () => events.length > index);
    assert.deepEqual(events[index], update);
  }
  await readLocation(before);
  await rpc('resources/subscribe', {uri});
  await stop(first);
  await notification(0);
  await unavailable();

  fs.mkdirSync(path.dirname(to));
  fs.renameSync(from, to);
  runCLI('relocate-project', oldRoot, from, to, '1');
  assert.equal(runCLI('trust-status', newRoot, inspect(newRoot).configurationKey), false);
  assert.equal(fs.readFileSync(path.join(session(newRoot), 'mcp-access'), 'utf8'), newRoot);
  assert(!fs.existsSync(path.join(session(oldRoot), 'mcp-access')));
  await unavailable(); // Stored consent alone never makes a location readable.
  trustFixture(newRoot);

  const second = open(newRoot);
  const after = await lookup(newRoot);
  await ready(after);
  assert.equal(after.projectId, before.projectId);
  assert.notEqual(after.documentId, before.documentId);
  assert.deepEqual(after.previousRoots, [oldRoot]);
  await notification(1);
  await readLocation(after);
  await assert.rejects(call('read_source', {documentId: before.documentId}), /closed|disabled/);
  assert.equal((await call('read_source', {documentId: after.documentId})).text, source);
  assert(!fs.existsSync(from));
  await stop(second);
  await notification(2);
  await unavailable();

  // Start the same trusted fixture once more, without its sharing grant.
  fs.unlinkSync(path.join(session(newRoot), 'mcp-access'));
  const status = path.join(session(newRoot), 'status.json');
  fs.unlinkSync(status);
  const hidden = open(newRoot);
  await until('unshared window build', () => fs.existsSync(status) && JSON.parse(fs.readFileSync(status)).state === 'success');
  await unavailable();
  await assert.rejects(call('read_source', {documentId: after.documentId}), /closed|disabled/);
  assert.equal(events.length, 3);
  await rpc('resources/unsubscribe', {uri});
  await stop(hidden);
  server.stdin.end();
  console.log('MCP relocation passed: stable project, new window, location updates, old ID invalidation and closed/unshared denial.');
}

main().catch(error => { console.error(error); process.exitCode = 1; }).finally(async () => {
  await Promise.all([...processes.keys()].map(stop));
  // Remove only the per-fixture cache aliases created by MacTeX's wrapper.
  for (const root of [oldRoot, newRoot]) {
    const alias = path.join('/private/tmp', 'latex-desk-build-' + process.getuid(), hash(session(root)));
    if (fs.lstatSync(alias, {throwIfNoEntry: false})?.isSymbolicLink() &&
        fs.readlinkSync(alias) === path.join(session(root), 'cache/work')) fs.unlinkSync(alias);
  }
  const sockets = path.join('/private/tmp', 'desk-mcp-' + process.getuid() + '-' + hash(home));
  try { fs.rmdirSync(sockets); } catch (e) { if (e.code !== 'ENOENT' && e.code !== 'ENOTEMPTY') throw e; }
  fs.rmSync(base, {recursive: true, force: true});
});
