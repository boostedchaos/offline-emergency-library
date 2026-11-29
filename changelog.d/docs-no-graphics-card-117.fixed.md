- **The AI guides no longer call the 3B and 8B chats "CPU only".** On an Apple Silicon Mac
  those launchers also run on the GPU (Metal), because llama.cpp's `-ngl` default is `auto`.
  README, `START-HERE` and `HOW-TO-RUN-OFFLINE-AI` now say "no graphics card needed" instead,
  which holds on every computer. Measured by boostedchaos on an M4 Pro Mac in #117. Part of #117.
  _[@boostedchaos](https://github.com/boostedchaos) - PR #310._
