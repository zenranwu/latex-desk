"""Check local HTML fragments, including the SVG sprite on the landing page."""
from html.parser import HTMLParser
from pathlib import Path


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.targets = {}
        self.references = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            name = attrs["id"]
            assert name not in self.targets, f"duplicate #{name} on <{self.targets[name]}> and <{tag}>"
            self.targets[name] = tag
        href = attrs.get("href", "")
        if tag in ("a", "use") and href.startswith("#"):
            self.references.append((tag, href[1:]))

    def check(self):
        for tag, name in self.references:
            assert name in self.targets, f"missing target #{name} for <{tag}>"
            target = self.targets[name]
            assert (tag == "use") == (target == "symbol"), f"<{tag}> points to <{target} id='{name}'>"


docs = Path(__file__).resolve().parents[1] / "docs"
for filename in ("index.html", "USER_GUIDE.html", "guide-en.html"):
    page = Page()
    print(f"Checking anchors in {filename}", flush=True)
    page.feed((docs / filename).read_text(encoding="utf-8"))
    page.close()
    page.check()
