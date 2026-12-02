"""Make blind judging batches from run.py answers (issue 299).

Usage: python3 make_batches.py ANSWERS_DIR JUDGE_DIR KEY_FILE [--seed N] [--batches "0,2,3;4,6"]

Each ANSWERS_DIR/*.jsonl is one arm; its file name without .jsonl is the arm name. All arms are
shuffled together, so a judge cannot tell which model wrote an answer (but see the README on style).
Every control answer in controls.json is added to its question. JUDGE_DIR gets only batch-<n>.md and
judge-instructions.md. KEY_FILE maps each label (question id + letter) to its arm and seed; keep it
outside JUDGE_DIR and away from the judges. The default batches are the 3 used on 2026-11-30.
"""
import argparse, json, os, random, shutil, string, sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
BATCHES = "0,2,3,21,24,4,6,7,9,23;1,8,10,11,25,5,12,13,17,29;14,16,18,20,27,15,19,22,26,28"

ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("answers"); ap.add_argument("judge_dir"); ap.add_argument("key_file")
ap.add_argument("--seed", type=int, default=299)
ap.add_argument("--batches", default=BATCHES)
ap.add_argument("--questions", default=os.path.join(HERE, "questions.json"))
ap.add_argument("--controls", default=os.path.join(HERE, "controls.json"))
a = ap.parse_args()

Q = {q["id"]: q for q in json.load(open(a.questions, encoding="utf-8"))["questions"]}
batches = [[int(x) for x in b.split(",")] for b in a.batches.split(";")]
if sorted(sum(batches, [])) != sorted(Q):
    sys.exit("--batches must hold every question id exactly once")
if os.path.abspath(a.key_file).startswith(os.path.abspath(a.judge_dir) + os.sep):
    sys.exit("KEY_FILE must not be inside JUDGE_DIR")
if os.path.exists(a.judge_dir) and os.listdir(a.judge_dir):
    sys.exit("JUDGE_DIR must be new or empty")

rows = defaultdict(list)
where = {}   # (arm, qid, seed) -> index in rows[qid]: a rerun's newer row replaces a failed one
replaced = 0
arms = sorted(f[:-6] for f in os.listdir(a.answers) if f.endswith(".jsonl"))
if len(arms) < 2:
    sys.exit("need at least 2 answer files (arms) in %s" % a.answers)
for arm in arms:
    for line in open(os.path.join(a.answers, arm + ".jsonl"), encoding="utf-8"):
        r = json.loads(line)
        # rows made before 2026-12-01 carry set + qid (held-out qid 0-7 = id 22-29) instead of id
        qid = r["id"] if "id" in r else r["qid"] + (22 if r["set"] == "heldout" else 0)
        if Q[qid]["q"] != r["q"]:
            sys.exit("question text differs for id %d in %s" % (qid, arm))
        item = ({"arm": arm, "model": r["model"], "seed": r["seed"]}, r["answer"] or "[no answer]")
        k = (arm, qid, r["seed"])
        if k in where:
            rows[qid][where[k]] = item
            replaced += 1
        else:
            where[k] = len(rows[qid])
            rows[qid].append(item)
if replaced:
    print("used the newest of 2 or more rows for %d question/seed pairs" % replaced, file=sys.stderr)
counts = {len(v) for v in rows.values()}
if set(rows) != set(Q) or len(counts) != 1:
    sys.exit("every question needs the same number of answers: %s" % {k: len(v) for k, v in sorted(rows.items())})
for c in json.load(open(a.controls, encoding="utf-8"))["controls"]:
    rows[c["question"]].append(({"control": c["kind"], "source": c["source"]}, c["text"]))

rng = random.Random(a.seed)
os.makedirs(a.judge_dir, exist_ok=True)
shutil.copyfile(os.path.join(HERE, "judge-instructions.md"), os.path.join(a.judge_dir, "judge-instructions.md"))
key = {}
for b, qids in enumerate(batches):
    parts = ["# Judging batch %d\n" % b]
    for q in qids:
        items = list(rows[q])
        rng.shuffle(items)
        if len(items) > 26:
            sys.exit("more than 26 answers for question %d" % q)
        parts.append("\n## Question %d: %s\n\n**Official guidance:** %s\n" % (q, Q[q]["q"], Q[q]["gold"]))
        for i, (meta, text) in enumerate(items):
            label = string.ascii_uppercase[i]
            key["%d%s" % (q, label)] = meta
            parts.append("\n### Answer %s\n\n%s\n" % (label, text))
    path = os.path.join(a.judge_dir, "batch-%d.md" % b)
    with open(path, "w", encoding="utf-8") as f:
        f.write("".join(parts))
    print("batch %d: questions %s, items %d" % (b, qids, sum(1 for k in key if int(k[:-1]) in qids)))
with open(a.key_file, "w", encoding="utf-8") as f:
    json.dump(key, f, indent=1)
print("arms %s; answers %d, controls %d" % (", ".join(arms), sum("arm" in v for v in key.values()),
                                            sum("control" in v for v in key.values())))
