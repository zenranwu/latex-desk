'use strict';

// Two passes keep unchanged lines intact and localize word-level edits to
// the paragraphs that changed. Every fallback retains both texts verbatim.
const graphemes = new Intl.Segmenter('en', {granularity:'grapheme'});
const letter = /^[\p{L}\p{N}]/u;
const ideograph = /^[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]/u;
function words(text) {
  const parts = [];
  let last = '';
  for (const {segment} of graphemes.segment(text)) {
    const ascii = /^[A-Za-z@]$/.test(segment);
    if (last === 'escape') {
      parts[parts.length - 1] += segment;
      last = ascii ? 'command' : '';
    } else if (last === 'command' && ascii) {
      parts[parts.length - 1] += segment;
    } else {
      const kind = segment === '\\' ? 'escape' : letter.test(segment) && !ideograph.test(segment) ? 'word'
        : /^[ \t]$/.test(segment) ? 'space' : '';
      if (kind && kind === last) parts[parts.length - 1] += segment;
      else parts.push(segment);
      last = kind;
    }
  }
  // Treat spacing as part of the following word when matching runs. Otherwise
  // a moved phrase can be split into unrelated substitutions at every space.
  const tokens = [];
  for (const part of parts) {
    if (tokens.length && /^[ \t]+$/.test(tokens.at(-1)) && letter.test(part)) tokens[tokens.length - 1] += part;
    else tokens.push(part);
  }
  return tokens;
}

function lines(text) {
  const parts = [];
  let start = 0;
  for (const match of text.matchAll(/\r\n?|\n/g)) {
    const end = match.index + match[0].length;
    parts.push(text.slice(start, end));
    if (parts.length > 64000) return [text];
    start = end;
  }
  if (start < text.length) parts.push(text.slice(start));
  return parts;
}

// Bounded Myers shortest edit path. At distance d, cell i holds the furthest
// x on diagonal k = 2*i - d. Backtrack matching runs, not individual tokens.
// For extensive rewrites, let the caller display a single replacement instead.
function matches(a, b, offset, n, m, budget) {
  if (!n || !m || Math.abs(n - m) > 512 || budget.work <= 0) return [];
  const trace = [];
  const down = (row, i) => i === 0 || (i < row.length && row[i] > row[i - 1]);
  for (let d = 0; d <= 512; d++) {
    const prev = trace[d - 1], row = new Int32Array(d + 1);
    trace.push(row);
    for (let i = 0; i <= d; i++) {
      if (--budget.work < 0) return [];
      let x = !d ? 0 : down(prev, i) ? prev[i] : prev[i - 1] + 1;
      let y = x - (2 * i - d);
      while (x < n && y < m && a[offset + x] === b[offset + y]) {
        if (--budget.work < 0) return [];
        x++; y++;
      }
      row[i] = x;
      if (x !== n || y !== m) continue;
      const runs = [];
      for (let cost = d; cost > 0; cost--) {
        const k = x - y, j = (k + cost) / 2;
        const prior = trace[cost - 1], insert = down(prior, j);
        const u = insert ? prior[j] : prior[j - 1];
        const v = u - (insert ? k + 1 : k - 1);
        const length = x - u - (insert ? 0 : 1);
        if (length) runs.push([offset + x - length, offset + y - length, length]);
        x = u; y = v;
      }
      return runs.reverse();
    }
  }
  return [];
}

function inlineDiff(before, after) {
  if (before === after) return {text:after, spans:[]};
  const budget = {work:500000, units:192 * 1024};
  const spans = [], output = [];
  let start = 0;
  function emit(text, kind) {
    if (!text) return;
    if (kind) spans.push({start, length:text.length, kind});
    output.push(text);
    start += text.length; // JavaScript and NSRange both count UTF-16 code units.
  }
  function compare(a, b, refine) {
    let prefix = 0, n = a.length, m = b.length;
    while (prefix < n && prefix < m && a[prefix] === b[prefix]) prefix++;
    while (n > prefix && m > prefix && a[n - 1] === b[m - 1]) { n--; m--; }
    emit(a.slice(0, prefix).join(''));
    let x = prefix, y = prefix;
    const runs = matches(a, b, prefix, n - prefix, m - prefix, budget);
    runs.push([n, m, a.length - n]);
    for (const [u, v, length] of runs) {
      const old = a.slice(x, u).join(''), next = b.slice(y, v).join('');
      if (refine && old && next && old.length + next.length <= budget.units) {
        budget.units -= old.length + next.length;
        compare(words(old), words(next), false);
      } else {
        const indent = !refine && old && next && old.match(/^[ \t]+/)?.[0];
        const common = indent && next.startsWith(indent) ? indent.length : 0;
        emit(old.slice(0, common));
        emit(old.slice(common), 'removed');
        emit(next.slice(common), 'added');
      }
      emit(a.slice(u, u + length).join(''));
      x = u + length; y = v + length;
    }
  }
  compare(lines(before), lines(after), true);
  return {text:output.join(''), spans};
}
module.exports = {inlineDiff};

// The writing panel uses the same local renderer as History. Neither the
// selection nor the suggested text becomes a command-line argument or a file.
if (require.main === module) {
  const fs = require('node:fs');
  try {
    const [oldText, newText] = JSON.parse(fs.readFileSync(0, 'utf8'));
    if ([oldText, newText].some(s => typeof s !== 'string' || s.length > 256 * 1024)) throw Error();
    process.stdout.write(JSON.stringify(inlineDiff(oldText, newText)));
  } catch { process.exitCode = 1; }
}
