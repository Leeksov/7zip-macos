"""Offline checks for project navigation, release links and screenshot assets."""
import re
from pathlib import Path
from urllib.parse import unquote, urlsplit
from xml.etree import ElementTree

root = Path(__file__).resolve().parents[1]
pages = [root / "README.md", root / "CONTRIBUTING.md", *sorted((root / "docs").glob("*.md"))]
link_pattern = re.compile(r'\]\(([^)]+)\)|(?:href|src|srcset)="([^"]+)"')
checked = 0


def slug(value):
    return re.sub(r"[^\w -]", "", value.lower()).replace(" ", "-")


def check_link(page, target):
    ref = urlsplit(target)
    if ref.scheme:
        assert ref.scheme == "https", target
        return
    path = (page.parent / unquote(ref.path)).resolve() if ref.path else page
    assert path.is_relative_to(root) and path.exists(), (page, target)
    if ref.fragment:
        titles = re.findall(r"^#+ (.+)$", path.read_text(), re.M)
        assert unquote(ref.fragment) in {slug(title) for title in titles}, (page, target)
    # Check case on case-insensitive macOS volumes, too.
    while path != root:
        assert path.name in {p.name for p in path.parent.iterdir()}, target
        path = path.parent


texts = [page.read_text(encoding="utf-8") for page in pages]
for page, text in zip(pages, texts):
    assert text.count("<details>") == text.count("</details>"), page
    for match in link_pattern.finditer(text):
        check_link(page, match[1] or match[2])
        checked += 1
    for tag in re.findall(r"<img [^>]+>", text):
        assert re.search(r'alt="[^"]+"', tag), (page, tag)

for image in (root / "docs/images").glob("*.png"):
    assert any(image.name in text for text in texts), image
    assert image.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"), image

for svg in (root / "docs/artwork").glob("*.svg"):
    ElementTree.parse(svg)

for suffix in ("dmg", "zip"):
    assert f"/releases/latest/download/7-Zip-macOS.{suffix}" in texts[0]
print(f"PASS {len(pages)} pages, {checked} link and image references, PNG and SVG assets")
