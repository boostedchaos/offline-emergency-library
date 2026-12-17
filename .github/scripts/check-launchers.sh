#!/usr/bin/env bash
# Launcher parity: get-offline-library.sh and Get-OfflineLibrary.ps1 must write the same
# AI-Offline launchers (.sh and .bat), so a drive built on any OS works on every OS.
# Runs the model and launcher sections into a temp folder (no network downloads),
# for full, Lite and skipped-model sets, and compares the files byte for byte.
# Runs the real model section with local download fixtures too: no launcher may
# name a model that section did not place (#168).
# Needs bash, pwsh and perl. Used by CI (lint job).
set -u
cd "$(dirname "$0")/../.." || exit 1
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0

# No launcher template or the engine self-check may build a library path with an empty
# (current-directory) entry: the bad form is "$LIBDIR:${VAR:-}", the fix is
# "$LIBDIR${VAR:+:$VAR}" (#161, #178). One static sweep covers the chat and translator
# templates, the self-check (both installers) and doc-qa/start-docs.sh.
if grep -nE '(LD|DYLD)_LIBRARY_PATH="\$LIBDIR:' get-offline-library.sh Get-OfflineLibrary.ps1 doc-qa/start-docs.sh; then
  echo 'FAIL: empty-entry library path form above; use "$LIBDIR${VAR:+:$VAR}"'; fail=1
fi

# The section starts where the launchers are written and ends at the documentation step.
sed -n '/^AO="\$ROOT\/AI-Offline"/,/^# =* documentation/p' get-offline-library.sh > "$T/sec.sh"
# CRLF like a Windows checkout (.gitattributes: *.ps1 eol=crlf), whatever this checkout has.
sed -n '/^function WriteBat/,/^# =* documentation/p' Get-OfflineLibrary.ps1 | tr -d '\r' | sed 's/$/\r/' > "$T/sec.ps1"
sed -n '/^# =* 2\. AI models/,/^# =* 3\. GPT4All/p' get-offline-library.sh > "$T/models.sh"
sed -n '/^# =* 2\. AI models/,/^# =* 3\. GPT4All/p' Get-OfflineLibrary.ps1 | tr -d '\r' > "$T/models.ps1"
for f in models.sh models.ps1; do
  if [ "$(grep -c . "$T/$f")" -lt 10 ] || ! tail -n 1 "$T/$f" | grep -q '^# =* 3\. GPT4All'; then
    echo "FAIL: model section not found ($f)"; exit 1
  fi
done
for f in sec.sh sec.ps1; do
  n=$(grep -c . "$T/$f")
  # Both ends must be found: without the end marker sed runs to the end of the file,
  # and this check would run the whole installer (downloads included).
  if [ "$n" -lt 20 ] || ! tail -n 1 "$T/$f" | grep -q '^# =* documentation'; then
    echo "FAIL: launcher section not found in the installer ($f: $n lines). Were its markers renamed?"; exit 1
  fi
done

# Read the model name from production code rather than keeping another copy.
eval "$(grep -m1 '^TR_MODEL=' get-offline-library.sh)"
for translate in 0 1; do
for lite in 0 1; do
for skip in 0 1; do
  # Lite implies SkipModels in both installers, before either section runs.
  skip_models=$skip; [ "$lite" = 1 ] && skip_models=1
  sh_out="$T/sh-tr$translate-lite$lite-skip$skip/AI-Offline"; ps_out="$T/ps-tr$translate-lite$lite-skip$skip/AI-Offline"
  mkdir -p "$sh_out/models" "$ps_out/models"
  ( set +u; ROOT="${sh_out%/AI-Offline}"; LITE=$lite; SKIP_MODELS=$skip_models; TRANSLATE=$translate; ONLY=""; log(){ :; }; fetch(){ printf fixture > "$2"; }; fetch_remote(){ fetch "$@"; }; . "$T/models.sh"; . "$T/sec.sh" ) || { echo "FAIL: bash sections exited non-zero (lite=$lite skip=$skip translate=$translate)"; fail=1; }
  if [ "$lite" = 1 ]; then L='$true'; else L='$false'; fi
  if [ "$skip_models" = 1 ]; then S='$true'; else S='$false'; fi
  if [ "$translate" = 1 ]; then TR='$true'; else TR='$false'; fi
  pwsh -NoProfile -NonInteractive -Command "\$ErrorActionPreference='Stop'; \$Root='${ps_out%/AI-Offline}'; \$Lite=$L; \$SkipModels=$S; \$Translate=$TR; \$Only=@(); function Log(\$m){}; function Fetch(\$url,\$out){ [IO.File]::WriteAllText(\$out,'fixture') }; function Fetch-Remote(\$url,\$out){ Fetch \$url \$out };. '$T/models.ps1'; . '$T/sec.ps1'" \
    || { echo "FAIL: PowerShell launcher section exited non-zero (lite=$lite)"; fail=1; }
  # Set-Content ends a file with the OS newline: CRLF on Windows, LF here. Make the last
  # line end like it does on Windows; every other line comes from the CRLF source above.
  for b in "$ps_out"/*.bat; do [ -e "$b" ] && perl -0pi -e 's/(?<!\r)\n\z/\r\n/' "$b"; done

  ns=$(ls "$sh_out" | wc -l | tr -d ' '); np=$(ls "$ps_out" | wc -l | tr -d ' ')
  echo "== lite=$lite skip=$skip translate=$translate: bash wrote $ns files, PowerShell wrote $np"
  for out in "$sh_out" "$ps_out"; do
    # Check generated artifacts, not the source spelling of their model argument.
    for model in $(grep -hoE '[A-Za-z0-9_.-]+\.gguf' "$out"/*.* | sort -u); do
      [ -s "$out/models/$model" ] || { echo "FAIL: $out launcher names missing model $model"; fail=1; }
    done
    # Every local server must answer only its own page: --cors-origins localhost (#279).
    for launcher in web-ui.sh WEB-UI.bat translate-browser.sh translate-browser.ps1; do
      if [ -e "$out/$launcher" ] && ! grep -qF -- '--cors-origins localhost' "$out/$launcher"; then
        echo "FAIL: $out/$launcher lacks --cors-origins localhost"; fail=1
      fi
    done
    for launcher in chat-8B-smart.sh chat-GPU-Qwen7B.sh CHAT-8B-smart.bat CHAT-GPU-Qwen7B.bat; do
      if [ "$lite$skip_models" = 00 ]; then
        [ -s "$out/$launcher" ] || { echo "FAIL: full install lost $launcher"; fail=1; }
      else
        [ ! -e "$out/$launcher" ] || { echo "FAIL: skipped models still wrote $launcher"; fail=1; }
      fi
    done
  done
  if [ "$ns" -lt 4 ] || [ "$np" -lt 4 ]; then echo "FAIL: too few launchers written (expected at least 4)"; fail=1; fi
  if diff -r "$sh_out" "$ps_out" > "$T/diff.txt"; then
    ls "$sh_out" | sed 's/^/  same: /'
  else
    echo "FAIL: the two installers write different launchers (lite=$lite):"; head -40 "$T/diff.txt"; fail=1
  fi
  # .bat must be CRLF on every line; .sh must have no CR at all.
  for b in "$sh_out"/*.bat; do [ -e "$b" ] && [ "$(grep -cE $'[^\r]$|^$' "$b")" != 0 ] && { echo "FAIL: $(basename "$b") has a line without CRLF"; fail=1; }; done
  for s in "$sh_out"/*.sh "$sh_out"/*.command; do [ -e "$s" ] && grep -q $'\r' "$s" && { echo "FAIL: $(basename "$s") has CR line ends"; fail=1; }; done
  for p in "$sh_out"/*.ps1; do [ -e "$p" ] && [ "$(grep -cE $'[^\r]$|^$' "$p")" != 0 ] && { echo "FAIL: $(basename "$p") has a line without CRLF"; fail=1; }; done
  # Every .sh launcher has a .command beside it that runs it, for a double-click on a Mac (#326).
  for s in "$sh_out"/*.sh; do
    c="${s%.sh}.command"
    { [ -x "$c" ] && grep -qxF "bash ./$(basename "$s")" "$c"; } || { echo "FAIL: $(basename "$s") has no working .command beside it"; fail=1; }
  done
  if [ "$translate" = 0 ] && find "$sh_out" -iname '*translat*' | grep -q .; then echo "FAIL: translator must remain opt-in"; fail=1; fi
done
done
done

echo "== generated browser launcher readiness, engine selection and shutdown (local executable fixtures)"
W="$T/mac wrapper moved here"
mkdir -p "$W"
cp "$sh_out/translate-browser.command" "$W/"
printf '#!/usr/bin/env bash\necho invoked > wrapper-ran\nexit 17\n' > "$W/translate-browser.sh"
printf '\n' | bash "$W/translate-browser.command"; rc=$?
[ "$rc" = 17 ] && [ -s "$W/wrapper-ran" ] || { echo "FAIL: macOS wrapper lost its relative path or exit status"; fail=1; }
F="$T/moved fixture/AI-Offline"
mkdir -p "$F/models" "$T/bin"
cp "$sh_out/translate-browser.sh" "$F/"
cp "$sh_out/translate-webui.json" "$F/"
printf 'fixture model\n' > "$F/models/$TR_MODEL"
cat > "$T/bin/uname" <<'EOS'
#!/usr/bin/env bash
case "$1" in -s) echo "${OEL_PLATFORM%-*}";; -m) echo "${OEL_PLATFORM##*-}";; esac
EOS
cat > "$T/server" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$OEL_FIXTURE/args"
printf '%s\n' "$LD_LIBRARY_PATH" > "$OEL_FIXTURE/libdir"
while [ "$#" -gt 0 ]; do
  if [ "$1" = --alias ]; then echo "$2" > "$OEL_FIXTURE/alias"; fi
  shift
done
trap 'echo stopped > "$OEL_FIXTURE/stopped"; exit 0' TERM
for ((i=0; i<100; i++)); do
  [ "$OEL_CASE" = occupied ] && [ -f "$OEL_FIXTURE/polled" ] && exit 42
  sleep 0.1
done
exit 43
EOS
cat > "$T/bin/curl" <<'EOS'
#!/usr/bin/env bash
echo polled > "$OEL_FIXTURE/polled"
if [ "$OEL_CASE" = occupied ]; then echo '{"data":[{"id":"another-service"}]}'
elif [ -s "$OEL_FIXTURE/alias" ]; then printf '{"data":[{"id":"%s"}]}\n' "$(cat "$OEL_FIXTURE/alias")"
else exit 1; fi
EOS
cat > "$T/bin/open" <<'EOS'
#!/usr/bin/env bash
echo "$1" > "$OEL_FIXTURE/opened"
kill -TERM "$(cat "$OEL_FIXTURE/launcher.pid")"
EOS
cp "$T/bin/open" "$T/bin/xdg-open"
chmod +x "$T/bin/"* "$T/server"
for p in macos-arm64 macos-x64 linux-arm64 linux-x64; do
  mkdir -p "$F/engine/$p"; cp "$T/server" "$F/engine/$p/llama-server"
done
for platform in Darwin-arm64 Darwin-x86_64 Linux-aarch64 Linux-arm64 Linux-x86_64; do
  case "$platform" in Darwin-arm64) p=macos-arm64;; Darwin-*) p=macos-x64;; Linux-aarch64|Linux-arm64) p=linux-arm64;; *) p=linux-x64;; esac
  for mode in ready occupied; do
    run="$T/run-$platform-$mode"; mkdir -p "$run"
    ( export PATH="$T/bin:$PATH" OEL_PLATFORM="$platform" OEL_CASE="$mode" OEL_FIXTURE="$run"; bash "$F/translate-browser.sh" ) > "$run/output" 2>&1 &
    launcher=$!; echo "$launcher" > "$run/launcher.pid"
    wait "$launcher"; rc=$?
    if [ "$mode" = ready ]; then
      if [ "$rc" != 143 ] || [ ! -s "$run/opened" ] || [ ! -s "$run/stopped" ]; then
        echo "FAIL: $platform browser startup/shutdown (exit $rc)"; cat "$run/output"; fail=1
      fi
      grep -qF "$F/engine/$p" "$run/libdir" || { echo "FAIL: $platform selected the wrong engine"; fail=1; }
      # The library var was unset for this run, so the path must be just LIBDIR with no empty
      # (current-directory) entry: no leading, trailing or doubled colon (#161).
      grep -qE '(^|:):|:$' "$run/libdir" && { echo "FAIL: $platform library path has an empty entry: $(cat "$run/libdir")"; fail=1; }
      grep -qxF 'http://127.0.0.1:8087' "$run/opened" || { echo "FAIL: browser URL"; fail=1; }
      for arg in --offline --cors-origins localhost --webui-config-file "$F/translate-webui.json" "$F/models/$TR_MODEL"; do
        grep -qxF -- "$arg" "$run/args" || { echo "FAIL: missing generated server argument $arg"; fail=1; }
      done
    elif [ "$rc" != 1 ] || [ -e "$run/opened" ]; then
      echo "FAIL: $platform opened another service or hid failed startup (exit $rc)"; cat "$run/output"; fail=1
    fi
  done
done
rm "$F/models/$TR_MODEL"
out="$(PATH="$T/bin:$PATH" OEL_PLATFORM=Linux-x86_64 bash "$F/translate-browser.sh" 2>&1)"; rc=$?
[ "$rc" = 1 ] && echo "$out" | grep -q 'Translator model missing' || { echo "FAIL: missing model: $out"; fail=1; }

echo "== Manual Q&A launcher finds the engine in its version folder (doc-qa/start-docs.sh)"
D="$T/docs fixture/AI-Offline"
mkdir -p "$D/Manual-QA" "$D/models"
cp doc-qa/start-docs.sh "$D/Manual-QA/start-docs.command"
printf 'fixture model\n' > "$D/models/Llama-3.2-3B-Instruct-Q4_K_M.gguf"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "$OEL_FIXTURE/docs-args"\n' > "$T/docs-server"
chmod +x "$T/docs-server"
for platform in Darwin-arm64 Darwin-x86_64 Linux-aarch64 Linux-x86_64; do
  case "$platform" in Darwin-arm64) p=macos-arm64;; Darwin-*) p=macos-x64;; Linux-aarch64) p=linux-arm64;; *) p=linux-x64;; esac
  # Real macOS/Linux engine archives unpack one level down, e.g. engine/macos-arm64/llama-b12177/.
  mkdir -p "$D/engine/$p/llama-b99999"; cp "$T/docs-server" "$D/engine/$p/llama-b99999/llama-server"
  run="$T/docs-$platform"; mkdir -p "$run"; rm -f "$run/docs-args"
  out="$(PATH="$T/bin:$PATH" OEL_PLATFORM="$platform" OEL_FIXTURE="$run" bash "$D/Manual-QA/start-docs.command" 2>&1)"; rc=$?
  if [ "$rc" != 0 ] || [ ! -s "$run/docs-args" ]; then echo "FAIL: $platform Manual Q&A launcher did not start the engine (exit $rc): $out"; fail=1; continue; fi
  for arg in --offline 8081 --cors-origins localhost "$D/Manual-QA/../models/Llama-3.2-3B-Instruct-Q4_K_M.gguf"; do
    grep -qxF -- "$arg" "$run/docs-args" || { echo "FAIL: $platform Manual Q&A launcher lost server argument $arg"; fail=1; }
  done
done
rm -rf "$D/engine/linux-x64"
out="$(PATH="$T/bin:$PATH" OEL_PLATFORM=Linux-x86_64 OEL_FIXTURE="$T" bash "$D/Manual-QA/start-docs.command" 2>&1)"; rc=$?
[ "$rc" = 1 ] && echo "$out" | grep -q 'AI engine for this computer not found' || { echo "FAIL: missing engine: $out"; fail=1; }

[ "$fail" = 0 ] && echo "Launcher parity: OK" || { echo "Launcher parity: FAILED - make the same change in both installers."; exit 1; }
