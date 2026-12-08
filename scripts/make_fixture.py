#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build the original, deterministic Word Watch quick-test book."""
from pathlib import Path
import sys
from zipfile import ZIP_STORED, ZipFile, ZipInfo


def entry(archive, name, content):
    info = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
    info.create_system = 3
    info.external_attr = 0o100644 << 16
    archive.writestr(info, content.encode("utf-8"), compress_type=ZIP_STORED)


ENGLISH = {
    "lang": "en",
    "title": "The Lantern Crossing",
    "id": "urn:wordwatch:lantern-crossing:1",
    "chapters": [
        ("At the lantern shop", [
            "Lantern glass caught the morning light. A second lantern waited by the door.",
            "Watch lantern here. Both appearances above belong to the starting page.",
        ]),
        ("The crossing", [
            "Lantern in hand, the courier paused. Another lantern lit the bridge.",
            "Lanterns gleamed nearby. A self-aware clock can’t speak. He saw the red roof.",
            "A land<em>mark</em> stood beside he中文. A hidden <span style=\"display:none\">lantern</span> sign.",
        ]),
        ("The return", [
            "After dusk, the last lantern marked the gate.",
            "The courier stopped beside a quiet signpost.",
        ]),
    ],
}

FRENCH = {
    "lang": "fr",
    "title": "L’Homme du pont",
    "id": "urn:wordwatch:homme-du-pont:1",
    "chapters": [
        ("La lanterne", [
            "L’homme tenait une lanterne. Un homme attendait près de la porte.",
            "Regardez homme ici. Ces mots sont sur la première page.",
        ]),
        ("Le pont", [
            "L'homme traversa le pont. D’accord, dit l’autre homme.",
            "Les hommes riaient. Aujourd’hui, l'hommage était discret.",
        ]),
        ("Le retour", [
            "Le dernier homme rentra.",
        ]),
    ],
}


def build(path, book=ENGLISH):
    chapters = book["chapters"]
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "w") as archive:
        entry(archive, "mimetype", "application/epub+zip")
        entry(archive, "META-INF/container.xml", """<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="EPUB/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>""")
        manifest, spine, links = [], [], []
        for n, (title, paragraphs) in enumerate(chapters, 1):
            name = f"chapter{n}.xhtml"
            manifest.append(f'<item id="c{n}" href="{name}" media-type="application/xhtml+xml"/>')
            spine.append(f'<itemref idref="c{n}"/>')
            links.append(f'<li><a href="{name}">{title}</a></li>')
            body = "".join(f"<p>{p}</p>" for p in paragraphs)
            entry(archive, f"EPUB/{name}", f"""<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="{book['lang']}">
<head><title>{title}</title></head><body><h1>{title}</h1>{body}</body></html>""")
        entry(archive, "EPUB/nav.xhtml", f"""<html xmlns="http://www.w3.org/1999/xhtml"
xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head>
<body><nav epub:type="toc"><ol>{''.join(links)}</ol></nav></body></html>""")
        entry(archive, "EPUB/book.opf", f"""<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">{book['id']}</dc:identifier>
<dc:title>{book['title']}</dc:title><dc:language>{book['lang']}</dc:language><meta property="dcterms:modified">2025-01-01T00:00:00Z</meta></metadata>
<manifest><item id="nav" properties="nav" href="nav.xhtml" media-type="application/xhtml+xml"/>{''.join(manifest)}</manifest>
<spine>{''.join(spine)}</spine></package>""")


if __name__ == "__main__":
    french = len(sys.argv) > 2 and sys.argv[2] == "fr"
    default = "dist/wordwatch-quick-test-fr.epub" if french else "dist/wordwatch-quick-test.epub"
    build(Path(sys.argv[1] if len(sys.argv) > 1 else default), FRENCH if french else ENGLISH)
