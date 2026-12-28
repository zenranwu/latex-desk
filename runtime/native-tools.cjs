'use strict';

const fs = require('node:fs');
const path = require('node:path');
const {execFileSync, spawnSync} = require('node:child_process');
const {read} = require('./core.cjs');
const {History, changes, relativeSource} = require('./history.cjs');

// SyncTeX can return an input anywhere on disk, including a package in texmf.
// Only offer files in the writing window's own source tree.
function source(manifest, name) {
  const absolute = path.resolve(manifest.project, name);
  const file = relativeSource(manifest.project, absolute);
  if (!file || !fs.existsSync(absolute) ||
      fs.realpathSync(absolute).normalize() !== absolute.normalize() ||
      !fs.statSync(absolute).isFile()) {
    throw Error('This location does not point to a source file in the current project.');
  }
  return {absolute, file};
}

function positive(value) {
  const n = Number(value);
  if (!Number.isSafeInteger(n) || n < 1) throw Error('Invalid SyncTeX location.');
  return n;
}

function coordinate(value) {
  const n = Number(value);
  if (!Number.isFinite(n)) throw Error('Invalid SyncTeX coordinate.');
  return n;
}

function sync(manifest, args) {
  if (!fs.existsSync(manifest.preview) || !fs.existsSync(manifest.preview.slice(0, -4) + '.synctex.gz')) {
    throw Error('Build the PDF with SyncTeX enabled to locate this passage.');
  }
  const output = execFileSync(path.join(manifest.tex, 'synctex'), args, {
    cwd: path.dirname(manifest.root), encoding: 'utf8', timeout: 12000,
    stdio: ['ignore', 'pipe', 'pipe'], env: {...process.env, LC_ALL: 'C'}
  });
  const fields = Object.create(null);
  for (const [, key, value] of output.matchAll(/^([a-zA-Z]+):(.+)$/gm)) {
    // "view" can return multiple positions. Keep the first matching box.
    fields[key] ??= value;
  }
  if (!fields.Page && !fields.Input) throw Error('No match here. Try a line of typeset text or rebuild the PDF.');
  return fields;
}

function forward(manifest, file, line, column = 1) {
  const {absolute} = source(manifest, file);
  const fields = sync(manifest, ['view', '-i', [positive(line), positive(column), absolute].join(':'), '-o', manifest.preview]);
  return {page: positive(fields.Page), x: coordinate(fields.x), y: coordinate(fields.y)};
}

function reverse(manifest, page, x, y, before = '', word = '', after = '') {
  const fields = sync(manifest, ['edit', '-o', [positive(page), coordinate(x), coordinate(y), manifest.preview].join(':')]);
  const input = path.resolve(path.dirname(manifest.root), fields.Input);
  const {file, absolute} = source(manifest, input);
  const line = positive(fields.Line);
  const column = Number(fields.Column) > 0 ? positive(fields.Column) : 1;
  if ((before || after) && fs.statSync(absolute).size <= 2 * 1024 * 1024) {
    const development = path.join(__dirname, '../extension/word-sync.cjs');
    const {refine} = fs.existsSync(development)
      ? require(development) : require('../extensions/latex-desk-0.1.0/word-sync.cjs');
    const text = read(absolute);
    const match = refine(text, line, before, after, word);
    if (match) {
      const lines = text.slice(0, match.offset).split('\n');
      return {file, line: lines.length, column: lines.at(-1).length + 1, length: match.end - match.offset};
    }
  }
  return {file, line, column, length: 0};
}

// Swift queues save events and stages the bytes at the instant of each save.
// A second save can reach the disk before the first helper has even started.
function override(manifest, file, staged) {
  const absolute = source(manifest, file).absolute;
  if (path.dirname(staged) !== manifest.session || !/^save-[0-9a-f-]{36}\.tmp$/i.test(path.basename(staged))) {
    throw Error('Invalid saved-source capture.');
  }
  const fd = fs.openSync(staged, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  try {
    const st = fs.fstatSync(fd);
    if (!st.isFile() || st.size > 2 * 1024 * 1024) throw Error('Source history paused: saved file exceeds 2 MB.');
    return {file: absolute, bytes: fs.readFileSync(fd)};
  } finally {
    fs.closeSync(fd);
  }
}

async function pair(store, first, second) {
  const ids = [first, second].sort();
  const before = await store.read(ids[0]);
  const after = await store.read(ids[1]);
  return {before, after, files: changes(before.files, after.files)};
}

async function diff(store, file, first, second) {
  const {before, after, files} = await pair(store, first, second);
  if (!files.some(entry => entry.file === file)) throw Error('This file has no changes in the selected comparison.');
  // Compare only verified immutable objects, never live editor files.
  const object = async version => {
    if (!Object.hasOwn(version.files, file)) return '/dev/null';
    await store.content(version.id, file);
    return path.join(store.dir, 'objects', version.files[file]);
  };
  const result = spawnSync('/usr/bin/diff', ['-U', '4', await object(before), await object(after)], {
    encoding: 'utf8', timeout: 12000, maxBuffer: 24 * 1024 * 1024, env: {...process.env, LC_ALL: 'C'}
  });
  if (result.error || (result.status !== 1 && result.status !== 0)) throw Error('Could not compare these versions.');
  // Strip the implementation paths from the unified diff header.
  const text = result.stdout.replace(/^[^\n]*\n[^\n]*\n/, '');
  return {text, added: (text.match(/^\+/gm) || []).length, removed: (text.match(/^-/gm) || []).length};
}

async function run(projectPath, action, ...args) {
  const manifest = JSON.parse(read(projectPath));
  if (manifest.approved !== true || path.join(manifest.session, 'project.json') !== projectPath) {
    throw Error('Open and trust this project in LaTeX Desk first.');
  }
  if (action === 'forward') return forward(manifest, ...args);
  if (action === 'reverse') return reverse(manifest, ...args);
  const store = new History(manifest);
  switch (action) {
    case 'capture': {
      const [reason, file, staged] = args;
      const {id} = await store.capture(reason, file ? override(manifest, file, staged) : undefined);
      return {id};
    }
    case 'versions':
      return (await store.list()).map(({id, created, reason, label, changed}) =>
        ({id, created, reason, label, count: changed.length}));
    case 'timeline':
      return require('./history-timeline.cjs').timeline(store);
    case 'inline':
      return require('./history-timeline.cjs').inline(store, ...args);
    case 'name': {
      const [name, version] = args;
      if ((!version && !name.trim()) || name.trim().length > 120 || /[\x00-\x1f\x7f]/.test(name)) {
        throw Error('Use a version name of up to 120 characters on one line.');
      }
      const id = version || (await store.capture('Named version', undefined, true)).id;
      await store.label(id, name);
      return {id};
    }
    case 'files': {
      const [id, compared] = args;
      if (compared) return (await pair(store, id, compared)).files;
      const version = await store.read(id);
      const main = path.relative(manifest.project, manifest.root);
      const files = Object.keys(version.files).sort();
      if (files.includes(main)) files.unshift(...files.splice(files.indexOf(main), 1));
      return files.map(file => ({file, kind: ''}));
    }
    case 'content': {
      const [file, id, compared] = args;
      if (compared) return diff(store, file, id, compared);
      if (!Object.hasOwn((await store.read(id)).files, file)) throw Error('File absent in this version.');
      return {text: await store.content(id, file)};
    }
    default: throw Error('Unknown native tool.');
  }
}

module.exports = {run};
