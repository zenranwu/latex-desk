"""Create the sample collection accepted by LaTeX Desk's Import ZIP."""
from io import BytesIO
from pathlib import Path
import sys
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

# Ship only these source files, even after a project has been compiled or edited.
PROJECTS = {
    'Hello LaTeX Desk': ('hello', ['main.tex']),
    'Cavity optics': ('cavity-optics', [
        'main.tex', 'supplement.tex', 'optics.sty', 'figures/response.tex',
    ]),
    'Revision practice': ('revision', ['main.tex', 'chapter.tex']),
}


def archive(entries):
    buffer = BytesIO()
    with ZipFile(buffer, 'w') as output:
        for name, data in entries:
            info = ZipInfo(name)
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            output.writestr(info, data, compress_type=ZIP_DEFLATED)
    return buffer.getvalue()


def collection():
    projects = []
    for name, (folder, files) in PROJECTS.items():
        root = Path(__file__).resolve().parent / folder
        sources = []
        for relative in files:
            path = root / relative
            if path.resolve() != path or not path.is_file():
                raise ValueError(f'Expected a regular source file: {relative}')
            sources.append((relative, path.read_bytes()))
        projects.append((name + '.zip', archive(sources)))
    return archive(projects)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python3 examples/package.py destination.zip')
    payload = collection()
    with Path(sys.argv[1]).open('xb') as output:
        output.write(payload)
