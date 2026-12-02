"""Ask each chat model every question, the way OEL's chat launchers run it (issue 299).

The launcher call is `llama-cli -m <model> -c 4096`: no system prompt, default sampler.
This script adds only -st (one turn, then exit), -p <question> (the first user message),
-s <seed> (repeatable) and -n 2048 (answer cap). Python 3.9+, standard library only.
It downloads nothing and uses no network.

Usage:
  python3 run.py --engine <path to llama-cli> --out <new or partial output folder> MODEL.gguf [MODEL.gguf ...]
Options: --seeds 1,2,3   --only 0,11 (question ids, for a pilot)   --limit-hours 6

One JSON line per answer goes to <out>/<model file name without .gguf>.jsonl. A rerun with the same
--out keeps finished rows and fills in the rest; a row with parse_ok false (a timeout or crash) is
asked again, and make_batches.py uses the newest row for each question and seed. The script writes its own pid to <out>/run.pid;
`kill "$(cat <out>/run.pid)"` stops it and its llama-cli child (exit 143).
"""
import argparse, hashlib, json, os, re, signal, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
PER_ANSWER_SECS = 300
CAP = 2048
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
CHILD = None


def parse(stdout, question):
    """The answer is between the '> <question>' line and the '[ Prompt: ... ]' speed line."""
    lines = ANSI.sub("", stdout).split("\n")
    start = next((i for i, l in enumerate(lines) if l.startswith("> ")), None)
    end = next((i for i, l in enumerate(lines) if l.startswith("[ Prompt:")), None)
    if start is None or end is None or end < start or lines[start][2:].strip() != question.strip():
        return None, None
    m = re.search(r"Generation:\s*([\d.]+)\s*t/s", lines[end])
    return "\n".join(lines[start + 1:end]).strip(), (float(m.group(1)) if m else None)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def stop(signum, frame):
    if CHILD is not None and CHILD.poll() is None:
        CHILD.kill()
    sys.exit(143)


def main():
    global CHILD
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--engine", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--seeds", default="1,2,3")
    ap.add_argument("--only", default="")
    ap.add_argument("--limit-hours", type=float, default=6)
    ap.add_argument("--questions", default=os.path.join(HERE, "questions.json"))
    ap.add_argument("models", nargs="+")
    a = ap.parse_args()
    if not (os.path.isfile(a.engine) and os.access(a.engine, os.X_OK)):
        sys.exit("not an executable: %s" % a.engine)
    for m in a.models:
        if not os.path.isfile(m):
            sys.exit("no model file: %s" % m)
    qs = json.load(open(a.questions, encoding="utf-8"))["questions"]
    if a.only:
        keep = {int(x) for x in a.only.split(",")}
        qs = [q for q in qs if q["id"] in keep]
    seeds = [int(x) for x in a.seeds.split(",")]
    ver = subprocess.run([a.engine, "--version"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True, timeout=60).stdout
    engine = next((l.split(":", 1)[1].strip() for l in ver.splitlines() if l.startswith("version:")), ver.strip()[:200])
    signal.signal(signal.SIGTERM, stop)
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, "run.pid"), "w") as f:
        f.write(str(os.getpid()))
    t0 = time.time()
    for model in a.models:
        name = os.path.basename(model)
        digest = sha256(model)
        print("%s sha256 %s, engine %s" % (name, digest, engine), flush=True)
        path = os.path.join(a.out, name[:-5] + ".jsonl" if name.endswith(".gguf") else name + ".jsonl")
        done = set()
        if os.path.exists(path):
            for line in open(path, encoding="utf-8"):
                r = json.loads(line)
                if r.get("parse_ok", True):   # a failed answer (timeout, crash) is asked again
                    done.add((r["id"], r["seed"]))
        with open(path, "a", encoding="utf-8") as out:
            for seed in seeds:
                for q in qs:
                    if (q["id"], seed) in done:
                        continue
                    if time.time() - t0 > a.limit_hours * 3600:
                        print("RUN LIMIT reached, stopping", flush=True)
                        sys.exit(4)
                    cmd = [a.engine, "-m", model, "-c", "4096", "-st", "-p", q["q"], "-s", str(seed), "-n", str(CAP)]
                    s = time.time()
                    CHILD = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                             stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace")
                    try:
                        so, _ = CHILD.communicate(timeout=PER_ANSWER_SECS)
                        rc, timed_out = CHILD.returncode, False
                    except subprocess.TimeoutExpired:
                        CHILD.kill()
                        so, _ = CHILD.communicate()
                        rc, timed_out = None, True
                    CHILD = None
                    answer, rate = parse(so, q["q"])
                    row = {"model": name, "sha256": digest, "engine": engine, "id": q["id"], "set": q["set"],
                           "seed": seed, "q": q["q"], "answer": answer, "gen_tps": rate,
                           "secs": round(time.time() - s, 1), "rc": rc, "timed_out": timed_out,
                           "parse_ok": answer is not None,
                           "raw_tail": None if answer is not None else ANSI.sub("", so)[-1500:]}
                    out.write(json.dumps(row, ensure_ascii=False) + "\n")
                    out.flush()
                    print("%s s%d q%02d rc=%s %.1fs parse=%s" % (name[:24], seed, q["id"], rc, row["secs"], answer is not None), flush=True)


if __name__ == "__main__":
    main()
