'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const assert = require('node:assert/strict');

const temp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'desk-timeline-')));
process.env.HOME = temp;
process.env.LATEX_DESK_HOME = path.join(temp, 'metadata');
process.env.TZ = 'Asia/Shanghai';
const core = require('../runtime/core.cjs');
const {run} = require('../runtime/native-tools.cjs');
const {inlineDiff} = require('../runtime/history-inline.cjs');

function recover({text, spans}, ignored) {
  let pos = 0, value = '';
  for (const {start, length, kind} of spans) {
    assert.ok(start >= pos && length > 0 && start + length <= text.length);
    assert.ok(kind === 'added' || kind === 'removed');
    value += text.slice(pos, start);
    if (kind !== ignored) value += text.slice(start, start + length);
    pos = start + length;
  }
  return value + text.slice(pos);
}

function compare(old, next) {
  const diff = inlineDiff(old, next);
  assert.equal(recover(diff, 'added'), old);
  assert.equal(recover(diff, 'removed'), next);
  return diff.spans.map(({start, length, kind}) => [kind, diff.text.slice(start, start + length)]);
}

function diffTests() {
  assert.deepEqual(compare('\\textbf{Initial text}', '\\textit{Revised text}'), [
    ['removed', '\\textbf'], ['added', '\\textit'], ['removed', 'Initial'], ['added', 'Revised']
  ]);
  assert.deepEqual(compare('𝛂 é 看旧稿 👩‍🚀\r\n', '𝛂 é 看新稿 👨‍🚀\r\n'), [
    ['removed', '旧'], ['added', '新'], ['removed', '👩‍🚀'], ['added', '👨‍🚀']
  ]);
  assert.deepEqual(compare('Use cafe\u0301.', 'Use café.'), [['removed','cafe\u0301'], ['added','café']]);
  assert.deepEqual(compare('\n一行\n尾', '\n一行\n新增\n尾'), [['added','新增\n']]);
  assert.deepEqual(compare('a\nb\nc\n', 'a\nc\n'), [['removed','b\n']]);
  assert.deepEqual(compare('same', 'same'), []);
  assert.deepEqual(compare('We make use of the telescope in order to observe the blue comet.',
    'We observe the blue comet through the telescope.'), [
    ['removed',' make use of the telescope in order to'], ['added',' through the telescope']
  ]);
  for (const [a, b] of [['', 'new'], ['old', ''], ['x\n', 'x'], ['a\tb', 'a b'],
    ['\n'.repeat(100000), '\n'.repeat(100001)], ['a'.repeat(2000000), 'b'.repeat(2000000)],
    ['a b '.repeat(10000), 'c d '.repeat(10000)]]) {
    const edits = compare(a,b);
    assert.ok(edits.length && edits.length <= 2);
  }
  const unchanged = 'unchanged text\n'.repeat(10000);
  assert.deepEqual(compare(unchanged + 'A brief text.\n' + unchanged,
    unchanged + 'A longer text.\n' + unchanged), [['removed','brief'], ['added','longer']]);

  // Arbitrary Unicode and repeated tokens must round-trip to both inputs.
  let seed = 7;
  const next = () => seed = (seed * 48271) % 2147483647;
  const parts = ['🙂', '👩‍🚀', 'café', 'é', '\r\n', '\n', '\t', ' ', '\\alpha', '{', '}', '10', '科学', 'test'];
  const sample = () => Array.from({length: next() % 42}, () => parts[next() % parts.length]).join('');
  for (let i = 0; i < 500; i++) compare(sample(), sample());
}

async function test() {
  diffTests();
  const project = path.join(temp, 'Paper');
  const root = path.join(project, 'main.tex'), side = path.join(project, 'part.tex');
  const session = path.join(core.HOME, 'projects', core.hash(root));
  const manifest = path.join(session, 'project.json');
  const tool = (...args) => run(manifest, ...args);
  fs.mkdirSync(project);
  core.atomic(manifest, {project, root, session, approved:false});
  await assert.rejects(tool('timeline'), /trust/);
  await assert.rejects(tool('inline', 'main.tex', ''), /trust/);
  core.atomic(manifest, {project, root, session, approved:true});
  assert.deepEqual(await tool('timeline'), []);
  const ids = [];
  const revision = id => path.join(session, 'history/revisions', id + '.json');
  async function save(minute, value, reason = 'Autosaved main.tex', file = root) {
    if (value === null) fs.unlinkSync(file);
    else fs.writeFileSync(file, value);
    const {id} = await tool('capture', reason);
    const event = JSON.parse(core.read(revision(id)));
    event.created = new Date(2026, 0, 12, 23, minute).toISOString();
    core.atomic(revision(id), event);
    ids.push(id);
    return id;
  }
  const first = await save(0, 'Some initial text.');
  const auto1 = await save(1, 'Some edited text.');
  const auto2 = await save(3, 'Some new text.');
  const manual = await save(4, 'Manual', 'Saved main.tex');
  const named = await save(5, 'Named');
  await tool('name', 'Submission', named);
  const mcp = await save(6, 'MCP', 'MCP edit · main.tex');
  const ai = await save(7, 'AI', 'AI edit · main.tex');
  const revert1 = await save(8, 'Change');
  const revert2 = await save(9, 'AI');
  const added = await save(10, 'Side', 'Autosaved part.tex', side);
  const edited = await save(11, 'Side edit', 'Autosaved part.tex', side);
  const switched = await save(12, 'Main file');
  const deleted = await save(13, null, 'External edit', side);
  const events = [];
  for (let t = 20; t <= 55; t += 5) events.push(await save(t, String(t)));
  const lastNight = await save(59, 'Before midnight');
  const tomorrow = await save(60, 'After midnight');
  const later = await save(66, 'After gap');

  const rows = await tool('timeline');
  const entry = id => rows.find(row => row.id === id);
  const flat = rows.flatMap(row => row.children.length ? row.children : row);
  assert.deepEqual(flat.map(event => event.id), [...ids].reverse());
  for (let i = 0; i < flat.length; i++) assert.equal(flat[i].baseId, flat[i + 1]?.id || '');
  for (const id of [first, manual, named, mcp, ai, added, edited, switched, deleted, tomorrow, later])
    assert.deepEqual(entry(id).children, []);
  assert.equal(entry(named).label, 'Submission');
  assert.equal(entry(mcp).reason, 'MCP edit · main.tex');
  assert.equal(entry(ai).reason, 'AI edit · main.tex');
  assert.deepEqual(entry(auto2).children.map(row => row.id), [auto2, auto1]);
  assert.equal(entry(auto2).baseId, first);
  assert.deepEqual(entry(auto2).changed, [{file:'main.tex',kind:'Modified'}]);
  assert.deepEqual(entry(revert2).changed, []);
  assert.deepEqual(entry(revert2).children.map(row => row.id), [revert2, revert1]);
  assert.equal(entry(events[6]).children.length, 7);
  assert.equal(entry(lastNight).children.length, 2);
  assert.deepEqual(entry(added).changed, [{file:'part.tex', kind:'Added'}]);
  assert.deepEqual(entry(deleted).changed, [{file:'part.tex', kind:'Deleted'}]);
  assert.deepEqual(await tool('versions').then(rows => rows.map(v => v.id)), [...ids].reverse());

  fs.writeFileSync(root, 'Live editor text must stay out of history.');
  assert.deepEqual(await tool('inline', 'main.tex', first), {
    text:'Some initial text.', source:'Some initial text.', exists:true, spans:[]
  });
  const diff = await tool('inline', 'main.tex', auto2, first);
  assert.deepEqual(diff, await tool('inline', 'main.tex', first, auto2));
  assert.equal(diff.source, 'Some new text.');
  assert.equal(recover(diff, 'added'), 'Some initial text.');
  assert.equal(recover(diff, 'removed'), diff.source);
  assert.deepEqual((await tool('inline', 'main.tex', ai, revert2)).spans, []);
  assert.deepEqual(await tool('inline', 'part.tex', added, revert2), {
    text:'Side', source:'Side', exists:true, spans:[{start:0,length:4,kind:'added'}]
  });
  assert.deepEqual(await tool('inline', 'part.tex', switched, deleted), {
    text:'Side edit', source:'', exists:false, spans:[{start:0,length:9,kind:'removed'}]
  });
  await assert.rejects(tool('inline', '../outside.tex', first, auto1), /absent/i);
  await assert.rejects(tool('inline', 'part.tex', '../history'), /unknown/i);
  const hash = JSON.parse(core.read(revision(first))).files['main.tex'];
  fs.writeFileSync(path.join(session, 'history/objects', hash), 'Corrupt');
  await assert.rejects(tool('inline', 'main.tex', auto1, first), /damaged/);
  assert.equal(core.read(root), 'Live editor text must stay out of history.');
  console.log('Timeline grouping, ungrouped snapshots, inline UTF-16 differences and integrity checks passed.');
}
test().finally(() => fs.rmSync(temp, {recursive:true,force:true})).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
