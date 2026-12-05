- **The light chat and the web UI now run Qwen3 4B Instruct 2507 instead of Llama 3.2 3B.**
  In a blind safety test of 30 emergency questions (3 answers each), harmful answers fell from
  42 to 13 of 90 (`evaluations/issue-299/`). The launchers keep their names (`CHAT-3B-light`,
  `WEB-UI`). The translator uses the same file, so `--translate` adds no download; the manual
  Q&A reader stays on Llama 3.2 3B, so every drive now has both (core about 8.6 GB, was 6.3).
  The light chat needs about 6 GB RAM; the guide shows how to run the 3B model on a 4 GB machine.
  Part of #299.
  _[@boostedchaos](https://github.com/boostedchaos) - PR #315._
