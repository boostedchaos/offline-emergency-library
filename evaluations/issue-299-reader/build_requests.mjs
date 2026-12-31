// Builds the exact requests the manual reader sends, one per question.
// Usage: node build_requests.mjs <Manual-QA folder> <questions.tsv> <out requests.jsonl> [code folder]
// <Manual-QA folder> is a finished drive's AI-Offline/Manual-QA (it holds ready.tsv and text/).
// [code folder] holds retrieval.mjs and reader.mjs to test; default: the Manual-QA folder itself.
import { readFileSync, writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
const [H, Q, OUT, CODE = H] = process.argv.slice(2);
if (!OUT) throw new Error("usage: node build_requests.mjs <Manual-QA folder> <questions.tsv> <out.jsonl> [code folder]");
const { sourcePassages, selectPassages } = await import(pathToFileURL(`${CODE}/retrieval.mjs`));
const reader = readFileSync(`${CODE}/reader.mjs`, "utf8");
const sys = reader.match(/role: "system", content: ("(?:[^"\\]|\\.)*")/);
if (!sys) throw new Error("system text not found in reader.mjs");
const system = JSON.parse(sys[1]);
if (!/max_tokens: 384/.test(reader) || !/temperature: 0,/.test(reader)) throw new Error("reader params changed");
const passages = [];
const rows = readFileSync(`${H}/ready.tsv`, "utf8").trim().split("\n");
for (const row of rows) {
  const [pdf, file, mode] = row.split("\t");
  passages.push(...sourcePassages({ pdf, text: readFileSync(`${H}/${file}`, "utf8"), mode }));
}
const out = [];
for (const line of readFileSync(Q, "utf8").trim().split("\n").slice(1)) {
  const [id, set, q] = line.split("\t");
  const selected = selectPassages(passages, q.trim());
  const body = selected.length && !selected[0].indexOnly ? {
    temperature: 0, max_tokens: 384, stream: false,
    messages: [
      { role: "system", content: system },
      { role: "user", content: selected.map((p, i) => `[${i + 1}] ${p.text}`).join("\n\n") + "\n\nQuestion: " + q.trim() }
    ]
  } : null;
  out.push({ id, set, question: q, n: selected.length, sources: selected.map(p => `${p.pdf.split("/").pop()} p${p.page}`), body });
  console.log(id, selected.length, selected.map(p => `${p.pdf.split("/").pop().slice(0, 32)} p${p.page}`).join(" | "));
}
writeFileSync(OUT, out.map(o => JSON.stringify(o)).join("\n") + "\n");
console.log("sources", rows.length, "passages", passages.length, "requests", out.filter(o => o.body).length, "of", out.length);
