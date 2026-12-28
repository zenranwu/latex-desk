'use strict';

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const cp = require('node:child_process');
const assert = require('node:assert/strict');

const temp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'desk-library-copy-')));
process.env.HOME = temp;
const state = process.env.LATEX_DESK_HOME = path.join(temp, 'state');
const core = require('../runtime/core.cjs');
const run = (...args) => {
  const child = cp.spawnSync(process.execPath, [require.resolve('../runtime/cli.cjs'), ...args], {encoding:'utf8'});
  const response = JSON.parse(child.stdout);
  if (!response.ok) throw Error(response.error);
  assert.equal(child.status, 0);
  return response.result;
};
function put(file, text = '\\documentclass{article}') {
  fs.mkdirSync(path.dirname(file), {recursive:true});
  fs.writeFileSync(file, text);
  return file;
}
const session = root => path.join(state, 'projects', core.hash(root));
const row = (rows, root) => rows.find(item => item.root === root);

function test() {
  const base = path.join(temp, 'Papers');
  const source = path.join(base, 'Article');
  const root = put(path.join(source, 'main.tex'));
  const supplement = put(path.join(source, 'sub', 'supplement.tex'));
  put(path.join(source, 'sub', 'body.tex'), 'Chapter');
  const target = path.join(base, 'Group', 'Independent');
  const copy = path.join(target, 'main.tex');
  const other = path.join(target, 'sub', 'supplement.tex');
  fs.mkdirSync(path.dirname(target));
  run('add-folders-to-library', source);
  core.recordOpened({root, project:source, input:source, configurationKey:'approved', mode:'existing'});
  run('favorite-project', root, '1', base);
  run('group-project', root, 'Drafts', 'folder', base);
  run('rename-recent', root, 'Special alias');
  const rows = run('recents');
  const grant = put(path.join(session(root), 'mcp-access'), root);
  put(path.join(session(root), 'history', 'earlier'), 'Previous');
  core.atomic(path.join(session(root), 'project.json'), {root, approved:true});
  const invoke = (name = target, phase = 'check') =>
    run('register-copy', root, source, name, base, phase);
  assert.throws(() => invoke(path.join(temp, 'Outside')), /separate/);
  assert.throws(() => invoke(path.join(base, '.Trash', 'Wrong')), /separate/);
  assert.throws(() => invoke(path.join(source, 'Inside')), /separate/);
  assert.throws(() => invoke(path.join(base, 'output')), /separate/);
  const stale = path.join(base, 'Deleted');
  const staleRoot = path.join(stale, 'main.tex');
  core.recordOpened({root:staleRoot, input:staleRoot, project:stale});
  assert.throws(() => invoke(stale), /already/);
  run('remove-recent', staleRoot);
  const oldGrant = put(path.join(session(path.join(stale, 'sub', 'body.tex')), 'mcp-access'), 'old grant');
  assert.throws(() => invoke(stale), /already/);
  assert.equal(core.read(oldGrant), 'old grant');
  const existingLink = path.join(source, 'indirect');
  fs.symlinkSync(state, existingLink);
  assert.throws(() => invoke(), /without links/);
  fs.unlinkSync(existingLink);
  assert.deepEqual(invoke(), rows);
  assert.ok(!fs.existsSync(target));
  fs.cpSync(source, target, {recursive:true});
  assert.throws(() => invoke(), /already/);
  const listed = invoke(target, 'commit');
  assert.equal(listed.length, 4);
  assert.deepEqual(row(listed, root), row(rows, root));
  assert.deepEqual(row(listed, supplement), row(rows, supplement));
  for (const file of [copy, other]) {
    const fresh = row(listed, file);
    assert.equal(fresh.project, target);
    assert.equal(fresh.name, 'Independent');
    assert.equal(fresh.favorite, false);
    assert.equal(fresh.group, '');
    assert.equal(fresh.opened, '');
    assert.equal(fresh.configurationKey, undefined);
    assert.equal(fresh.mode, undefined);
    assert.deepEqual(fresh.previousRoots, []);
    assert.equal(fresh.stableId, core.hash(file));
    assert.equal(fs.existsSync(session(file)), false);
    assert.equal(run('trust-status', file), false);
    assert.ok(run('inspect', fresh.input).candidates.includes(file));
  }
  assert.equal(new Set(listed.map(item => item.stableId)).size, 4);
  assert.equal(core.read(grant), root);
  assert.equal(run('trust-status', root), true);
  assert.equal(core.read(path.join(session(root), 'history', 'earlier')), 'Previous');
  assert.throws(() => invoke(target, 'commit'), /already/);
  const relocated = path.join(base, 'Renamed');
  fs.renameSync(source, relocated);
  const renamed = run('relocate-project', root, source, relocated, '1');
  const next = row(renamed, path.join(relocated, 'main.tex'));
  assert.equal(next.stableId, row(rows, root).stableId);
  assert.equal(next.name, 'Special alias');
  assert.deepEqual(next.previousRoots, [root]);
  assert.deepEqual(row(renamed, copy), row(listed, copy));
  console.log('Independent project copies, exact roots, stale permissions, aliases and rename checks passed.');
}

try { test(); } finally { fs.rmSync(temp, {recursive:true, force:true}); }
