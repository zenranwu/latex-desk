#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-archive.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  -import-objc-header native/Archive.h native/ProjectArchive.swift tests/ArchiveProbe.swift -larchive -o "$root/probe"
python3 - "$root" <<'PY'
import io, stat, struct, sys, warnings, zipfile
from pathlib import Path
root = Path(sys.argv[1])
warnings.filterwarnings("ignore", category=UserWarning, module="zipfile")
def archive(items):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w', zipfile.ZIP_DEFLATED) as z:
        for name, content in items: z.writestr(name, content)
    return buf.getvalue()
def put(name, rows):
    (root/(name + ".zip")).write_bytes(archive(rows))
article = [('main.tex', 'Hello'), ('parts/', ''), ('parts/标题 a.tex', '世界'), ('.latexmkrc', 'die "do not execute";')]
put('文章 Draft', article + [('files/notes.zip', b'opaque'), ('fig.bin', bytes(range(256)) * 1024)])
put('Wrapper', [('My Paper/'+n, data) for n,data in article] + [('__MACOSX/stuff','ignore'),('.DS_Store','x')])
put('Collection', [('group/Test.zip', archive(article)), ('B/研究.zip',archive([('wrap/main.tex','Test')])), ('Test.zip',archive(article))])
bad = archive([('../outside.tex', 'bad')])
put('Bad batch', [('First.zip',archive(article)), ('Second.zip',bad)])
put('Too nested', [('First.zip',archive([('Second.zip',archive(article))]))])
put('Missing source', [('paper.pdf','x')])
put('Too many projects', [(str(i)+'.zip',b'x') for i in range(201)])
put('Too many entries', [(str(i)+'.tex', 'x') for i in range(20001)])
put('Traversal', article + [('../outside.tex','bad')])
put('Absolute', article + [(str(root/'bad.tex'),'bad')])
put('Windows', article + [('C:\\temp\\bad.tex','bad')])
put('Backslash', article + [('..\\bad.tex','bad')])
put('Conflict', article + [('parts','bad')])
put('Duplicate', article + [('main.tex','other')])
put('Case collision', article + [('MAIN.TEX','bad')])
put('Deep', article + [('x/'*40+'main.tex','x')])
for name, entries, field, value, fmt in [
    ('Huge entry', 1, 24, 256*1024*1024+1, '<I'),
    ('Total size', 5, 24, 256*1024*1024, '<I'),
    ('Encrypted', 1, 8, 1, '<H')
]:
    raw = bytearray(archive([(str(i)+'.tex','x') for i in range(entries)]))
    at = -1
    for _ in range(entries):
        at = raw.index(b'PK\x01\x02', at+1)
        struct.pack_into(fmt, raw, at+field, value)
    (root/(name+'.zip')).write_bytes(raw)
for title, mode in [('Link',stat.S_IFLNK), ('Pipe',stat.S_IFIFO)]:
    info=zipfile.ZipInfo('main.tex')
    info.create_system=3
    info.external_attr=(mode|0o777)<<16
    put(title, [(info,'../../outside')])
damaged = bytearray(archive(article))
damaged[30+len('main.tex')+1] ^= 0x55
(root/'Damaged.zip').write_bytes(damaged)
(root/'Invalid.zip').write_bytes(b'not a zip')
with (root/'Oversize.zip').open('wb') as f: f.truncate(256*1024*1024+1)
PY
mkdir "$root/我的项目"
printf 'Mac ZIP\n' > "$root/我的项目/论文 1.tex"
(cd "$root" && /usr/bin/zip -qr "InfoZIP.zip" "我的项目")
/usr/bin/ditto -c -k --keepParent "$root/我的项目" "$root/Finder.zip"
LC_ALL=C "$root/probe" "$root"
