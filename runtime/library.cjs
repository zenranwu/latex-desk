'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

const inside = (directory, file) => file === directory || file.startsWith(directory + path.sep);
const excluded = new Set(['output', 'node_modules', 'build', 'dist', '__MACOSX']);

// Validate one known record without enumerating unrelated files. Never
// follow links, including links that replaced an ancestor since indexing.
function managedFile(base, device, root, trash = false) {
  if (!inside(base, root) || path.resolve(root) !== root || path.extname(root).toLowerCase() !== '.tex') return;
  const parts = path.relative(base, root).split(path.sep);
  if (!trash && (parts.length > 13 || parts.some(part => part.startsWith('.') || excluded.has(part)))) return;
  let cursor = base;
  for (const part of parts.slice(0, -1)) {
    cursor = path.join(cursor, part);
    const st = fs.lstatSync(cursor, {throwIfNoEntry:false});
    if (!st?.isDirectory() || st.dev !== device) return;
  }
  const st = fs.lstatSync(root, {throwIfNoEntry:false});
  if (st?.isFile() && st.dev === device) return st;
}

function physicalFolder(directory) {
  if (typeof directory !== 'string' || !path.isAbsolute(directory) || directory.split(path.sep).includes('..'))
    throw Error('Select a project folder using its absolute path.');
  const selected = path.resolve(directory);
  if (!fs.lstatSync(selected).isDirectory()) throw Error('Select a project folder, not a link or file.');
  const project = fs.realpathSync(selected);
  // Allow macOS's standard temporary directory aliases, but not a linked
  // ancestor inside an imported tree.
  if (project !== selected && !(process.platform === 'darwin' &&
      /^\/(tmp|var)\//.test(selected) && project === '/private' + selected))
    throw Error('Choose the original project folder instead of a path through a link.');
  return project;
}

function storageFolder(directory, home) {
  const root = physicalFolder(directory);
  const user = os.homedir();
  const protectedFolders = ['/', '/Users', '/Volumes', '/Applications', '/System', '/Library',
    '/private', '/private/tmp', '/private/var', '/tmp', '/var', user,
    ...['Desktop', 'Documents', 'Downloads', 'Library', 'Pictures', 'Movies', 'Music'].map(name => path.join(user, name))];
  if (protectedFolders.includes(root) || inside(root, home) || inside(home, root) || inside(root, user) ||
      fs.statSync(root).dev !== fs.statSync(path.dirname(root)).dev)
    throw Error('Choose a dedicated project library folder.');
  return root;
}

// Directory import only. Do not follow TeX includes, Workspace folders,
// symlinks or build recipes. Bound the whole selection, not just each folder.
function scanFolders(directories, hasDocumentClass, index) {
  if (!directories.length) throw Error('Select a project folder.');
  let entries = 0, files = 0, bytes = 0;
  const added = [];
  const tooLarge = () => Error('This selection is too large to scan. Select a smaller folder or individual main .tex files.');
  for (const directory of new Set(directories)) {
    const project = physicalFolder(directory);
    if (project === path.parse(project).root) throw tooLarge();
    const device = fs.statSync(project).dev;
    const sources = [], roots = [];
    function scan(folder, depth) {
      if (depth > 12) throw tooLarge();
      if (fs.realpathSync(folder) !== folder) throw Error('A selected folder moved while scanning.');
      if (fs.statSync(folder).dev !== device) return;
      const dir = fs.opendirSync(folder);
      try {
        for (let entry; (entry = dir.readSync());) {
          if (++entries > 10000) throw tooLarge();
          if (entry.name.startsWith('.') || excluded.has(entry.name) || entry.isSymbolicLink()) continue;
          const file = path.join(folder, entry.name);
          if (entry.isDirectory()) { scan(file, depth + 1); continue; }
          if (!entry.isFile() || path.extname(file).toLowerCase() !== '.tex') continue;
          if (++files > 2000) throw tooLarge();
          if (fs.realpathSync(file) !== file) throw Error('A source file moved while scanning.');
          const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
          try {
            const stat = fs.fstatSync(fd);
            if (!stat.isFile()) throw Error('A source file changed while scanning.');
            if (stat.dev !== device) continue;
            // A routine library refresh needs just the preamble. An oversized
            // file in one project should not hide the entire library.
            const size = index ? Math.min(stat.size, 64 * 1024) : stat.size;
            bytes += size;
            if (size > 2 * 1024 * 1024 || bytes > 32 * 1024 * 1024) throw tooLarge();
            const data = Buffer.alloc(size);
            const count = fs.readSync(fd, data, 0, size, 0);
            if (index) index.set(file, stat.mtime.toISOString());
            sources.push(file);
            if (hasDocumentClass(data.toString('utf8', 0, count))) roots.push(file);
          } finally { fs.closeSync(fd); }
        }
      } finally { dir.closeSync(); }
    }
    scan(project, 0);
    if (!sources.length) continue;
    const byDepth = (a, b) => a.split(path.sep).length - b.split(path.sep).length || a.localeCompare(b);
    if (index) {
      // Do not collapse a collection of independent papers into one workspace.
      for (const root of roots.sort(byDepth)) added.push({root, project:path.dirname(root), input:root});
      continue;
    }
    if (!roots.length) {
      sources.sort(byDepth);
      roots.push(sources.find(file => path.basename(file).toLowerCase() === 'main.tex') || sources[0]);
    }
    for (const root of roots.sort(byDepth)) added.push({root, project, input: project});
  }
  if (!index && !added.length) throw Error('No .tex files found in the selected folders. Select another folder.');
  return added;
}

// Keep 0.4/0.5 recents in place. Opening a document updates that same record.
// Aliases remain separate so removing and re-adding a project restores its name.
module.exports = function library(home, atomic, hasDocumentClass, hash) {
  const projectsFile = path.join(home, 'recents.json');
  const aliasesFile = path.join(home, 'project-names.json');
  const identityFile = path.join(home, 'project-identities.json');
  const folder = item => item.project || path.dirname(item.root);

  function load(file, fallback) {
    try { return JSON.parse(fs.readFileSync(file, 'utf8')); }
    catch (error) {
      if (error.code === 'ENOENT') return fallback;
      throw Error('Cannot read ' + path.basename(file) + '. The project library was left unchanged.');
    }
  }

  function snapshot() {
    const items = load(projectsFile, []), names = load(aliasesFile, {});
    if (!Array.isArray(items) || !items.every(item => item && typeof item.root === 'string' &&
        path.isAbsolute(item.root) && (!item.project || typeof item.project === 'string')) ||
        !names || Array.isArray(names) || typeof names !== 'object' ||
        !Object.values(names).every(value => typeof value === 'string')) {
      throw Error('Invalid project library. Existing entries were left unchanged.');
    }
    // Relocated identities outlive a removal from Recents, just as aliases do.
    // A new article reusing a vacated path must not reuse the moved article's ID.
    const identities = fs.statSync(identityFile, {throwIfNoEntry:false}) ? load(identityFile, {}) : {};
    if (!identities || Array.isArray(identities) || typeof identities !== 'object')
      throw Error('Invalid project identities. The project library was left unchanged.');
    const used = new Map();
    function identity(root, item = {}) {
      const saved = identities[root] || item;
      let stableId = saved.stableId, previousRoots = saved.previousRoots || [];
      if (stableId === undefined) {
        stableId = hash(root);
        for (let n = 1; used.has(stableId) && used.get(stableId) !== root; n++)
          stableId = hash(root + '\0' + n);
      }
      if (!path.isAbsolute(root) || typeof stableId !== 'string' || !/^[a-f0-9]{16}$/.test(stableId) ||
          !Array.isArray(previousRoots) || !previousRoots.every(p => typeof p === 'string' && path.isAbsolute(p)) ||
          (used.has(stableId) && used.get(stableId) !== root)) throw Error('Invalid or conflicting project identities.');
      used.set(stableId, root);
      return {stableId, previousRoots};
    }
    for (const root of Object.keys(identities)) identity(root);
    for (const item of items) Object.assign(item, identity(item.root, item));
    return {items, names, identities, identity};
  }

  function displayName(item, names) {
    const alias = names[item.root];
    return {name: alias || path.basename(folder(item)), hasDisplayName: !!alias};
  }

  function list({items, names}) {
    return items.map(item => ({
      ...item, input: item.input || item.root, project: folder(item), opened: item.opened || '',
      ...displayName(item, names),
      favorite: item.favorite === true, group: typeof item.group === 'string' ? item.group : ''
    }));
  }

  // Serialize read-modify-write across independent CLI invocations. A process
  // that exits unexpectedly leaves an owner PID which can be reclaimed.
  function update(change) {
    fs.mkdirSync(home, {recursive: true});
    const lock = path.join(home, '.library.lock');
    const wait = new Int32Array(new SharedArrayBuffer(4));
    for (let attempt = 0; ; attempt++) {
      try { fs.symlinkSync(String(process.pid), lock); break; }
      catch (error) {
        if (error.code !== 'EEXIST') throw error;
        if (attempt >= 100) throw Error('The project library is busy. Please try again.');
        try {
          const pid = Number(fs.readlinkSync(lock));
          if (Number.isSafeInteger(pid) && pid > 0) process.kill(pid, 0);
        } catch (probe) {
          if (probe.code === 'ESRCH') fs.rmSync(lock, {force: true});
        }
        Atomics.wait(wait, 0, 0, 10);
      }
    }
    try {
      const state = snapshot();
      const target = change(state);
      if (target === projectsFile) atomic(projectsFile, state.items);
      if (target === aliasesFile) atomic(aliasesFile, state.names);
      return state;
    } finally {
      // A failed lock cleanup must not turn a committed move into a failure.
      // The next CLI invocation can reclaim this process's stale lock.
      try { fs.unlinkSync(lock); } catch {}
    }
  }

  function find(items, root) {
    const item = items.find(row => row.root === root);
    if (!item) throw Error('This project is no longer in the library.');
    return item;
  }

  function label(value, kind) {
    if (typeof value !== 'string') throw Error('Enter a ' + kind + '.');
    value = value.trim();
    if (value.length > 120 || /[\x00-\x1f\x7f]/.test(value))
      throw Error('Use a ' + kind + ' of up to 120 characters on one line.');
    return value;
  }

  function recordOpened(entry, details = false) {
    const state = update(({items, identity}) => {
      const index = items.findIndex(item => item.root === entry.root);
      const previous = index < 0 ? {} : items.splice(index, 1)[0];
      items.unshift({...previous, ...entry, ...identity(entry.root, previous), opened: new Date().toISOString()});
      return projectsFile;
    });
    const title = displayName(state.items[0], state.names);
    const {stableId, previousRoots} = state.items[0];
    return details ? {...title, stableId, previousRoots} : title.name;
  }

  function addToLibrary(paths) {
    if (!paths.length) throw Error('Select one or more main .tex files.');
    // Validate the whole selection before committing anything. No folder walk,
    // TeX reads, project setup, trust decisions or compilation on this path.
    return addEntries(paths.map(file => {
      if (!path.isAbsolute(file) || path.extname(file).toLowerCase() !== '.tex')
        throw Error('Choose an absolute path to a main .tex file.');
      const root = fs.realpathSync(file);
      if (path.extname(root).toLowerCase() !== '.tex' || !fs.statSync(root).isFile())
        throw Error('Choose a regular .tex file.');
      return {root, input: root, project: path.dirname(root)};
    }));
  }

  function addEntries(entries) {
    return list(update(state => {
      const known = new Set(state.items.map(item => item.root)), added = [];
      for (const entry of entries) {
        if (known.has(entry.root)) continue;
        known.add(entry.root);
        added.push({...entry, ...state.identity(entry.root), opened: '', favorite: false, group: ''});
      }
      if (!added.length) return;
      state.items = added.concat(state.items);
      return projectsFile;
    }));
  }

  // Recents are global. Membership and modification times are derived from the
  // chosen physical library only and never persisted as sticky membership flags.
  function libraryIndex(directory) {
    const base = storageFolder(directory, home);
    const device = fs.statSync(base).dev;
    const trash = path.join(base, '.Trash');
    const index = new Map();
    const discovered = scanFolders([base], hasDocumentClass, index);
    const rows = addEntries(discovered);
    return rows.map(item => {
      const root = item.root;
      const trashed = inside(trash, root);
      let modified = index.get(root);
      // Never recursively enumerate Trash. Only stat managed, known entries
      // after verifying each component to avoid following links outside it.
      if (trashed && item.trashOrigin) modified = managedFile(base, device, root, true)?.mtime.toISOString();
      // Do not probe an external recent file: it may be on a disconnected
      // drive or belong to a different privacy domain.
      const inLibrary = modified !== undefined;
      if (inLibrary && item.project !== libraryFolder(base, item)) {
        item.project = path.dirname(root);
        item.input = root;
        if (!item.hasDisplayName) item.name = path.basename(item.project);
      }
      return {...item, inLibrary, trashed, modified: modified || item.opened};
    });
  }

  function forgetRecent(root) {
    return list(update(({items}) => {
      find(items, root).opened = '';
      return projectsFile;
    }));
  }

  function renameRecent(root, name, scope = 'one', directory) {
    name = label(name, 'display name');
    if (scope === 'folder' && directory === undefined) throw Error('Choose the current library folder.');
    return list(update(({items, names}) => {
      for (const item of projectMembers(items, root, scope, directory)) {
        if (name) names[item.root] = name;
        else delete names[item.root];
      }
      return aliasesFile;
    }));
  }

  function removeRecent(root) {
    return update(state => {
      const kept = state.items.filter(item => item.root !== root);
      if (kept.length === state.items.length) return;
      state.items = kept;
      return projectsFile;
    }).items;
  }

  // Match the boundaries shown in the index even for old workspace records
  // whose original project folder is outside the current physical library.
  function libraryFolder(base, item) {
    const project = folder(item);
    return inside(base, project) && inside(project, item.root) ? project : path.dirname(item.root);
  }

  // Older clients have a single global catalog. The physical library UI
  // passes its location to constrain mutations to live, non-Trash records.
  function libraryScope(directory) {
    if (directory === undefined) return {eligible: () => true, projectOf: folder};
    const base = storageFolder(directory, home);
    const device = fs.statSync(base).dev;
    return {
      eligible: item => !item.trashOrigin && managedFile(base, device, item.root),
      projectOf: item => libraryFolder(base, item)
    };
  }

  function projectMembers(items, root, scope, directory) {
    if (!['one', 'folder'].includes(scope)) throw Error('Choose a project or its folder.');
    const target = find(items, root);
    const {eligible, projectOf} = libraryScope(directory);
    if (!eligible(target)) throw Error('This project is no longer in the library.');
    if (scope === 'one') return [target];
    const project = projectOf(target);
    return items.filter(item => item === target || (projectOf(item) === project && eligible(item)));
  }

  function favoriteProject(root, flag, directory) {
    if (!['0', '1'].includes(flag)) throw Error('Choose whether to favorite this project.');
    return list(update(({items}) => {
      const target = find(items, root);
      if (!libraryScope(directory).eligible(target)) throw Error('This project is no longer in the library.');
      target.favorite = flag === '1';
      return projectsFile;
    }));
  }

  function groupProject(root, name, scope, directory) {
    name = label(name, 'group name');
    return list(update(({items}) => {
      for (const item of projectMembers(items, root, scope, directory)) item.group = name;
      return projectsFile;
    }));
  }

  function renameGroup(old, name, directory) {
    name = label(name, 'group name');
    return list(update(({items}) => {
      const {eligible} = libraryScope(directory);
      const members = items.filter(item => old && item.group === old && eligible(item));
      if (!members.length) throw Error('This group is no longer in the library.');
      for (const item of members) item.group = name;
      return projectsFile;
    }));
  }

  function move(root, before, after, carry, operation) {
    return list(update(state => {
      require('./relocate.cjs')({home, hash, projectsFile, aliasesFile, identityFile}, state,
        root, before, after, carry, operation);
    }));
  }

  function relocateProject(root, before, after, carry, operation) {
    if (operation !== undefined && !['trash','restore'].includes(operation)) throw Error('Unknown project move.');
    return move(root, before, after, carry, operation);
  }

  function relocateLibrary(before, after, carry) {
    return move(null, before, storageFolder(after, home), carry, 'library');
  }

  // The native app publishes a complete, independent copy by exclusive rename.
  // Check for stale metadata both before publishing and under the commit lock.
  // A file's location determines its cache and MCP grant, even for a chapter
  // later opened as a separate main document.
  function registerCopy(root, source, target, directory, phase) {
    const base = storageFolder(directory, home);
    const device = fs.statSync(base).dev;
    const visible = folder => inside(base, folder) && path.resolve(folder) === folder &&
      path.relative(base, folder).split(path.sep).every(part => part && !part.startsWith('.') && !excluded.has(part));
    if (!['check', 'commit'].includes(phase) || !visible(source) || !visible(target) ||
        inside(source, target) || inside(target, source) || !inside(source, root) ||
        physicalFolder(source) !== source || physicalFolder(path.dirname(target)) !== path.dirname(target) ||
        !managedFile(base, device, root)) throw Error('Choose two separate project folders in this library.');
    return list(update(state => {
      const selected = find(state.items, root);
      if (folder(selected) !== source || selected.trashOrigin) throw Error('Refresh the library before copying this project.');
      const conflict = () => Error('The destination already has files, history or permissions. Choose a new folder name.');
      if (phase === 'check') {
        if (fs.lstatSync(target, {throwIfNoEntry:false})) throw conflict();
      } else if (physicalFolder(target) !== target) throw conflict();
      if ([...Object.keys(state.names), ...Object.keys(state.identities)].some(file => inside(target, file)) ||
          state.items.some(row => inside(target, row.root) || inside(target, folder(row)) ||
            (folder(row) !== base && folder(row) !== source && inside(base, folder(row)) && inside(folder(row), target))))
        throw conflict();
      const destination = file => path.join(target, path.relative(source, file));
      const sessions = path.join(home, 'projects');
      let entries = 0;
      function inspect(dir, depth) {
        if (depth > 24 || fs.realpathSync(dir) !== dir || fs.statSync(dir).dev !== device)
          throw Error('The project changed during copying.');
        const stream = fs.opendirSync(dir);
        try {
          for (let item; (item = stream.readSync());) {
            if (++entries > 10000 || !(item.isDirectory() || item.isFile()))
              throw Error('Copy only a dedicated project folder without links or special files.');
            const file = path.join(dir, item.name);
            if (item.isDirectory()) inspect(file, depth + 1);
            else if (path.extname(file).toLowerCase() === '.tex') {
              const next = phase === 'check' ? destination(file) : file;
              if (fs.lstatSync(path.join(sessions, hash(next)), {throwIfNoEntry:false})) throw conflict();
            }
          }
        } finally { stream.closeSync(); }
      }
      inspect(phase === 'check' ? source : target, 0);
      if (phase === 'check') return;
      const copies = [];
      for (const item of state.items) {
        if (!inside(source, item.root) || !managedFile(base, device, item.root)) continue;
        const next = destination(item.root);
        if (!managedFile(base, device, next)) throw Error('The copy is missing a source file or is too deeply nested.');
        const original = folder(item);
        const project = inside(source, original) && inside(original, item.root) ? destination(original) : path.dirname(next);
        // Do not follow an absolute workspace or an external subfile back
        // to the original. Only preserve the registered project boundary.
        copies.push({root:next, project, input:project === path.dirname(next) ? next : project,
          ...state.identity(next), opened:'', favorite:false, group:''});
      }
      if (!copies.some(item => item.root === destination(root))) throw Error('The selected main file has moved.');
      state.items = copies.concat(state.items);
      return projectsFile;
    }));
  }

  return {recentProjects: () => list(snapshot()), recordOpened, addToLibrary, removeRecent, renameRecent,
    favoriteProject, groupProject, renameGroup, relocateProject, relocateLibrary, registerCopy, libraryIndex, forgetRecent,
    addFoldersToLibrary: directories => addEntries(scanFolders(directories, hasDocumentClass))};
};
