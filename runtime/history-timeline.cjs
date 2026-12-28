'use strict';
const {changes} = require('./history.cjs');
const {inlineDiff} = require('./history-inline.cjs');

// Group only successive autosaves to a single file. A named version, manual
// save, external edit, MCP edit or AI edit always marks its own point in time.
function groupKey(row) {
  if (!row.baseId || row.label || !row.reason.startsWith('Autosaved ') || row.changed.length !== 1) return;
  const file = row.changed[0];
  if (file.kind === 'Modified') return file.file;
}

async function timeline(store) {
  const ids = await store.revisionIds();
  const labels = store.labels();
  const result = [];
  let group = [], key, day, start, last;
  let base = {}, previous = {};
  function finish() {
    if (!group.length) return;
    const newest = group.at(-1);
    result.push(group.length === 1 ? {...newest, children: []} : {
      ...newest, baseId: group[0].baseId, changed: changes(base, previous), children: group.reverse()
    });
    group = [];
  }
  // Keep only two full file manifests in memory, even on a long-lived paper.
  for (let i = ids.length - 1; i >= 0; i--) {
    const id = ids[i];
    const {created, reason, files} = await store.read(id);
    const row = {id, created, reason, label: labels[id] || '', baseId: ids[i + 1] || '',
      changed: changes(previous, files)};
    const file = groupKey(row);
    const date = new Date(created), local = date.toDateString(), time = date.getTime();
    if (!file || file !== key || local !== day || !(time >= last && time - last <= 300000 && time - start <= 1800000)) {
      finish();
      base = previous;
      start = time;
      key = file;
      day = local;
    }
    group.push(row);
    previous = files;
    last = time;
  }
  finish();
  return result.reverse();
}

async function inline(store, file, id, baseId) {
  const [older, newer] = baseId ? [id, baseId].sort() : [null, id];
  const after = await store.read(newer);
  const exists = Object.hasOwn(after.files, file);
  const before = older && await store.read(older);
  if (!exists && !(before && Object.hasOwn(before.files, file))) throw Error('File absent in this version.');
  // History.content verifies each object's digest. Never consult a live file.
  const source = exists ? await store.content(newer, file) : '';
  const original = !older || before.files[file] === after.files[file] ? source : await store.content(older, file);
  return {...inlineDiff(original, source), exists, source};
}

module.exports = {timeline, inline};
