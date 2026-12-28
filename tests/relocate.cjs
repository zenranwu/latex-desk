'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const cp = require('node:child_process');
const path = require('node:path');
const os = require('node:os');

const scratch = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'desk-move-')));
const home = process.env.LATEX_DESK_HOME = path.join(scratch, 'isolated');
process.env.HOME = scratch;
const core = require('../runtime/core.cjs');
const {History} = require('../runtime/history.cjs');
const cli = require.resolve('../runtime/cli.cjs');
const run = (...args) => {
  const child = cp.spawnSync(process.execPath, [cli, ...args], {encoding:'utf8'});
  const reply = JSON.parse(child.stdout);
  if (!reply.ok) throw Error(reply.error);
  assert.equal(child.status, 0);
  return reply.result;
};
const file = (dir, name = 'main.tex') => path.join(dir, name);
const session = root => path.join(home, 'projects', core.hash(root));
const manifest = root => path.join(session(root), 'project.json');
const current = root => JSON.parse(core.read(manifest(root)));
const access = root => path.join(session(root), 'mcp-access');
const position = root => path.join(session(root), 'editor-position.plist');
const row = (rows, root) => rows.find(item => item.root === root);
const text = '\\documentclass{article}\nOriginal text.\n';
const put = (name, contents) => {
  fs.mkdirSync(path.dirname(name), {recursive:true});
  fs.writeFileSync(name, contents);
  return name;
};
function seed(root, project, shared) {
  const m = {root, project, id:core.hash(root), session:session(root), approved:true, configurationKey:'old'};
  core.atomic(manifest(root), m);
  if (shared) put(access(root), root);
  put(position(root), 'cursor');
  return m;
}

async function test() {
  const a = path.join(scratch, '原稿'), b = path.join(scratch, 'Moved papers'), c = path.join(scratch, 'Third');
  const original = put(file(a), text);
  const sub = 'SI/main.tex', appendix = 'extra.tex', rare = 'unlisted.tex';
  const originalSub = put(file(a, sub), text);
  const extra = put(file(a, appendix), text);
  const hidden = put(file(a, rare), text);
  const outside = put(file(a + '-sibling'), text);
  core.atomic(path.join(home, 'recents.json'), [
    {root:original, project:a, input:a, mode:'isolated', opened:'never change', configurationKey:'old'},
    {root:originalSub, project:path.dirname(originalSub), input:originalSub},
    {root:extra, project:a, input:extra}, {root:outside}
  ]);
  const first = row(run('recents'), original);
  assert.equal(first.stableId, core.hash(original));
  assert.deepEqual(first.previousRoots, []);
  run('rename-recent', original, 'My paper');
  run('rename-recent', originalSub, 'Supplement');
  run('favorite-project', original, '1');
  run('group-project', original, 'Writing', 'folder');
  const old = seed(original, a, true);
  seed(originalSub, path.dirname(originalSub), false);
  seed(extra, a, false);
  put(access(extra), original); // Invalid marker must not transfer.
  seed(hidden, a, true); // Formerly opened, removed from Recents.
  const versions = new History(old);
  const version = await versions.capture('Before moving');
  await versions.label(version.id, 'Keep this version');

  assert.throws(() => run('relocate-project', original, a, b, '1'), /location/);
  fs.renameSync(a, b);
  const target = file(b), targetSub = file(b, sub);
  const args = [original, a, b, '1'];
  const savedFiles = [manifest(original), access(original), position(original), path.join(home, 'recents.json'),
    path.join(home, 'project-names.json')];
  const before = savedFiles.map(f => fs.readFileSync(f));
  const checkRollback = () => {
    savedFiles.forEach((f, i) => assert.deepEqual(fs.readFileSync(f), before[i]));
    assert.ok(!fs.existsSync(session(target)));
    assert.ok(!fs.existsSync(path.join(home, 'project-identities.json')));
    assert.equal(core.read(target), text);
  };
  put(path.join(session(targetSub), 'history', 'existing'), 'Do not overwrite');
  assert.throws(() => run('relocate-project', ...args), /separate/);
  assert.equal(core.read(path.join(session(targetSub), 'history', 'existing')), 'Do not overwrite');
  checkRollback();
  fs.rmSync(session(targetSub), {recursive:true});
  put(path.join(session(original), 'build.lock'), 'busy');
  assert.throws(() => run('relocate-project', ...args), /building/);
  fs.unlinkSync(path.join(session(original), 'build.lock'));
  checkRollback();
  const write = fs.writeFileSync;
  try {
    fs.writeFileSync = (fd, ...args) => {
      if (typeof fd === 'number') throw Error('Simulated write failure');
      return write(fd, ...args);
    };
    assert.throws(() => core.relocateProject(...args), /write failure/);
  } finally { fs.writeFileSync = write; }
  checkRollback();
  const rename = fs.renameSync;
  try {
    fs.renameSync = (from, to) => {
      if (to === path.join(home, 'recents.json')) throw Error('Simulated publication failure');
      rename(from, to);
    };
    assert.throws(() => core.relocateProject(...args), /publication failure/);
  } finally { fs.renameSync = rename; }
  checkRollback();
  assert.equal(await versions.content(version.id, 'main.tex'), text);

  let rows = run('relocate-project', ...args);
  assert.equal(rows.length, 4);
  const moved = row(rows, target);
  assert.equal(moved.name, 'My paper');
  assert.ok(moved.favorite && moved.group === 'Writing' && moved.opened === 'never change');
  assert.equal(moved.input, b);
  assert.equal(moved.project, b);
  assert.equal(moved.stableId, first.stableId);
  assert.deepEqual(moved.previousRoots, [original]);
  assert.equal(moved.configurationKey, undefined);
  assert.equal(row(rows, targetSub).input, targetSub);
  assert.equal(row(rows, targetSub).project, path.dirname(targetSub));
  assert.equal(row(rows, targetSub).name, 'Supplement');
  assert.equal(row(rows, file(b, appendix)).group, 'Writing');
  assert.ok(row(rows, outside));
  assert.ok(!row(rows, file(b, rare)));
  assert.ok(!fs.existsSync(session(original)) && !fs.existsSync(session(hidden)));
  assert.equal(core.read(access(target)), target);
  assert.equal(core.read(access(file(b, rare))), file(b, rare));
  assert.ok(!fs.existsSync(access(targetSub)) && !fs.existsSync(access(file(b, appendix))));
  assert.equal(core.read(position(target)), 'cursor');
  assert.equal(run('trust-status', target, 'old'), false);
  const now = current(target);
  assert.equal(now.approved, false);
  assert.equal(now.id, core.hash(target));
  assert.notEqual(now.id, now.stableId);
  const migrated = new History(now);
  assert.equal((await migrated.list())[0].label, 'Keep this version');
  assert.equal(await migrated.content(version.id, 'main.tex'), text);
  put(target, text + 'More text.\n');
  const next = await migrated.capture('After moving');
  await assert.rejects(new History({...now, stableId:'0000000000000000'}).read(next.id), /Invalid history/);
  assert.equal(await migrated.content(next.id, 'main.tex'), text + 'More text.\n');

  // Opening prepares metadata only. It does not run a compiler or editor.
  if (fs.existsSync('/Library/TeX/texbin/latexmk')) {
    const info = core.inspect(b);
    const payload = run('native-open', b, target, 'isolated', scratch, 'approved', info.configurationKey);
    assert.equal(payload.id, core.hash(target));
    assert.equal(payload.stableId, first.stableId);
    assert.deepEqual(payload.previousRoots, [original]);
  }
  run('remove-recent', target);
  assert.equal(row(run('add-to-library', target), target).stableId, first.stableId);
  fs.renameSync(b, c);
  rows = run('relocate-project', target, b, c, '0');
  assert.deepEqual(row(rows, file(c)).previousRoots, [original, target]);
  assert.equal(row(rows, file(c)).stableId, first.stableId);
  assert.ok(!fs.existsSync(access(file(c))) && !fs.existsSync(access(file(c, rare))));
  fs.renameSync(c, a);
  rows = run('relocate-project', file(c), c, a, '1');
  assert.deepEqual(row(rows, original).previousRoots, [target, file(c)]);
  assert.equal(row(rows, original).stableId, first.stableId);
  assert.equal(run('trust-status', original), false);
  assert.ok(!fs.existsSync(access(original)));
  assert.equal(await new History(current(original)).content(next.id, 'main.tex'), text + 'More text.\n');

  fs.renameSync(a, b);
  run('relocate-project', original, a, b, '0');
  put(original, 'A different manuscript');
  rows = run('add-to-library', original);
  assert.notEqual(row(rows, original).stableId, row(rows, target).stableId);
  assert.deepEqual(row(rows, original).previousRoots, []);
  assert.ok(!fs.existsSync(access(original)));
  assert.equal(run('trust-status', original), false);
  assert.notEqual(row(rows, original).name, 'My paper');
  console.log('Relocation, rollback, conflicts, stable identity, grants, history, return and path reuse passed.');
}

test().finally(() => fs.rmSync(scratch, {recursive:true, force:true}));
