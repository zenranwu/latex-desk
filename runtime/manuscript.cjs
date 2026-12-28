'use strict';
const fs = require('node:fs');
const path = require('node:path');

// Deliberately follow literal manuscript references only. A folder can contain
// several independent papers (or be the user's entire Documents folder).
function manuscriptFiles(m) {
  const files = new Set();
  let budget = 24 * 1024 * 1024;
  function visit(file) {
    const rel = path.relative(m.project, file);
    if (files.has(rel) || !/\.(tex|bib)$/i.test(rel) || files.size >= 2000 ||
        rel.split('/').some(p => !p || p.startsWith('.') || ['output','node_modules','build','dist'].includes(p))) return;
    let stat;
    try {
      if (fs.realpathSync(file) !== file) return;
      stat = fs.lstatSync(file);
    } catch { return; }
    if (!stat.isFile() || stat.size > 2 * 1024 * 1024 || stat.size > budget) return;
    files.add(rel);
    budget -= stat.size;
    if (/\.bib$/i.test(file)) return;
    const source = fs.readFileSync(file, 'utf8').replace(/(?<!\\)%.*$/gm, '');
    const pattern = /\\(input|include|subfile|bibliography|addbibresource)\s*(?:\[[^\]]*\]\s*)?(?:\{([^{}]+)\}|([^\s{}]+))/g;
    for (const [, command, braced, bare] of source.matchAll(pattern)) {
      const ext = /bib/.test(command) ? '.bib' : '.tex';
      for (let name of (braced || bare).split(',')) {
        name = name.trim().replace(/^"|"$/g, '');
        if (!name || /[\\#$]/.test(name) || path.isAbsolute(name)) continue;
        if (!name.toLowerCase().endsWith(ext)) name += ext;
        const direct = path.resolve(path.dirname(m.root), name);
        visit(fs.existsSync(direct) ? direct : path.resolve(path.dirname(file), name));
      }
    }
  }
  visit(m.root);
  return [...files];
}
module.exports = { manuscriptFiles };
