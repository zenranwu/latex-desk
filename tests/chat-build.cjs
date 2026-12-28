'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'latex-chat-test.')));
process.env.LATEX_DESK_HOME = path.join(root, 'state');
process.env.HOME = root;
const core = require('../runtime/core.cjs');
const {build,chatPlan} = require('../runtime/build.cjs');

async function run() {
  const folder = path.join(root,'Paper Draft');
  fs.mkdirSync(folder);
  const main = path.join(folder,'main.tex'), included = path.join(folder,'chapter.tex');
  fs.writeFileSync(main,'\\documentclass{article}\n\\begin{document}\n\\input{chapter}\n\\end{document}\n');
  fs.writeFileSync(included, 'First light.');
  fs.writeFileSync(path.join(folder,'.latexmkrc'), 'die "Project recipe should never run in chat";\n');
  const info = core.inspect(main);
  const m = core.setup(info,main,'isolated',path.dirname(__dirname),true);
  const p = chatPlan(m);
  assert.equal(p.steps.length,1);
  assert.ok(p.steps[0].args.includes('-no-shell-escape') && p.steps[0].args.includes('-norc'));
  const compile = () => build(m.manifestFile,undefined,undefined,{assistant:true});
  const result = await compile();
  if (result.state !== 'success') console.error(fs.readFileSync(path.join(m.session,'build.log'),'utf8').slice(-1800));
  assert.equal(result.state, 'success');
  const first = fs.readFileSync(m.preview);
  fs.writeFileSync(included, '\\notacommandhere');
  assert.equal((await compile()).state, 'failed');
  assert.deepEqual(fs.readFileSync(m.preview),first);
  fs.writeFileSync(included, 'Another sunrise.');
  assert.equal((await compile()).state,'success');
  assert.notDeepEqual(fs.readFileSync(m.preview),first);
  const latest = fs.readFileSync(m.preview);
  // TeX can exit normally without shipping out any pages.
  fs.writeFileSync(main,'\\documentclass{article}\n\\begin{document}\\end{document}\n');
  assert.equal((await compile()).state,'failed');
  assert.deepEqual(fs.readFileSync(m.preview),latest);
  console.log('Chat compile, project recipe isolation, failure, last PDF and retry passed');
}
run().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>fs.rmSync(root,{recursive:true,force:true}));
