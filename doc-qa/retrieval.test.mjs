import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { sourcePassages, selectPassages } from "./retrieval.mjs";

const source = (pdf, text, mode = "pages") => sourcePassages({ pdf, text, mode });
// Small retrieval fixtures, not medical advice. Order deliberately puts distractors first.
const corpus = [
  ...source("contents.pdf", "CONTENTS\nTreat for shock 2-44\nBurn injuries 3-12\nFirst aid for burns 3-13\nControl bleeding 4-10\nPurify water 6-3"),
  ...source("eyes.pdf", "Chemical burns of the eyes require special care. Burns of the eyes differ from general skin burns. Treat the eye burn."),
  ...source("sea.pdf", "Sunburn and sea survival. Do not treat dehydration this way. The sun can burn skin. Sharks live in the sea."),
  ...source("general.pdf", "#SOURCE Fixture attribution\nBurns\nGeneral skin burn care starts by stopping the burning process. Assess the burned area.\fControl Bleeding\nUse direct pressure to control bleeding from wounds.\fPurify Water\nBoiling is one method to purify drinking water.")
];

test("historical manuals keep PDF page numbers and isolate unreliable scans", () => {
  for (const [name, count, page] of [["fm4-25-11", 227, 117], ["tm9-237", 299, 53], ["tm5-295", 342, 11], ["fm5-428", 323, 69]]) {
    const text = readFileSync(new URL(`./text/${name}.txt`, import.meta.url), "utf8");
    assert.equal(text.split("\f").length, count);
    const passages = source(name, text);
    assert.ok(passages.find(p => p.page === page)?.indexOnly);
    if (name === "fm4-25-11") {
      assert.ok(passages.some(p => p.page === 70 && !p.indexOnly && p.text.includes("Never look directly at the beam source")));
    } else if (name === "fm5-428") {
      assert.ok(passages.some(p => p.page === 9 && !p.indexOnly && p.text.includes("more than 1/4 inch")));
    } else {
      assert.ok(passages.every(p => p.indexOnly));
    }
  }
});

test("PDF-only matches stay separate from answer text in either ranking order", () => {
  const pages = source("fixture.pdf", "#INDEX valve relief\f\f#INDEX valve repair\fRepair the pump.");
  const links = selectPassages(pages, "valve relief repair");
  assert.deepEqual(links.map(p => p.page), [1, 3]);
  assert.ok(links.every(p => p.indexOnly && !p.text.includes("valve")));
  assert.deepEqual(selectPassages(pages, "pump repair").map(p => p.page), [4]);
});

for (const query of ["How do I treat a burn?", "burns", "burned", "burning"]) {
  test(`issue 160: general burn care ranks before contents and eye burns: ${query}`, () => {
    const selected = selectPassages(corpus, query);
    assert.equal(selected[0].pdf, "general.pdf");
    assert.equal(selected[0].page, 1);
    assert.equal(selected.length, 3);
    assert.notEqual(selected[0].pdf, "contents.pdf");
  });
}
for (const [query, pdf, page] of [
  ["How do I control bleeding?", "general.pdf", 2],
  ["How do I purify water?", "general.pdf", 3],
  ["chemical burns eyes", "eyes.pdf", 1]
]) {
  test(`adjacent question retains its source: ${query}`, () => {
    const selected = selectPassages(corpus, query);
    assert.equal(selected[0].pdf, pdf);
    assert.equal(selected[0].page, page);
  });
}
for (const query of ["", "how do I", "zzzqxv"]) {
  test(`empty or unmatched question retrieves nothing: ${JSON.stringify(query)}`, () => {
    assert.deepEqual(selectPassages(corpus, query), []);
  });
}
test("overlapping duplicate chunks do not consume the source budget", () => {
  const passages = source("excerpt.pdf", "Burns\n" + "General burn care. ".repeat(70), "excerpts");
  const selected = selectPassages(passages, "burn");
  assert.equal(selected.length, 1);
  assert.equal(selected[0].page, 0);
});
test("issue 160: bundled manual retrieves its general burns chapter", () => {
  const text = readFileSync(new URL("./text/usuhs.txt", import.meta.url), "utf8");
  const passages = [...corpus, ...source("usuhs.pdf", text)];
  const selected = selectPassages(passages, "How do I treat a burn?");
  assert.ok(selected.some(p => p.pdf === "usuhs.pdf" && p.page === 231));
});
test("multi-term questions prefer specific instructions over an introductory heading", () => {
  const passages = [
    ...source("intro.pdf", "CONTROL BLEEDING\nYou must control bleeding immediately in a survival situation. External bleeding falls into classifications according to its source. Arteries carry blood away from the heart. Veins return blood to the heart. Capillaries connect arteries and veins. A casualty can lose a large volume of blood in a short period when a major artery is damaged."),
    ...source("procedure.pdf", "Direct Pressure\nControl external bleeding with direct pressure over the wound. Keep pressure firm to control bleeding. If bleeding continues, maintain pressure.")
  ];
  assert.equal(selectPassages(passages, "How do I control bleeding?")[0].pdf, "procedure.pdf");
});
test("issue 332: bundled FM 21-10 text has readable fractions and the hourly water limit", () => {
  const text = readFileSync(new URL("./text/fm21-10.txt", import.meta.url), "utf8");
  const flat = text.replace(/\s+/g, " ");
  for (const phrase of [
    "drink from 1/2 to 1 1/4 quarts of water per hour",
    "DO NOT EXCEED 1 1/4 QUARTS PER HOUR",
    "will vary ± 1/4 quart/hour",
    "Hourly fluid intake should not exceed 1 1/4 quarts"
  ]) assert.ok(flat.includes(phrase), `missing corrected passage: ${phrase}`);
  // Table 3-1, heat categories 1 and 2, easy work water intake (qt/hr); OCR had 'h and y2.
  assert.ok(text.includes("78-81 .9 \n\nNL \n\n1/2 \n\nNL \n\n3/4 \n\n40/20 \n\n3/4 \n"));
  assert.ok(text.includes("82-84.9 \n\nNL \n\n1/2 \n\n50/10 \n\n3/4 \n\n30/30 \n\n1 \n"));
  for (const garbled of ["from lh to", "1 lU", "± 'U", "VU quarts", "11/4"])
    assert.ok(!flat.includes(garbled), `garbled fraction remains: ${garbled}`);
  assert.doesNotMatch(text, /\n'h \n|\ny2 \n/);
});
test("issue 332: FM 21-10 row points to the bundled text and hash", () => {
  const row = readFileSync(new URL("./sources.tsv", import.meta.url), "utf8")
    .split("\n").find(line => line.startsWith("Manuals/ArmyFieldManuals/FM 21-10 Field Hygiene and Sanitation.pdf\t"));
  assert.ok(row, "FM 21-10 row missing from sources.tsv");
  const [, , , url, hash] = row.split("\t");
  assert.equal(url, "text/fm21-10.txt");
  const bytes = readFileSync(new URL(`./${url}`, import.meta.url));
  assert.equal(createHash("sha256").update(bytes).digest("hex"), hash);
});
