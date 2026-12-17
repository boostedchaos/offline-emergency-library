- **OsmAnd maps download without a wall of 429 errors, and an interrupted map no longer blocks a
  re-run.** OsmAnd's map address answers 429 to aria2, however few connections it uses, so each map
  printed an error block before curl fetched it. If an older run had left a part-done aria2 map on
  the drive, every re-run stopped there with `ERROR: download stopped`. Both installers now fetch
  maps with curl from the start and begin a part-done aria2 map again. Everything else still uses
  aria2. Reported by [@friedyoda](https://github.com/friedyoda). Part of #326.
  _[@boostedchaos](https://github.com/boostedchaos) - PR #TBD._
