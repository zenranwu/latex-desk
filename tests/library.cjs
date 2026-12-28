'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const cp = require('node:child_process');

const temp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'desk-library-')));
const home = path.join(temp, 'Desk data');
process.env.LATEX_DESK_HOME = home;
process.env.HOME = temp;
const core = require('../runtime/core.cjs');
const cli = require.resolve('../runtime/cli.cjs');
const recents = path.join(home, 'recents.json'), aliases = path.join(home, 'project-names.json');
const main = '\\documentclass[12pt]{article}\n';
function put(name, data = main) {
  const file = path.join(temp, name);
  fs.mkdirSync(path.dirname(file), {recursive: true});
  fs.writeFileSync(file, data);
  return file;
}
function invoke(...args) {
  const child = cp.spawnSync(process.execPath, [cli, ...args], {encoding:'utf8'});
  const reply = JSON.parse(child.stdout);
  if (!reply.ok) throw Error(reply.error);
  assert.equal(child.status, 0);
  return reply.result;
}
function call(...args) {
  const rows = invoke(...args);
  assert.ok(rows.every(row => typeof row.name === 'string' && typeof row.opened === 'string' &&
    typeof row.group === 'string' && typeof row.favorite === 'boolean' && row.root && row.input && row.project));
  return rows;
}
function unchanged(args, reason) {
  const previous = fs.readFileSync(recents);
  assert.throws(() => call(...args), reason);
  assert.deepEqual(fs.readFileSync(recents), previous);
}
const row = (rows, root) => rows.find(item => item.root === root);

try {
  const first = put('A paper/main.tex'), sibling = put('A paper/supp.tex');
  const nested = put('A paper/sub/another.tex'), missing = path.join(temp, 'missing/main.tex');
  const entry = {root:first, project:path.dirname(first), input:path.dirname(first), mode:'existing',
    configurationKey:'keep', opened:'2005-08-11T00:00:00.000Z', custom:{keep:true}};
  const legacy = [entry, {root:missing, name:'main'}];
  core.atomic(recents, legacy);
  core.atomic(aliases, {[first]:'Old alias'});
  const original = fs.readFileSync(recents);
  const before = call('recents');
  assert.equal(before[0].name, 'Old alias');
  assert.equal(before[1].name, 'missing');
  assert.ok(before.every(item => !item.favorite && item.group === ''));
  assert.deepEqual(fs.readFileSync(recents), original);

  const linked = path.join(temp, 'alias.tex');
  fs.symlinkSync(first, linked);
  const other = Array.from({length:31}, (_, i) => put('Others/稿件 ' + i + '.TeX', Buffer.from([0xff])));
  const unread = fs.readFileSync;
  try {
    fs.readFileSync = (file, ...args) => {
      assert.ok([recents, aliases].includes(file), 'Adding explicit paths must not read sources or settings');
      return unread(file, ...args);
    };
    core.addToLibrary([first, linked]);
  } finally { fs.readFileSync = unread; }
  assert.deepEqual(fs.readFileSync(recents), original);
  const bulk = call('add-to-library', sibling, first, linked, nested, ...other, sibling);
  assert.equal(bulk.length, 35);
  assert.deepEqual(bulk.slice(0, 3).map(item => item.root), [sibling, nested, other[0]]);
  assert.ok(bulk.slice(0, 33).every(item => item.opened === '' && !item.favorite && !item.group));
  assert.deepEqual(row(bulk, first), before[0]);
  assert.equal(fs.existsSync(path.join(home, 'projects')), false);
  const notAdded = put('Unlisted/main.tex');
  unchanged(['add-to-library', notAdded, missing], /ENOENT/);
  unchanged(['add-to-library', 'relative.tex'], /absolute/);
  unchanged(['add-to-library', put('file.txt')], /\.tex/);
  unchanged(['add-to-library'], /Select/);
  fs.mkdirSync(path.join(temp, 'Folder.tex'));
  unchanged(['add-to-library', path.join(temp, 'Folder.tex')], /regular/);

  let rows = call('favorite-project', first, '1');
  assert.ok(row(rows, first).favorite);
  rows = call('group-project', first, '  写作  ', 'folder');
  assert.deepEqual(rows.filter(item => item.group).map(item => item.root), [sibling, first]);
  rows = call('group-project', first, 'Other', 'one');
  assert.equal(row(rows, sibling).group, '写作');
  rows = call('rename-group', 'Other', '写作');
  assert.equal(rows.filter(item => item.group === '写作').length, 2);
  rows = call('rename-group', '写作', '');
  assert.ok(rows.every(item => item.group === ''));
  call('group-project', first, 'Group A', 'folder');
  rows = call('group-project', sibling, '', 'folder');
  assert.ok(rows.every(item => item.group === ''));
  call('group-project', first, 'Group A', 'one');
  unchanged(['group-project', first, 'bad\nname', 'one'], /one line/);
  unchanged(['group-project', first, 'a'.repeat(121), 'one'], /120/);
  unchanged(['group-project', first, 'x', 'all'], /folder/);
  unchanged(['rename-group', '', 'x'], /no longer/);
  unchanged(['favorite-project', first, 'maybe'], /favorite/);
  unchanged(['favorite-project', notAdded, '0'], /no longer/);
  const preRename = fs.readFileSync(recents);
  call('rename-recent', first, 'Revised name');
  assert.deepEqual(fs.readFileSync(recents), preRename);
  const name = core.recordOpened({...entry, configurationKey:'new'});
  assert.equal(name, 'Revised name');
  rows = call('recents');
  assert.equal(rows.length, 35);
  assert.ok(rows[0].root === first && rows[0].favorite && rows[0].group === 'Group A');
  assert.ok(rows[0].opened !== entry.opened && rows[0].configurationKey === 'new');
  assert.deepEqual(rows[0].custom, {keep:true});
  assert.deepEqual(call('add-to-library', first), rows);
  assert.equal(call('favorite-project', first, '0')[0].favorite, false);
  assert.equal(call('remove-recent', missing).length, 34);
  assert.equal(call('remove-recent', first).length, 33);
  assert.equal(fs.readFileSync(first, 'utf8'), main);
  assert.equal(call('add-to-library', first)[0].name, 'Revised name');

  const folder = path.join(temp, 'ZIP project');
  const article = put('ZIP project/paper.tex'), supplement = put('ZIP project/SI/extra.tex');
  put('ZIP project/chapter.tex', '% ' + main + '\\documentclass{subfiles}');
  put('ZIP project/.hidden/private.tex');
  put('ZIP project/__MACOSX/._draft.tex');
  put('ZIP project/output/main.tex');
  fs.symlinkSync(notAdded, path.join(folder, 'linked.tex'));
  fs.symlinkSync(path.dirname(notAdded), path.join(folder, 'linked folder'));
  const dirLink = path.join(temp, 'directory link');
  fs.symlinkSync(folder, dirLink);
  const fallback = put('Fallback/main.tex', 'Text');
  put('Fallback/appendix.tex', 'Text');
  const standalone = put('Text only/chapter.tex', 'No preamble');
  const empty = path.join(temp, 'Empty');
  fs.mkdirSync(empty);
  const template = path.dirname(put('Template/readme.md', 'No TeX'));
  unchanged(['add-folders-to-library', empty, template], /No .tex/);
  unchanged(['add-folders-to-library', folder, dirLink], /folder/);
  unchanged(['add-folders-to-library', path.join(dirLink, 'SI')], /link/);
  unchanged(['add-folders-to-library', dirLink], /folder/);
  unchanged(['add-folders-to-library', article], /folder/);
  unchanged(['add-folders-to-library', 'relative'], /folder/);
  const huge = put('Too big/main.tex', Buffer.alloc(2 * 1024 * 1024 + 1));
  unchanged(['add-folders-to-library', path.dirname(huge)], /too large/);
  const folders = ['add-folders-to-library', empty, folder, template, path.dirname(fallback), path.dirname(standalone)];
  rows = call(...folders);
  assert.deepEqual(rows.slice(0, 4).map(item => item.root), [article, supplement, fallback, standalone]);
  assert.equal(rows.length, 38);
  assert.ok(rows.slice(0, 2).every(item => item.project === folder && item.input === folder && !item.opened));
  assert.ok(!row(rows, notAdded));
  assert.deepEqual(call(...folders), rows);
  rows = call('group-project', supplement, 'Published', 'folder');
  assert.deepEqual(rows.filter(item => item.group === 'Published').map(item => item.root), [article, supplement]);
  rows = call('rename-recent', supplement, 'Published article', 'folder', folder);
  assert.deepEqual(rows.filter(item => item.name === 'Published article').map(item => item.root), [article, supplement]);
  assert.equal(fs.existsSync(path.join(home, 'projects')), false);

  // Inspect actual candidate paths, without compiling or launching any project.
  const project = path.join(temp, 'Multi-root trust');
  const a = put('Multi-root trust/A/main.tex'), b = put('Multi-root trust/B/main.tex');
  const secondB = put('Multi-root trust/B/supplement.tex');
  const parentRC = put('Multi-root trust/.latexmkrc', '# common');
  const localA = put('Multi-root trust/A/.latexmkrc', '# main');
  const localB = put('Multi-root trust/B/latexmkrc', '# supplement');
  put('Multi-root trust/unrelated/.latexmkrc', '# no root');
  const inspected = core.inspect(project);
  assert.deepEqual(inspected.candidates, [a, b, secondB]);
  assert.deepEqual(inspected.configs, [parentRC, localA, localB]);
  const key = inspected.configurationKey;
  core.atomic(path.join(home, 'projects', core.hash(a), 'project.json'), {root:a, approved:true, configurationKey:key});
  assert.equal(invoke('trust-status', a, key), true);
  assert.equal(invoke('trust-status', b, key), false);
  for (const file of [localA, localB]) {
    const previous = fs.readFileSync(file);
    fs.appendFileSync(file, '\n# changed');
    const changed = core.inspect(project).configurationKey;
    assert.notEqual(changed, key);
    assert.equal(invoke('trust-status', a, changed), false);
    assert.throws(() => invoke('native-open', project, a, 'isolated', temp, 'approved', key), /configuration changed/);
    fs.writeFileSync(file, previous);
    assert.equal(core.inspect(project).configurationKey, key);
  }
  const extraRC = put('Multi-root trust/B/.latexmkrc', '# added later');
  assert.notEqual(core.inspect(project).configurationKey, key);
  fs.unlinkSync(extraRC);
  assert.equal(core.inspect(project).configurationKey, key);

  const saved = fs.readFileSync(recents), savedAliases = fs.readFileSync(aliases);
  const move = fs.renameSync;
  try {
    fs.renameSync = (from, to) => {
      if (to === recents || to === aliases) throw Error('Simulated write failure');
      move(from, to);
    };
    assert.throws(() => core.favoriteProject(article,'1'), /write failure/);
    assert.throws(() => core.renameRecent(article, 'Not committed', 'folder', folder), /write failure/);
  } finally { fs.renameSync = move; }
  assert.deepEqual(fs.readFileSync(recents), saved);
  assert.deepEqual(fs.readFileSync(aliases), savedAliases);
  assert.deepEqual(call('recents'), rows);
  fs.writeFileSync(recents, '[invalid');
  unchanged(['add-to-library', first], /Cannot read/);
  assert.throws(() => core.recordOpened(entry), /Cannot read/);
  assert.equal(fs.readFileSync(recents, 'utf8'), '[invalid');
  fs.writeFileSync(recents, saved);
  fs.writeFileSync(aliases, '[]');
  unchanged(['group-project', first, 'new', 'one'], /Invalid project/);
  console.log('Library migration, bulk import, folder boundaries, multi-root trust, grouping, favorites and write safety passed.');
} finally {
  fs.rmSync(temp, {recursive:true, force:true});
}
