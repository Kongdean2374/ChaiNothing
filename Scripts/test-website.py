#!/usr/bin/env python3
"""Offline static-site acceptance. No network, secrets, or generated screenshots."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlsplit, unquote
import re
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1] / "website"
origin = "https://nothing.chaihome.cc"
routes = ["/", "/privacy/", "/terms/", "/support/",
          "/en/", "/en/privacy/", "/en/terms/", "/en/support/"]

class Page(HTMLParser):
    def __init__(self, source):
        super().__init__(convert_charrefs=True)
        self.tags = []
        self.feed(source)
    def handle_starttag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))
    def select(self, tag, **attrs):
        return [a for t, a in self.tags if t == tag and all(a.get(k) == v for k,v in attrs.items())]

def file_for(path):
    path = unquote(path)
    relative = Path(path.lstrip("/"))
    assert ".." not in relative.parts, path
    target = root / relative
    return target / "index.html" if path.endswith("/") else target

def local_target(url, base):
    resolved = urlsplit(urljoin(origin + base, url))
    if resolved.scheme == "mailto":
        return
    if resolved.scheme == "https" and resolved.netloc != "nothing.chaihome.cc":
        return
    assert resolved.scheme == "https" and resolved.netloc == "nothing.chaihome.cc", url
    assert file_for(resolved.path).is_file(), f"Missing local target: {base} -> {url}"

for route in routes:
    source = file_for(route).read_text(encoding="utf-8")
    page = Page(source)
    lang = "en" if route.startswith("/en/") else "zh-Hant"
    zh = route[3:] if lang == "en" else route
    en = "/en" + zh
    assert page.select("html", lang=lang), route
    assert len(page.select("h1")) == 1, route
    assert len(page.select("main")) == 1, route
    assert page.select("meta", name="viewport"), route
    assert page.select("link", rel="canonical", href=origin+route), route
    assert page.select("link", rel="alternate", hreflang="zh-Hant", href=origin+zh), route
    assert page.select("link", rel="alternate", hreflang="en", href=origin+en), route
    assert not any(t in ("script","iframe","form","object","embed") for t,_ in page.tags), route
    for tag, attrs in page.tags:
        assert not any(k.startswith("on") or k=="style" for k in attrs), route
        for key in ("href","src"):
            if key in attrs:
                local_target(attrs[key], route)
    if route in ("/","/en/"):
        assert page.select("section", **{"class":"preview"}), route
        assert "Not yet released." in source if lang=="en" else "尚未正式發行。" in source
    print("Verified", route)

headers = (root/"_headers").read_text(encoding="utf-8")
for expected in ("default-src 'none'", "frame-ancestors 'none'", "X-Content-Type-Options: nosniff"):
    assert expected in headers, expected
sitemap=ET.parse(root/"sitemap.xml")
locs={e.text for e in sitemap.findall(".//{http://www.sitemaps.org/schemas/sitemap/0.9}loc")}
assert locs == {origin+route for route in routes}, "Sitemap mismatch"
assert (root/"404.html").is_file()
assert (root/"robots.txt").is_file()
assert (root/"favicon.svg").is_file()
print("Static website verification passed: 8 routes, language links, local resources, sitemap and security headers")
