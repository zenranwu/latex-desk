'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const cp = require('node:child_process');

const temp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'desk-library-storage-')));
const home = process.env.LATEX_DESK_HOME = path.join(temp, 'Metadata');
process.env.HOME = temp;
const core = require('../runtime/core.cjs');
const {History} = require('../runtime/history.cjs');
const cli = require.resolve('../runtime/cli.cjs');
const run = (...args) => {
  const child = cp.spawnSync(process.execPath, [cli, ...args], {encoding:'utf8'});
  const result = JSON.parse(child.stdout);
  if (!result.ok) throw Error(result.error);
  assert.equal(child.status, 0);
  return result.result;
};
const put = (file, value = '\\documentclass{article}\n') => {
  fs.mkdirSync(path.dirname(file), {recursive:true});
  fs.writeFileSync(file, value);
  return file;
};
const row = (rows, root) => rows.find(item => item.root === root);
const recents = path.join(home, 'recents.json');
const saved = () => JSON.parse(core.read(recents));
const session = root => path.join(home, 'projects', core.hash(root));
const manifest = root => path.join(session(root), 'project.json');
const grant = root => path.join(session(root), 'mcp-access');
const index = dir => run('library-index', dir);
const move = (before, after) => {
  fs.mkdirSync(path.dirname(after), {recursive:true});
  fs.renameSync(before, after);
};

async function test() {
  const base = path.join(temp, 'Research Library');
  const group = path.join(base, '2026', 'Research');
  const paper = path.join(group, 'Article A');
  const file = dir => path.join(dir, 'main.tex');
  const external = put(path.join(base + ' outside', 'main.tex'));
  const opened = '2026-06-01T10:00:00.000Z';
  core.atomic(recents, [{root:external, opened, custom:'keep'}]);
  fs.mkdirSync(base);
  assert.deepEqual(index(base).map(item => item.inLibrary), [false]);
  assert.throws(() => index('/'), /dedicated/);
  assert.throws(() => index(temp), /dedicated/);
  assert.throws(() => index(home), /dedicated/);
  assert.throws(() => index('relative'), /absolute/);

  const main = put(file(paper)), other = put(path.join(paper, 'another.tex'));
  const nested = put(path.join(paper, 'Subpaper', 'main.tex'));
  const b = put(path.join(group, 'Article B', 'main.tex'));
  const chapter = put(path.join(paper, 'chapters', 'body.tex'), '% \\documentclass{article}\nJust a section.');
  const hidden = put(path.join(base, '.Trash', 'unrelated', 'main.tex'));
  put(path.join(base, 'output', 'main.tex'));
  put(path.join(base, '.hidden', 'main.tex'));
  fs.symlinkSync(external, path.join(base, 'link.tex'));
  fs.symlinkSync(path.dirname(external), path.join(base, 'link'));
  assert.throws(() => index(path.join(base, 'link')), /link/);
  // An explicitly registered workspace can span nested source directories.
  const registered = put(path.join(base, 'Overleaf', 'src', 'main.tex'));
  const previous = {root:registered, project:path.join(base, 'Overleaf'), input:path.join(base, 'Overleaf'), opened};
  core.recordOpened(previous);
  const stamp = new Date('2026-02-28T11:00:00.000Z');
  fs.utimesSync(main, stamp, stamp);
  let rows = index(base);
  assert.equal(rows.length, 6);
  assert.equal(row(rows, registered).project, previous.project);
  assert.equal(row(rows, registered).input, previous.input);
  assert.equal(row(rows, main).project, paper);
  assert.equal(row(rows, main).input, main);
  assert.equal(row(rows, main).opened, '');
  assert.equal(row(rows, main).modified, stamp.toISOString());
  assert.equal(row(rows, nested).project, path.dirname(nested));
  assert.equal(row(rows, other).project, paper);
  assert.equal(row(rows, b).project, path.dirname(b));
  assert.equal(row(rows, external).inLibrary, false);
  assert.ok(!row(rows, hidden) && !row(rows, chapter));
  assert.ok(rows.filter(item => item.inLibrary).every(item => item.root.startsWith(base + '/') && !item.trashed));
  assert.deepEqual(index(base), rows);
  assert.equal(fs.existsSync(path.join(home, 'projects')), false);

  const originalId = row(rows, main).stableId;
  // Reopening existing folder-based and file-based entries must retain the
  // exact main document, even if two have the same project or basename.
  function reopen(root, input) {
    const info = run('inspect', input);
    assert.ok(info.candidates.includes(root));
    return core.recordOpened({root, input:info.input, project:info.project}, true);
  }
  reopen(main, paper);
  reopen(other, paper);
  reopen(external, external);
  rows = index(base);
  assert.equal(rows.length, 6);
  assert.equal(row(rows, main).stableId, originalId);
  assert.notEqual(row(rows, other).stableId, originalId);
  for (const root of [main, other, external]) {
    const recent = row(run('recents'), root);
    assert.ok(recent.opened && run('inspect', recent.input).candidates.includes(recent.root));
    assert.equal(row(rows, root).inLibrary, root !== external);
    assert.equal(row(rows, root).project, root === external ? path.dirname(root) : paper);
  }
  run('group-project', external, 'Drafts', 'one');
  assert.throws(() => run('group-project', external, 'Wrong', 'folder', base), /no longer/);
  assert.throws(() => run('favorite-project', external, '1', base), /no longer/);
  run('favorite-project', main, '1', base);
  run('group-project', main, 'Drafts', 'folder', base);
  assert.equal(row(index(base), other).group, 'Drafts');
  assert.equal(row(index(base), nested).group, '');
  run('group-project', other, '', 'one', base);
  assert.equal(row(index(base), other).group, '');

  // A manual name equal to the folder name is still an explicit choice.
  // A project-wide rename affects both registered mains, not a nested project.
  const beforeRename = fs.readFileSync(recents);
  rows = run('rename-recent', main, 'Article A', 'one', base);
  assert.equal(row(rows, main).hasDisplayName, true);
  assert.equal(row(rows, other).hasDisplayName, false);
  rows = run('rename-recent', other, '  稿件 A  ', 'folder', base);
  assert.deepEqual(rows, run('recents'));
  assert.deepEqual(rows.filter(item => item.hasDisplayName).map(item => item.root).sort(), [main, other].sort());
  assert.equal(row(rows, main).name, '稿件 A');
  assert.equal(row(rows, other).name, '稿件 A');
  assert.equal(row(rows, nested).name, 'Subpaper');
  assert.equal(row(rows, b).name, 'Article B');
  assert.equal(row(rows, external).hasDisplayName, false);
  assert.deepEqual(fs.readFileSync(recents), beforeRename);
  const aliases = path.join(home, 'project-names.json');
  const sharedNames = fs.readFileSync(aliases);
  assert.throws(() => run('rename-recent', main, 'Wrong', 'all', base), /folder/);
  assert.throws(() => run('rename-recent', main, 'Wrong', 'folder'), /library/);
  assert.throws(() => run('rename-recent', main, 'Wrong\nTitle', 'folder', base), /one line/);
  assert.throws(() => run('rename-recent', external, 'Wrong', 'one', base), /no longer/);
  assert.throws(() => run('rename-recent', external, 'Wrong', 'folder', base), /no longer/);
  assert.deepEqual(fs.readFileSync(aliases), sharedNames);
  const openedTitle = reopen(main, paper);
  assert.equal(openedTitle.hasDisplayName, true);
  assert.equal(openedTitle.name, '稿件 A');
  rows = run('rename-recent', other, '', 'one', base);
  assert.equal(row(rows, main).name, '稿件 A');
  assert.equal(row(rows, other).name, 'Article A');
  assert.equal(reopen(other, paper).hasDisplayName, false);
  // A registered sibling might have disappeared or been replaced by a link.
  move(other, other + '.bak');
  rows = run('rename-recent', main, 'Main only', 'folder', base);
  assert.equal(row(rows, other).hasDisplayName, false);
  fs.symlinkSync(external, other);
  assert.throws(() => run('rename-recent', other, 'Wrong', 'folder', base), /no longer/);
  rows = run('rename-recent', main, 'Main again', 'folder', base);
  assert.equal(row(rows, other).hasDisplayName, false);
  fs.unlinkSync(other);
  move(other + '.bak', other);
  run('rename-recent', other, 'Supplement', 'one', base);
  rows = run('rename-recent', main, '  ', 'folder', base);
  assert.ok([main, other].every(root => row(rows, root).name === 'Article A' && !row(rows, root).hasDisplayName));
  run('rename-recent', main, 'A manuscript');
  run('forget-recent', main);
  run('forget-recent', external);
  rows = index(base);
  assert.equal(row(rows, external).opened, '');
  assert.ok(!row(rows, main).opened && row(rows, main).inLibrary && row(rows, main).favorite);
  assert.equal(row(rows, main).group, 'Drafts');
  assert.equal(row(rows, main).name, 'A manuscript');
  assert.equal(row(rows, other).hasDisplayName, false);
  assert.ok(fs.existsSync(external) && fs.existsSync(main));
  fs.unlinkSync(b);
  assert.equal(row(index(base), b).inLibrary, false);
  assert.throws(() => run('favorite-project', b, '1', base), /no longer/);
  fs.symlinkSync(external, b);
  assert.throws(() => run('group-project', b, 'Wrong', 'one', base), /no longer/);
  fs.unlinkSync(b);
  put(b);
  assert.equal(row(index(base), b).inLibrary, true);
  run('group-project', b, 'Drafts', 'one', base);

  const old = {root:main, project:paper, session:session(main), approved:true, stableId:originalId};
  core.atomic(manifest(main), old);
  put(grant(main), main);
  const revision = await new History(old).capture('Before trash');
  const trashed = path.join(base, '.Trash', 'cdd8ee3f-217b-4cec-978a-a96419564456', 'Article A');
  move(paper, trashed);
  run('relocate-project', main, paper, trashed, '1', 'trash');
  rows = index(base);
  const trashRows = rows.filter(item => item.trashed);
  assert.equal(trashRows.length, 3);
  assert.ok(trashRows.every(item => item.trashOrigin === paper && item.inLibrary));
  assert.equal(row(rows, file(trashed)).stableId, originalId);
  assert.equal(row(rows, file(trashed)).favorite, true);
  assert.equal(core.read(grant(file(trashed))), file(trashed));
  assert.throws(() => run('group-project', file(trashed), 'Wrong', 'folder', base), /no longer/);
  assert.throws(() => run('rename-recent', file(trashed), 'Wrong', 'folder', base), /no longer/);
  assert.throws(() => run('rename-recent', file(trashed), '', 'one', base), /no longer/);
  assert.throws(() => run('favorite-project', file(trashed), '0', base), /no longer/);
  run('rename-group', 'Drafts', 'Revised', base);
  rows = index(base);
  assert.equal(row(rows, b).group, 'Revised');
  assert.equal(row(rows, external).group, 'Drafts');
  assert.equal(row(rows, file(trashed)).group, 'Drafts');
  assert.throws(() => run('rename-group', 'Drafts', '', base), /no longer/);

  // Renaming a nested collection moves live papers, but only updates the
  // restore destinations of papers in the library's separate Trash.
  const renamed = path.join(path.dirname(group), '研究');
  const newB = path.join(renamed, path.relative(group, b));
  const newPaper = path.join(renamed, path.relative(group, paper));
  const externalBefore = row(saved(), external);
  const trashBefore = saved().filter(item => item.trashOrigin === paper);
  const bId = row(rows, b).stableId;
  run('rename-recent', b, 'Second article', 'one', base);
  core.atomic(manifest(b), {root:b, project:path.dirname(b), session:session(b), stableId:bId});
  put(grant(b), b);
  put(path.join(group, 'Article B', 'chapter.tex'), 'Unindexed text');
  move(group, renamed);
  const conflictBeforeRename = put(path.join(session(newB), 'history', 'independent'), 'keep');
  const beforeRenameMetadata = fs.readFileSync(recents);
  assert.throws(() => run('relocate-library', group, renamed, '1'), /separate/);
  assert.deepEqual(fs.readFileSync(recents), beforeRenameMetadata);
  assert.equal(core.read(conflictBeforeRename), 'keep');
  fs.rmSync(session(newB), {recursive:true});
  const unlisted = path.join(renamed, 'Article B', 'chapter.tex');
  put(grant(unlisted), unlisted);
  assert.throws(() => run('relocate-library', group, renamed, '1'), /separate/);
  assert.deepEqual(fs.readFileSync(recents), beforeRenameMetadata);
  assert.equal(core.read(grant(unlisted)), unlisted);
  fs.rmSync(session(unlisted), {recursive:true});
  rows = run('relocate-library', group, renamed, '1');
  assert.equal(row(rows, newB).name, 'Second article');
  assert.equal(row(rows, newB).stableId, bId);
  assert.deepEqual(row(rows, newB).previousRoots, [b]);
  assert.equal(core.read(grant(newB)), newB);
  assert.equal(row(rows, newB).group, 'Revised');
  assert.ok(!row(rows, b) && !fs.existsSync(session(b)));
  assert.equal(trashBefore.length, 3);
  for (const item of trashBefore) {
    assert.equal(row(rows, item.root).trashOrigin, newPaper);
    assert.deepEqual(row(saved(), item.root), {...item, trashOrigin:newPaper});
  }
  assert.equal(core.read(grant(file(trashed))), file(trashed));
  assert.deepEqual(row(saved(), external), externalBefore);

  const destination = path.join(temp, '搬移后的库');
  const newTrash = path.join(destination, path.relative(base, trashed));
  move(base, destination);
  // Roll back all records, including Trash, on a target-history conflict.
  const conflict = put(path.join(session(file(newTrash)), 'history', 'independent'), 'keep');
  const prior = fs.readFileSync(recents);
  assert.throws(() => run('relocate-library', base, destination, '1'), /separate/);
  assert.deepEqual(fs.readFileSync(recents), prior);
  assert.equal(core.read(conflict), 'keep');
  fs.rmSync(session(file(newTrash)), {recursive:true});
  run('relocate-library', base, destination, '1');
  assert.deepEqual(row(saved(), external), externalBefore);
  rows = index(destination);
  assert.equal(rows.length, 6);
  const origin = path.join(destination, path.relative(base, newPaper));
  assert.equal(row(rows, file(newTrash)).trashOrigin, origin);
  assert.equal(row(rows, file(newTrash)).stableId, originalId);
  assert.equal(core.read(grant(file(newTrash))), file(newTrash));
  assert.equal(row(rows, path.join(destination, path.relative(base, newB))).inLibrary, true);
  assert.equal(row(rows, external).inLibrary, false);
  assert.equal(run('trust-status', file(newTrash)), false);

  // An occupied original location requires a new name. Restoration can start
  // from a nested manuscript, but the entire retired folder travels together.
  put(file(origin), 'Existing files must stay.');
  const restored = path.join(destination, 'Recovered', 'Article A 2');
  move(newTrash, restored);
  run('relocate-project', path.join(newTrash, 'Subpaper/main.tex'), newTrash, restored, '1', 'restore');
  rows = index(destination);
  assert.equal(row(rows, file(restored)).stableId, originalId);
  assert.equal(row(rows, file(restored)).name, 'A manuscript');
  assert.equal(row(rows, file(restored)).hasDisplayName, true);
  assert.equal(row(rows, path.join(restored, 'another.tex')).name, 'Article A 2');
  assert.ok(rows.filter(item => item.root.startsWith(restored + '/')).every(item =>
    item.inLibrary && !item.trashed && !Object.hasOwn(item, 'trashOrigin')));
  assert.equal(core.read(file(origin)), 'Existing files must stay.');
  assert.equal(core.read(grant(file(restored))), file(restored));
  const restoredHistory = new History(JSON.parse(core.read(manifest(file(restored)))));
  assert.equal(await restoredHistory.content(revision.id, 'main.tex'), core.read(file(restored)));

  const empty = path.join(temp, 'Empty'), movedEmpty = path.join(temp, 'Moved empty');
  fs.mkdirSync(empty);
  move(empty, movedEmpty);
  run('relocate-library', empty, movedEmpty, '1');
  assert.ok(index(movedEmpty).every(item => !item.inLibrary));

  // A former workspace can span several folders that are now independent
  // inside a smaller library. Use the same project boundaries as its index.
  const legacy = ['Paper', 'Notes'].map(name => put(file(path.join(movedEmpty, name))));
  for (const root of legacy) core.recordOpened({root, input:temp, project:temp});
  rows = index(movedEmpty);
  assert.equal(row(rows, legacy[0]).project, path.dirname(legacy[0]));
  assert.equal(row(rows, legacy[1]).name, 'Notes');
  run('rename-recent', legacy[0], 'Paper title', 'folder', movedEmpty);
  rows = index(movedEmpty);
  assert.equal(row(rows, legacy[0]).name, 'Paper title');
  assert.equal(row(rows, legacy[1]).hasDisplayName, false);
  console.log('Physical library, scoped display names, recents, nested rename, Trash, whole-library relocation, history, permissions and restore passed.');
}
test().finally(() => fs.rmSync(temp, {recursive:true, force:true}));
