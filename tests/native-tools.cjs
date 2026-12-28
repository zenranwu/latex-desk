'use strict';

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const assert = require('node:assert/strict');
const {randomUUID} = require('node:crypto');

const base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'latex-desk-native-')));
process.env.LATEX_DESK_HOME = path.join(base, 'state');
const {run} = require('../runtime/native-tools.cjs');
const core = require('../runtime/core.cjs');
const {build} = require('../runtime/build.cjs');

async function test() {
  const project = path.join(base, 'Paper 空格');
  const root = path.join(project, 'Article Draft.tex');
  const chapter = path.join(project, 'part 1.tex');
  const session = path.join(core.HOME, 'projects', core.hash(root));
  const manifest = path.join(session, 'project.json');
  const tool = (...args) => run(manifest, ...args);
  fs.mkdirSync(project, {recursive: true});
  fs.writeFileSync(root, '\\documentclass{article}\n\\begin{document}\n\\input{part 1}\n\\end{document}\n');
  fs.writeFileSync(chapter, 'An early draft.\n');
  const m = {
    root, project, session, approved: false, tex: '/Library/TeX/texbin',
    preview: path.join(project, 'output', 'Article Draft.pdf')
  };
  core.atomic(manifest, m);
  await assert.rejects(tool('capture'), /trust/);
  core.atomic(manifest, {...m, approved: true});
  const first = (await tool('capture', 'Project opened')).id;
  assert.equal((await tool('capture')).id, first);
  const staged = path.join(session, 'save-' + randomUUID() + '.tmp');
  fs.writeFileSync(staged, 'A saved draft.\n');
  fs.writeFileSync(chapter, 'The next version.\n');
  const second = (await tool('capture', 'Saved part 1.tex', chapter, staged)).id;
  assert.equal((await tool('content', 'part 1.tex', second)).text, 'A saved draft.\n');
  await assert.rejects(tool('capture', 'Saved', chapter, chapter), /Invalid saved/);
  const third = (await tool('name', 'Submitted')).id;
  await tool('name', 'Original', first);
  assert.deepEqual((await tool('versions')).map(v => v.label), ['Submitted', '', 'Original']);
  assert.equal((await tool('files', third))[0].file, 'Article Draft.tex');
  assert.deepEqual(await tool('files', third, first), [{file: 'part 1.tex', kind: 'Modified'}]);
  const diff = await tool('content', 'part 1.tex', third, first);
  assert.deepEqual(diff, await tool('content', 'part 1.tex', first, third));
  assert.match(diff.text, /-An early draft\.\n\+The next version\./);
  assert(!diff.text.includes(session));
  assert.equal(diff.added, 1);
  assert.equal(diff.removed, 1);
  assert.equal(fs.readFileSync(chapter, 'utf8'), 'The next version.\n');
  fs.unlinkSync(chapter);
  const fourth = (await tool('capture')).id;
  assert.equal((await tool('content', 'part 1.tex', third, fourth)).removed, 1);
  await assert.rejects(tool('name', ''), /name/);
  await assert.rejects(tool('content', '../notes.tex', third), /absent/);
  await assert.rejects(tool('forward', 'Article Draft.tex', 1), /SyncTeX enabled/);
  const other = path.join(base, 'other.tex');
  fs.writeFileSync(other, 'outside');
  fs.symlinkSync(other, chapter);
  await assert.rejects(tool('forward', 'part 1.tex', 1), /current project/);
  fs.unlinkSync(chapter);
  console.log('Native history, comparison order, save preservation and project boundaries passed.');
  if (!fs.existsSync(path.join(m.tex, 'latexmk'))) return;
  fs.writeFileSync(chapter, '\\section{Introduction}\nA unique phrase to locate in the abstract.\n');
  const prepared = core.setup(core.inspect(root), root, 'isolated', path.resolve(__dirname, '..'), true);
  core.atomic(manifest, {...prepared, approved: true});
  let result;
  try {
    result = await build(manifest);
  } finally {
    const alias = path.join('/private/tmp', 'latex-desk-build-' + process.getuid(), core.hash(session));
    if (fs.existsSync(alias) && fs.realpathSync(alias) === path.join(prepared.cache, 'work')) fs.unlinkSync(alias);
  }
  assert.equal(result.state, 'success', JSON.stringify(result));
  const {page, x, y} = await tool('forward', 'part 1.tex', '2', '3');
  assert.equal(page, 1);
  const position = await tool('reverse', String(page), String(x), String(y), 'A ', 'unique', 'unique phrase');
  assert.deepEqual(position, {file: 'part 1.tex', line: 2, column: 3, length: 6});
  console.log('MacTeX forward and reverse SyncTeX and word positioning passed.');
}

test().finally(() => fs.rmSync(base, {recursive: true, force: true})).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
