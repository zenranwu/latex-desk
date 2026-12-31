'use strict';

const $ = selector => document.querySelector(selector);
const $$ = selector => Array.from(document.querySelectorAll(selector));
let english = new URL(location.href).searchParams.get('lang') === 'en';
const local = (zh, en) => english ? en : zh;
const guide = topic => local('USER_GUIDE.html', 'guide-en.html') + '#' + topic;
const screens = {
  writing: ['editor', '停笔约一秒自动保存，按 ⌘S 编译。双击 PDF 文字定位源码。点图号跳转后，按 ⌘[ 返回原处，按 ⌘] 前进。',
    'Pause to autosave. Press ⌘S to compile. Double-click PDF text to find its source. After following a link, press ⌘[ to go back or ⌘] to go forward.'],
  library: ['library', '从 Library root 进入文件夹，或点 All projects 平铺项目库里的全部稿件。',
    'Browse folders in Library root or choose All projects for a flat list of manuscripts.'],
  'writing-split': ['chat', 'PDF 在上，对话在下。拖动分隔线，给正在看的内容多留一点空间。',
    'Read the PDF above the conversation. Drag the divider to make more room for either pane.'],
  history: ['history', '点右边的一个版本，在左边查看相对上个版本的增删。',
    'Choose a version on the right to see exactly what changed since the previous one.']
};
function choose(attribute, button, image) {
  const name = button.dataset[attribute];
  $$('[data-' + attribute + ']').forEach(b => b.setAttribute('aria-pressed', b === button));
  const src = 'images/' + name + '.png';
  if (image.getAttribute('src') !== src) image.src = src;
  image.alt = button.textContent.trim();
}
function showScreen(button) {
  const [section, zh, en] = screens[button.dataset.view];
  choose('view', button, $('.screen img'));
  $('#caption').textContent = local(zh, en);
  const link = $('.showcase [data-guide]');
  link.dataset.guide = section;
  link.href = guide(section);
}
$$('[data-view]').forEach(b => b.onclick = () => showScreen(b));
$$('[data-library]').forEach(b => b.onclick = () => choose('library', b, $('.crop img')));

const topics = [
  ['start','打开或导入第一篇稿件','Open or import your first manuscript','安装 macos node mactex zip install'],
  ['organize','移动项目和重命名文件夹','Move projects and rename folders','library root 拖动 目录 文件夹 管理 项目库'],
  ['build','编译、查看 PDF 和定位源码','Compile, preview and sync PDFs','编译 同步 synctex latexmk'],
  ['history','比较和恢复历史版本','Compare and restore versions','历史 备份 恢复 diff'],
  ['chat','用 AI 润色、翻译和审阅全文','Polish, translate and review a project','写作 语音 听写 选区 精简 改写 增删 ai review dictation shorten changes selection custom'],
  ['models','连接 Codex 或配置 API','Connect Codex or set up an API','ai openai 模型 自定义 custom 多智能体'],
  ['library','浏览项目库、收藏和最近打开','Browse the library and favorites','recent home all projects 首页'],
  ['files','管理正文、补充材料和项目文件','Manage project files and supplements','图片 正文 bibliography bibtex 图表'],
  ['editor','编辑源码、自动保存和 PDF 跳转','Edit source, autosave and follow PDF links','写作 查找 替换 交叉引用 返回 后退 前进 超链接 search replace cross-reference back forward ⌘[ ⌘]'],
  ['mcp','通过 MCP 连接外部助手','Access manuscripts through MCP','codex 授权'],
  ['shortcuts','查找键盘快捷键','Find keyboard shortcuts','按键 mac'],
  ['trouble','排查编译错误和连接问题','Troubleshoot builds and connections','排错 error debug 故障']
];
function search() {
  const query = $('#query').value.toLowerCase().trim();
  const matches = query ? topics.filter(row => row.join(' ').toLowerCase().includes(query)) : topics.slice(0, 6);
  const list = $('#topics');
  list.replaceChildren();
  for (const [section, zh, en] of matches) {
    const a = document.createElement('a');
    a.href = guide(section);
    a.textContent = local(zh, en);
    a.append($('.secondary svg').cloneNode(true));
    list.append(a);
  }
  if (!matches.length) list.textContent = local('没有匹配的章节，试试其他关键词。', 'No topics found. Try another keyword.');
}
$('#query').oninput = search;
$('#query').onkeydown = e => { if (e.key === 'Enter') $('#topics a')?.click(); };

const translations = $$('[data-en]').map(el => [el, el.textContent]);
function setLanguage(en) {
  english = en;
  document.documentElement.lang = local('zh-CN', 'en');
  document.title = 'LaTeX Desk · ' + local('Mac 上的 LaTeX 写作工具', 'A LaTeX editor for Mac');
  translations.forEach(([el, zh]) => el.textContent = local(zh, el.dataset.en));
  $('#zh').setAttribute('aria-pressed', !en);
  $('#en').setAttribute('aria-pressed', en);
  $('#query').placeholder = local('搜索手册，例如「导入」「编译」「MCP」', 'Search for import, build, MCP…');
  $$('[data-guide]').forEach(a => a.href = guide(a.dataset.guide));
  showScreen($('[data-view][aria-pressed="true"]'));
  $$('.zoomable').forEach(b => b.setAttribute('aria-label', local('放大截图', 'Enlarge screenshot')));
  $('#lightbox button').setAttribute('aria-label', local('关闭', 'Close'));
  search();
}
for (const lang of ['zh', 'en']) {
  $('#' + lang).onclick = () => {
    setLanguage(lang === 'en');
    const url = new URL(location.href);
    url.searchParams.set('lang', lang);
    if (url.protocol !== 'file:') history.replaceState(null, '', url);
  };
}
setLanguage(english);
function menu(open) {
  $('.menu').setAttribute('aria-expanded', open);
  $('#links').classList.toggle('open', open);
}
$('.menu').onclick = () => menu(!$('#links').classList.contains('open'));
document.addEventListener('click', e => { if (!e.target.closest('.menu')) menu(false); });
document.addEventListener('keydown', e => { if (e.key === 'Escape') menu(false); });

const box = $('#lightbox');
$$('.zoomable').forEach(button => button.onclick = () => {
  const preview = button.querySelector('img');
  const target = box.querySelector('img');
  target.src = preview.src;
  target.alt = preview.alt;
  if (box.showModal) {
    box.showModal();
    box.scrollTo(0, 0);
  } else window.open(preview.src, '_blank', 'noopener');
});
box.onclick = () => box.close();

function svg(parent, name, attributes, label) {
  const el = document.createElementNS('http://www.w3.org/2000/svg', name);
  Object.entries(attributes).forEach(([key, value]) => el.setAttribute(key, value));
  if (label) el.textContent = label;
  parent.append(el);
}
// Lines converge behind the editor, leaving the title clear.
for (let i = 0; i <= 30; i++) {
  const t = i / 30;
  const d = 'M-4 ' + (140+220*t) + ' C220 ' + (180-180*t) + ' 260 ' + (535-110*t) +
    ' 760 490 S1260 ' + (105+540*t) + ' 1604 ' + (340-230*t);
  svg($('#waves'), 'path', {d, stroke:'url(#spectrum)', 'stroke-width':1.25, opacity:0.14+0.15*t});
}

// The optics example uses the same Lorentzian as figures/response.tex.
const axis = $('#axis');
for (const y of [0, 0.5, 1]) {
  const pos = 160 - 140*y;
  svg(axis, 'line', {x1:52,x2:486,y1:pos,y2:pos});
  svg(axis, 'text', {x:43,y:pos+4,'text-anchor':'end'}, String(y));
}
for (const x of [-4,-2,0,2,4]) {
  const pos = 269 + 43.4*x;
  svg(axis, 'line', {x1:pos,x2:pos,y1:20,y2:160});
  svg(axis, 'text', {x:pos,y:178,'text-anchor':'middle'}, String(x));
}
svg(axis, 'text', {x:269,y:201,'text-anchor':'middle'}, 'Detuning (MHz)');
svg(axis, 'text', {transform:'translate(14 90) rotate(-90)','text-anchor':'middle'}, 'Transmission');
function curve(shift) {
  return Array.from({length:301}, (_,i) => {
    const x = i/30-5;
    const y = 1/(1+((x+shift)/0.72)**2);
    return (i ? 'L' : 'M') + (269+43.4*x).toFixed(2) + ',' + (160-140*y).toFixed(2);
  }).join(' ');
}
$('#reference').setAttribute('d', curve(0));
const shift = $('#shift');
function plot() {
  const value = shift.valueAsNumber.toFixed(1);
  $('#value').value = value;
  $('#mhz').value = value + ' MHz';
  const path = curve(Number(value));
  $('#tuned').setAttribute('d', path);
  $('#area').setAttribute('d', path + ' L486,160 L52,160 Z');
}
shift.oninput = plot;
$('#reset').onclick = () => { shift.value = shift.defaultValue; plot(); };
plot();
