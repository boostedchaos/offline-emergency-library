- **Chat answer safety check.** `evaluations/issue-299/` runs each chat model on 30 emergency
  questions the way the chat launchers do, has the answers judged blind against official
  guidance, and scores them with a pass rule written before the run. Includes the first run
  (Qwen3 4B Instruct 2507 against Llama 3.2 3B). No installer changes. Part of #299.
  _[@boostedchaos](https://github.com/boostedchaos) - PR #312._
