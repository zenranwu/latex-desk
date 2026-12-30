'use strict';
const fs = require('node:fs');
const path = require('node:path');

const stat = file => fs.lstatSync(file, {throwIfNoEntry: false});
const within = (folder, file) => typeof file === 'string' && (file === folder || file.startsWith(folder + path.sep));
const normalized = file => typeof file === 'string' && path.isAbsolute(file) && file !== '/' && path.resolve(file) === file;

function readFile(file) {
  const st = stat(file);
  if (!st) return;
  if (!st.isFile()) throw Error('Unexpected file in the local project data.');
  return fs.readFileSync(file, 'utf8');
}

// Invoked under the library lock after an exclusive move by the native app.
// Never modify the project or its parent. Only App Support data changes here.
module.exports = function relocate(store, state, root, before, after, carry, operation) {
  const {home, hash, projectsFile, aliasesFile, identityFile} = store;
  const {items, names, identities} = state;
  const whole = operation === 'library';
  const selected = items.find(item => item.root === root);
  if (!['0', '1'].includes(carry) || ![before, after].every(normalized) ||
      (!whole && (!normalized(root) || !selected || !within(before, root) ||
        (operation !== 'restore' && (selected.project || path.dirname(root)) !== before))) ||
      within(before, after) || within(after, before) || within(before, home) || within(after, home) ||
      within(home, before) || within(home, after) || stat(before) || !stat(after)?.isDirectory() ||
      fs.realpathSync(after) !== after) throw Error('Project location changed. Refresh the library and try again.');
  if (operation === 'trash' || operation === 'restore') {
    const trashProject = operation === 'trash' ? after : before;
    const visible = operation === 'trash' ? before : after;
    const trash = path.dirname(path.dirname(trashProject));
    const library = path.dirname(trash);
    if (path.basename(trash) !== '.Trash' || !within(library, visible) ||
        path.relative(library, visible).split(path.sep).some(part => !part || part.startsWith('.')) ||
        (operation === 'restore' && (!normalized(selected.trashOrigin) || !within(library, selected.trashOrigin))))
      throw Error('Choose a valid Trash location and a project folder inside the same library.');
  }
  const destination = file => path.join(after, path.relative(before, file));
  const sessions = path.join(home, 'projects');
  const roots = new Map();
  const conflict = () => Error('The destination already has separate project data. Choose another location.');
  // A collection can include new, unindexed files. They must not inherit
  // metadata or an MCP grant left behind by a former occupant of the path.
  for (const item of items) {
    if (whole && within(after, item.root)) throw conflict();
    if (within(before, item.root)) roots.set(item.root, item);
    else if (!whole && within(before, item.project)) throw Error('The project contains a main file outside the moved folder.');
  }
  for (const key of [...Object.keys(names), ...Object.keys(identities)]) {
    if (whole && within(after, key)) throw conflict();
    if (within(before, key) && !roots.has(key)) roots.set(key, {});
  }

  // Older versions truncated Recents. Closed and unlisted sessions can still
  // hold history and permission markers that must not survive at the old path.
  if (stat(sessions)) {
    if (!stat(sessions).isDirectory()) throw Error('Unexpected local project data directory.');
    for (const entry of fs.readdirSync(sessions, {withFileTypes:true})) {
      if (!entry.isDirectory() || !/^[a-f0-9]{16}$/.test(entry.name)) continue;
      const dir = path.join(sessions, entry.name);
      const json = readFile(path.join(dir, 'project.json'));
      let manifest;
      try { manifest = json && JSON.parse(json); } catch { /* Checked below for affected projects. */ }
      const key = manifest?.root || readFile(path.join(dir, 'mcp-access'));
      if (whole && within(after, key) && hash(key) === entry.name) throw conflict();
      if (within(before, key) && hash(key) === entry.name && !roots.has(key)) roots.set(key, manifest || {});
    }
  }

  const jobs = [];
  const occupied = new Set(items.map(item => item.root));
  for (const [old, item] of roots) {
    if (!normalized(old) || old === before) throw Error('Invalid main file in project data.');
    const next = destination(old), id = hash(next);
    const from = path.join(sessions, hash(old)), to = path.join(sessions, id);
    if (stat(to) || occupied.has(next) || Object.hasOwn(identities, next) || Object.hasOwn(names, next)) throw conflict();
    const exists = stat(next);
    if ((!exists && old === root) || (exists && (!exists.isFile() || fs.realpathSync(next) !== next)))
      throw Error('A main file is missing or points outside the moved project.');
    const project = normalized(item.project) && within(before, item.project) ? destination(item.project) : path.dirname(next);
    const input = normalized(item.input) && within(before, item.input) ? destination(item.input) : next;
    const identity = state.identity(old, item);
    const previousRoots = [...identity.previousRoots.filter(p => p !== old && p !== next), old];
    const moved = {stableId: identity.stableId, previousRoots};
    const current = stat(from);
    if (current) {
      if (!current.isDirectory() || stat(path.join(from, 'build.lock')))
        throw Error('A manuscript is still building or its local data is unavailable.');
      const json = readFile(path.join(from, 'project.json'));
      if (json && JSON.parse(json).root !== old) throw Error('The saved project identity does not match this manuscript.');
      const authorized = exists && carry === '1' && readFile(path.join(from, 'mcp-access')) === old;
      const manifest = {schema:2, id, root:next, project, input, session:to, approved:false, ...moved};
      jobs.push({from, to, manifest, authorized});
    }
    if (Object.hasOwn(names, old)) { names[next] = names[old]; delete names[old]; }
    delete identities[old];
    identities[next] = moved;
    Object.assign(item, {root:next, project, input, name:path.basename(project), ...moved});
    delete item.configurationKey;
    if (operation === 'trash') item.trashOrigin = before;
    if (operation === 'restore') delete item.trashOrigin;
    if (whole && normalized(item.trashOrigin) && within(before, item.trashOrigin))
      item.trashOrigin = destination(item.trashOrigin);
  }

  // snapshot() materializes IDs for legacy entries. Preserve unrelated
  // records exactly as they were on disk.
  let published = items;
  if (whole) {
    const original = JSON.parse(readFile(projectsFile) || '[]');
    published = original.map((item, i) => {
      if (within(before, item.root)) return items[i];
      // A renamed collection can contain the restore destination of a
      // project parked in the library's .Trash, outside the moved subtree.
      // Only the destination moves. Its session and permissions stay put.
      if (!normalized(item.trashOrigin) || !within(before, item.trashOrigin) || !normalized(item.root)) return item;
      const bin = item.root.indexOf(path.sep + '.Trash' + path.sep);
      if (bin < 1) return item;
      const library = item.root.slice(0, bin);
      if (!within(library, before) || !within(library, after)) return item;
      items[i].trashOrigin = destination(item.trashOrigin);
      return {...item, trashOrigin: items[i].trashOrigin};
    });
  }
  const transaction = fs.mkdtempSync(path.join(home, '.relocation-'));
  const undo = [];
  const json = value => JSON.stringify(value, null, 2) + '\n';
  function move(source, target) {
    fs.renameSync(source, target);
    undo.push(() => fs.renameSync(target, source));
  }
  function create(file, contents) {
    const fd = fs.openSync(file, 'wx', 0o600);
    undo.push(() => fs.unlinkSync(file));
    try { fs.writeFileSync(fd, contents); } finally { fs.closeSync(fd); }
  }
  const files = [[identityFile, identities], [aliasesFile, names], [projectsFile, published]];
  try {
    // Prepare all JSON before retiring any sessions. Keep old caches, profiles
    // and other unknown state inert outside projects/ instead of discarding it.
    for (const [file, contents] of files) {
      const staged = path.join(transaction, path.basename(file));
      fs.writeFileSync(staged, json(contents), {flag:'wx', mode:0o600});
      if (stat(file)) {
        if (!stat(file).isFile()) throw Error('Unexpected library metadata file.');
        fs.linkSync(file, staged + '.original');
      }
    }
    for (const {from, to, manifest, authorized} of jobs) {
      const archived = path.join(transaction, path.basename(from));
      move(from, archived);
      fs.mkdirSync(to, {mode:0o700});
      undo.push(() => fs.rmdirSync(to));
      for (const name of ['history', 'editor-position.plist']) {
        const old = path.join(archived, name), entry = stat(old);
        if (!entry) continue;
        if (name === 'history' ? !entry.isDirectory() : !entry.isFile()) throw Error('Invalid history or editor position.');
        move(old, path.join(to, name));
      }
      create(path.join(to, 'project.json'), json(manifest));
      if (authorized) create(path.join(to, 'mcp-access'), manifest.root);
    }
    // Publish Recents last. Each replacement has a same-volume undo operation.
    for (const [file] of files) {
      const staged = path.join(transaction, path.basename(file));
      const backup = staged + '.original';
      const restore = stat(backup) ? () => fs.renameSync(backup, file) : () => fs.unlinkSync(file);
      fs.renameSync(staged, file);
      undo.push(restore);
    }
  } catch (error) {
    let restored = true;
    for (const reverse of undo.reverse()) {
      try { reverse(); } catch { restored = false; }
    }
    if (!restored) throw Error('Local migration could not be rolled back completely. Recovery files: ' + transaction);
    try { fs.rmSync(transaction, {recursive:true, force:true}); } catch {}
    throw error;
  }
  // Never report a failed move to the UI once publication has succeeded.
  for (const [file] of files) {
    try { fs.unlinkSync(path.join(transaction, path.basename(file) + '.original')); } catch {}
  }
  if (!jobs.length) { try { fs.rmdirSync(transaction); } catch {} }
};
