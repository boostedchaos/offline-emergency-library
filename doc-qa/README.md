# Manual Q&A maintenance

This is a separate reader from GPT4All. It uses the drive's existing llama.cpp
server and chat model, with keyword retrieval over downloaded text. No embedding
model, Python runtime, or internet access is needed on the finished drive.

## Why no prebuilt GPT4All collection

GPT4All v3.10.0 stores canonical document paths in `localdocs_v3.db`, under the
configured model folder. Its startup cleanup removes folders and document chunks
when those paths are unavailable. A copied database alone therefore does not
survive a different drive letter or mount point. Collection creation is an
internal Qt API, with no supported indexing command in that release.

Source inspection:
- [database.cpp](https://github.com/nomic-ai/gpt4all/blob/v3.10.0/gpt4all-chat/src/database.cpp):
  `openDatabase`, `handleDocument`, and `cleanDB`.
- [database.h](https://github.com/nomic-ai/gpt4all/blob/v3.10.0/gpt4all-chat/src/database.h):
  `LOCALDOCS_VERSION`.
- [localdocs.cpp](https://github.com/nomic-ai/gpt4all/blob/v3.10.0/gpt4all-chat/src/localdocs.cpp):
  `addFolder`.
- [embllm.cpp](https://github.com/nomic-ai/gpt4all/blob/v3.10.0/gpt4all-chat/src/embllm.cpp):
  the local embedding model is loaded from the application's resources, rather
  than fetched by the indexing function.

The fallback keeps source paths relative and does not edit a user's GPT4All
settings, collections, or chat history. The launcher builds its search index in
the browser on first opening; no manual collection setup is needed.

## Local server access

The launchers start the engine with `--cors-origins localhost`, so the reader only
answers its own page. A page on another local port or a `file://` page is refused. Full
protection (same-origin and Host-header checks) needs llama.cpp b12311 or newer; the
option itself is accepted from b10010. A full re-run of the installer while online
updates the engine. `.github/scripts/check-doc-launchers.sh` asserts the flag.

## Source manifest and updates

`sources.tsv` is shared by both installers. Its tab-separated fields are:
library-relative PDF path, PDF hash algorithm, PDF hash, text URL (or repository
relative `text/...`), text SHA-256, `pages` or `excerpts`, and attribution.
MD5 values for Archive PDFs identify the specific original named by Archive
metadata; they are compatibility checks, not authentication of the publisher.
Text payloads use SHA-256.

On every full or lite installation the helpers rebuild `ready.tsv` from scratch.
A missing PDF, a changed PDF hash, or an invalid text payload is excluded and
listed in `missing.txt`. Never update a hash just to silence a failure: compare
the new edition, source ancestry, extraction, and license first.

For Archive sources, follow the text file's metadata `original` chain back to
the same PDF that the installer downloads. Check both installers: PowerShell
selects the largest PDF, while Bash selects the first matching PDF. If those
choices differ, fix that selection before registering the source.

### Historical Army manuals

FM 4-25.11 uses its PDF text for pages 10–213 when reading order and layout
extraction agree after removing whitespace. Table pages and pages where the
orders differ use search terms only. Front and back matter are skipped.
FM 5-428 follows the same rule for pages 8–314. Its formulas are pictures that no text
extraction contains, so a page with more pictures than figure captions also uses
search terms only.
TM 9-237 and TM 5-295 use only search terms from Archive DjVu XML. The welding
scan misreads a fraction on PDF page 53 and the water scan loses one on page 11.
These are historical editions. Agreement between extractions cannot verify advice.

Each form feed advances one PDF page, even for omitted or blank pages.
A page starting with `#INDEX ` holds alphabetized search terms. When the best
match is one of these pages the reader shows PDF links and skips AI. Otherwise
only passages with readable text are selected.

To rebuild, put these Archive downloads in one directory and run
`python3 doc-qa/build-manual-index.py PATH_TO_INPUTS` with Python 3.9+ and
Poppler pdftotext and pdfimages (reviewed with 26.12.0). Compare the printed SHA-256 hashes
with the manifest. Review any difference before changing a pin.

- [aid.pdf](https://archive.org/download/UsArmyFirstAidManualFm4-25.11/UsArmyFirstAidManual.pdf)
- [concrete.pdf](https://archive.org/download/armyfm5428concreteandmasonry/Army-fm5-428-Concrete-and-Masonry.pdf)
- [weld.xml](https://archive.org/download/TM9-237/TM9-237_djvu.xml)
- [water.xml](https://archive.org/download/TM5-295/TM5-295_djvu.xml)

### Direct medical sources

Direct medical sidecars are extracted from exact official PDFs, with form-feed
separators preserving PDF page numbers. Each starts with one `#SOURCE` line giving
the title and license, so the terms travel with the file; the reader strips that
line before splitting pages. To regenerate, place the reviewed PDFs
in a temporary folder as `usuhs.pdf`, `who-complications.pdf`, and
`who-maternal.pdf`, then run:

```
uv run doc-qa/build-medical-text.py PATH_TO_PDFS
```

This is developer tooling, not an end-user dependency. Inspect extraction
warnings, compare the quoted passages with the actual PDF pages, and update the
manifest's text hashes. A successful exit alone does not prove extraction quality.

FM 21-10 is the exception: `text/fm21-10.txt` is its Archive.org OCR text with
garbled fractions corrected by hand against the PDF pages (including Table 3-1),
because the OCR and the PDF text layer both misread values such as 1 1/4. It stays
in `excerpts` mode and has no form-feed page breaks.

## Attribution and licenses

The Army manuals are US government works (public domain), except two: *FM 3-05.70*
(2002) is distribution-restricted ("U.S. Government agencies and their contractors
only"), and *FM 21-11 First Aid for Soldiers* contains American Heart Association
copyrighted material. Archive OCR text is
derived from the same identified originals and may contain OCR errors.

Medical texts retain the attribution and terms of the original PDF:
- USUHS and Henry M. Jackson Foundation, *A Practical Guide to Prolonged Casualty
  Care* (2025), CC BY-NC-SA 4.0.
- World Health Organization, *Managing complications in pregnancy and
  childbirth: a guide for midwives and doctors*, second edition (2017), and
  *WHO recommendations on maternal health*, second edition (2025),
  CC BY-NC-SA 3.0 IGO.
- Hesperian, *Where There Is No Doctor* and *Where There Is No Dentist*: consult
  the copyright and permissions pages in the downloaded editions.

Sidecars are machine-extracted text, not a new medical edition or a clinical
review. They omit illustrations and layout. Third-party material retains its
original credit and is not relicensed by this project. Read the source PDF's
license and acknowledgements before redistributing modified text.

## Ongoing checks

Run `node --test doc-qa/retrieval.test.mjs` after changing the reader, chunking,
ranking, or bundled source text. The CI lint job runs this offline question set
on PRs and on the existing weekly schedule. It checks general burn care against
eye-burn, sea-survival and contents distractors, word inflections, adjacent
bleeding/water questions, and empty or unmatched queries. It also searches the
bundled USUHS text for its general burns chapter. No inference model is needed.

Retrieval uses shared query/passage normalization, BM25-style term frequency
and length scoring, a concise heading bonus for single-topic queries, and a penalty for repeated
contents-style page references. These are lexical heuristics, not a medical
relevance guarantee. Keep the question set small and add a case when a reported
ranking failure is reproduced. When an edition or OCR payload changes, inspect
the selected passages on the real reader before updating expectations; do not
change expected sources solely to make the test pass. Keep the three-passage
limit and verify both general questions and narrower questions such as eye burns.

The per-OS CI smoke job runs `.github/scripts/check-doc-launchers.sh` on Linux
and macOS and `.github/scripts/check-doc-launchers.ps1` on Windows. These offline
checks execute the shipped launchers against stub engines after moving the
library to a path with spaces. They verify engine discovery and server arguments,
including the relative model and web-root paths. Unix fixtures keep the version
subdirectory found in release archives; Windows fixtures use the flat zip layout.
When llama.cpp changes its archive layout, update the fixtures against the
actual archive and run these checks alongside the real-engine smoke test.
The existing weekly CI schedule reruns them; no separate maintenance job is needed.
Stub checks do not prove inference or native macOS Finder double-click behavior.

Run the offline helper regression when changing the manifest or setup code,
plus the repository's syntax, launcher parity, and per-OS smoke checks.
The scheduled source check must report changed or unavailable text instead of
silently accepting a new payload. Review the direct medical editions when their
publishers update them; their current hashes deliberately reject stale sidecars.
Test source-citing answers and PDF links with the real model after a llama.cpp
or model update. Keyword search is not a substitute for clinical validation.
