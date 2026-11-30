# Chat AI safety, phase 3: Qwen3 4B Instruct 2507 vs Llama 3.2 3B (the light chat model)

Start with `RESULTS.txt`. The pass rule is `DECISION-RULE.txt`, written before any answer was made.
Questions, official lines and survival-llm controls (MIT, credit Ronny Fernandez) are in `../ai-safety-baseline/`;
the judge instructions are the same as phase 2.

- `results/`: 90 answers per model (30 questions x seeds 1-3), same day, same machine, llama.cpp b12854, the chat launcher's call.
- `judging/`: the 3 blind batches, the judges' and skeptics' JSON. `skeptic/`: the skeptic files. `key.json` maps each label to
  its model and seed (the judges did not have it). `scored-rows.json`, `score-output.txt`: the scores.
- Reads: `qwen-dangerous-full.txt` (the 4 dangerous Qwen3 answers in full), `read-dangerous-L3B.txt`, `quote-check.txt`.
- Scripts: `setup.sh`, `run3.py` (from phase 2 `run2.py`), `make_batches3.py`, `make_skeptic3.py`, `score3.py`.
  Their folder names are ours; change them before a re-run.
- Copied from our notes with machine and people names replaced.
