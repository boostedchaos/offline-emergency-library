- **Double-click chat on a Mac.** The chat, web UI and translator launchers were `.sh` files only,
  which macOS opens in an editor on a double-click. Each one now has a `.command` file beside it
  that runs it in a Terminal window and keeps the window open, so an error can be read. Both
  installers write them, so a drive built on any computer has them. Reported by
  [@friedyoda](https://github.com/friedyoda). Part of #326.
  _[@boostedchaos](https://github.com/boostedchaos) - PR #328._
