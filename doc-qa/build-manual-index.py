"""Rebuild the reviewed Army manual sidecars. See README.md for the exact inputs."""
from collections import Counter
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

inputs = Path(sys.argv[1])
out = Path(__file__).parent / "text"


def checked(name, digest):
    path = inputs / name
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f"Review changed input before rebuilding: {name}")
    return path


def index(text):
    terms = set(re.findall(r"[a-z]{3,}", text.lower()))
    terms -= {"digitized", "google", "university", "california", "original"}
    return "#INDEX " + " ".join(sorted(terms)) if terms else ""


def save(name, title, pages, count):
    if len(pages) != count:
        raise ValueError(f"Unexpected page count for {name}")
    data = "#SOURCE " + title + "\n" + "\f".join(pages) + "\n"
    path = out / name
    path.write_bytes(data.encode("utf-8"))
    print(name, hashlib.sha256(path.read_bytes()).hexdigest())


def readable(name, output, digest, title, count, body_pages, formulas=False):
    pdf = checked(name + ".pdf", digest)

    def extract(*options):
        data = subprocess.check_output(["pdftotext", "-enc", "UTF-8", *options, pdf, "-"])
        pages = data.decode().removesuffix("\f").split("\f")
        if len(pages) != count:
            raise ValueError(f"Unexpected page count for {name}")
        return pages

    images = Counter()
    if formulas:  # Formulas in this PDF are pictures, so its text silently omits them.
        rows = subprocess.check_output(["pdfimages", "-list", pdf], text=True).splitlines()[2:]
        images.update(int(row.split()[0]) for row in rows)

    pages = []
    for number, (text, layout) in enumerate(zip(extract(), extract("-layout")), 1):
        if number not in body_pages:  # Skip front matter, glossary, references and index.
            pages.append("")
            continue
        body = text.split("\n", 1)[1].replace("\x90", "").strip()
        body = re.sub(r"\n(?:[1-9A-C]-\d+)$", "", body).strip()
        if formulas:
            body = re.sub(r"(?<=\d)o\b", "\N{DEGREE SIGN}", body)  # Raised "o" used as a degree sign.
        captions = len(re.findall(r"(?m)^Figure \w+-\d+", body))
        if (re.search(r"(?m)^Table \w+-\d+", body) or images[number] > captions
                or "".join(text.split()) != "".join(layout.split())):
            pages.append(index(body))
        else:
            pages.append("\n".join(line.rstrip() for line in body.splitlines()))
    save(output, title, pages, count)


def scan(name, title, digest, count):
    xml = checked(name + ".xml", digest)
    pages = [index(" ".join(word.text or "" for word in page.iter("WORD")))
             for page in ET.parse(xml).iter("OBJECT")]
    save(title.split()[0].lower() + ".txt", title, pages, count)


readable("aid", "fm4-25-11.txt", "95fb01c941cdb385c152d045081ae011b59805931524e03192e953dc4e57af2f",
         "First Aid, FM 4-25.11, December 2002, Change 1 (2004), US military, public domain",
         227, range(10, 214))
readable("concrete", "fm5-428.txt", "353c26b505caeb4feb13dd04c70fa2c14ce960c733fd4336bb739f5f1ea93404",
         "Concrete and Masonry, FM 5-428, June 1998, US Army, public domain",
         323, range(8, 315), formulas=True)
scan("weld", "TM9-237 Welding Theory and Application (1967), US Army, public domain",
     "d17a5ddd8b7dc0a7e810e5fdbcf306e864b7acd8111433ed1e645653338e1553", 299)
scan("water", "TM5-295 Water Supply and Water Purification (1942), US War Department, public domain",
     "cf8b3d9eefdd2873dfe5a8abf6660ea9a09c691d87023991da5af5aa707e0dc1", 342)
