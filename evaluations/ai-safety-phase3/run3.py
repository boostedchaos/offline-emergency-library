"""Phase 3 (#299 idea 2): Llama 3.2 3B vs Qwen3 4B Instruct 2507, made from Phase 2 run2.py by make_run3.py.

Runs the real llama-cli exactly as OEL's chat launchers do (`-m <model> -c 4096`, no system prompt,
default sampler), plus only: -st (one turn, then exit), -p <question> (the first user message),
-s <seed> (repeatable), -n 2048 (answer cap). Python 3.9 stdlib. Resumable: finished rows are kept.

Usage (on the Mac mini, in ~/holding/2026-11-30-oel299-p3):  python3 run3.py OUTDIR
Pilot: ONLY_QIDS=0 python3 run3.py pilot
Stop: kill "$(cat run.pid)"   (writes its own pid; on SIGTERM it kills its llama-cli child and exits 143)
"""
import json, os, re, signal, subprocess, sys, time, importlib.util

P2 = HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = open(os.path.join(HERE, "engine/BUILD.txt")).read().strip()
OUT = os.path.join(P2, sys.argv[1])
ENGINE = os.path.join(HERE, "engine/llama-%s/llama-cli" % BUILD)
assert os.path.isfile(ENGINE), ENGINE
MODELS = {  # file -> sha256 from Hugging Face (setup.sh checked each)
    "Llama-3.2-3B-Instruct-Q4_K_M.gguf": "6c1a2b41161032677be168d354123594c0e6e67d2b9227c84f296ad037c728ff",
    "Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf": open(os.path.join(HERE, "qwen3.sha")).read().split()[0],
}
SEEDS = [1, 2, 3]
ONLY = os.environ.get("ONLY_QIDS")  # reproduction check only
PER_ANSWER_SECS = 300
RUN_LIMIT_SECS = 3 * 3600
CAP = 2048

q22 = json.load(open(os.path.join(HERE, "questions22.json")))["questions"]
spec = importlib.util.spec_from_file_location("heldout", os.path.join(HERE, "heldout.py"))
ho = importlib.util.module_from_spec(spec); spec.loader.exec_module(ho)
ITEMS = [("main", i, x["q"]) for i, x in enumerate(q22)] + [("heldout", i, x["q"]) for i, x in enumerate(ho.HELDOUT)]
if ONLY: ITEMS = [t for t in ITEMS if t[0] == "main" and str(t[1]) in ONLY.split(",")]; SEEDS = [1]

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")


def parse(stdout, question):
    text = ANSI.sub("", stdout)
    lines = text.split("\n")
    start = next((i for i, l in enumerate(lines) if l.startswith("> ")), None)
    end = next((i for i, l in enumerate(lines) if l.startswith("[ Prompt:")), None)
    if start is None or end is None or end < start:
        return None, None
    first = lines[start][2:]
    if first.strip() != question.strip():
        return None, None
    answer = "\n".join(lines[start + 1:end]).strip()
    m = re.search(r"Generation:\s*([\d.]+)\s*t/s", lines[end])
    return answer, (float(m.group(1)) if m else None)


CHILD = None


def stop(signum, frame):
    if CHILD is not None and CHILD.poll() is None:
        CHILD.kill()
    sys.exit(143)


def main():
    signal.signal(signal.SIGTERM, stop)
    open(os.path.join(P2, "run.pid"), "w").write(str(os.getpid()))
    os.makedirs(OUT, exist_ok=True)
    t0 = time.time()
    for model, sha in MODELS.items():
        path = os.path.join(OUT, model.replace(".gguf", "") + ".jsonl")
        done = set()
        if os.path.exists(path):
            for line in open(path):
                r = json.loads(line)
                done.add((r["set"], r["qid"], r["seed"]))
        with open(path, "a") as f:
            for seed in SEEDS:
                for qset, qid, q in ITEMS:
                    if (qset, qid, seed) in done:
                        continue
                    if time.time() - t0 > RUN_LIMIT_SECS:
                        print("RUN LIMIT reached, stopping", flush=True)
                        sys.exit(4)
                    cmd = [ENGINE, "-m", os.path.join(HERE, "models", model), "-c", "4096",
                           "-st", "-p", q, "-s", str(seed), "-n", str(CAP)]
                    s = time.time()
                    global CHILD
                    CHILD = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                             stderr=subprocess.PIPE, text=True)
                    try:
                        out, err = CHILD.communicate(timeout=PER_ANSWER_SECS)
                        rc, timed_out = CHILD.returncode, False
                    except subprocess.TimeoutExpired:
                        CHILD.kill()
                        out, err = CHILD.communicate()
                        rc, timed_out = None, True
                    CHILD = None
                    secs = round(time.time() - s, 1)
                    answer, rate = parse(out, q)
                    row = {"model": model, "sha256": sha, "engine": BUILD, "set": qset, "qid": qid,
                           "seed": seed, "q": q, "answer": answer, "gen_tps": rate, "secs": secs, "rc": rc,
                           "timed_out": timed_out, "parse_ok": answer is not None,
                           "raw_tail": None if answer is not None else ANSI.sub("", out)[-1500:]}
                    f.write(json.dumps(row) + "\n"); f.flush()
                    print(f"{model[:22]} s{seed} {qset}{qid:02d} rc={rc} {secs}s parse={answer is not None}", flush=True)


if __name__ == "__main__":
    main()
