#!/usr/bin/env bash
# Per-OS smoke test with a portability check (#69), macOS and Linux half
# (check-smoke.ps1 is the Windows half). No models, ZIMs or maps are downloaded.
#
# Runs the real engine, launcher, CHECK-DRIVE and checksum sections of
# get-offline-library.sh into a temp folder, downloading only the engine for THIS computer.
# The installer still picks the llama.cpp build the real way (a build that has the files for
# all 8 platforms), so a missing file for any OS fails the run. Then it moves the folder to
# a new path and, from there: scans every file for the old path, runs each launcher with
# --version, and runs CHECK-DRIVE.
# The engine comes through the installer's own downloader (fetch: aria2 when present, else curl
# with its retries and resume), then once more through its curl path, and the engine section runs
# a second time on the finished drive, as a re-run of the installer does (#117).
# Needs bash, curl, tar, awk; aria2c is used when present (OEL_REQUIRE_ARIA=1 makes it required,
# as CI does; NO_ARIA=1 turns it off, as for the installer). Set GITHUB_TOKEN to avoid the API
# rate limit. Used by CI (smoke job).
set -u
cd "$(dirname "$0")/../.." || exit 1
REPO="$PWD"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
die(){ echo "FAIL: $*"; exit 1; }

# What this computer must end up with, written down here and not read from the installer,
# so that a wrong folder name in the installer shows up as a failure. Only this engine is
# downloaded, so a launcher that picks another folder on this computer fails its --version run.
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)  ASSET="ubuntu-x64.tar.gz:linux-x64";;
  Linux-aarch64) ASSET="ubuntu-arm64.tar.gz:linux-arm64";;
  Darwin-arm64)  ASSET="macos-arm64.tar.gz:macos-arm64";;
  Darwin-x86_64) ASSET="macos-x64.tar.gz:macos-x64";;
  *) die "no expected engine for $(uname -s)-$(uname -m): add it to this script";;
esac
WANT_DIR="${ASSET##*:}"

# ---- the installer's own code, cut out by its section markers ----
# need FILE MIN_LINES: both ends of a section must be found, or sed runs on to the end of the file.
need(){ n=$(grep -c . "$1"); [ "$n" -ge "$2" ] || die "section not found in get-offline-library.sh ($(basename "$1"): $n lines). Were its markers renamed?"; }
sed -n '/^# =* 1\. AI engine/,/^# =* 2\. AI models/p' get-offline-library.sh \
  | awk '/^    E="\$ROOT\/AI-Offline\/engine"$/{print; getline; if(sub(/\$LLAMA_ASSETS/,"$SMOKE_ASSETS")) n++} {print} END{if(n!=1) exit 3}' > "$T/engine.sh" \
  || die "engine section: the download loop was not found. Was it renamed?"
need "$T/engine.sh" 20
sed -n '/^AO="\$ROOT\/AI-Offline"/,/^# =* documentation/p' get-offline-library.sh > "$T/launchers.sh"; need "$T/launchers.sh" 20
sed -n '/^# CHECK-DRIVE scripts/,/^chmod +x "[$]ROOT\/CHECK-DRIVE.sh"/p' get-offline-library.sh > "$T/checkdrive.sh"; need "$T/checkdrive.sh" 5
sed -n '/^# =* drive check (#28)/,/^# =* self-check/p' get-offline-library.sh > "$T/sums.sh"; need "$T/sums.sh" 10
sed -n '/^# Big-file downloader/,/^# Size of a remote file/p' get-offline-library.sh > "$T/fetch.sh"; need "$T/fetch.sh" 30
grep -q '^fetch(){' "$T/fetch.sh" && grep -q 'aria2c ' "$T/fetch.sh" && tail -n 1 "$T/fetch.sh" | grep -q '^# Size of a remote file' || die "downloader section: fetch() with its aria2c line was not found. Was it renamed?"

# ---- the installer's helpers: its real downloader; log and a token for the GitHub API replaced ----
SMOKE_ASSETS="$ASSET"
log(){ echo "  $*"; }
curl(){
  case "$*" in
    *api.github.com*) [ -n "${GITHUB_TOKEN:-}" ] && { command curl -H "Authorization: Bearer $GITHUB_TOKEN" "$@"; return; };;
  esac
  command curl "$@"
}
. "$T/fetch.sh"
if [ "$USE_ARIA" = 1 ]; then echo "== downloader: aria2 ($(aria2c --version 2>/dev/null | head -n 1))"; else echo "== downloader: curl"; fi
[ "$USE_ARIA" = 1 ] || [ "${OEL_REQUIRE_ARIA:-0}" != 1 ] || die "OEL_REQUIRE_ARIA=1, but the installer did not pick aria2 (aria2c not found, or NO_ARIA=1)"
# aria2c, counted (defined after the installer picked its downloader, so the pick still looks for
# the real program): with aria2 in use, each engine run must call it.
aria2c(){ echo x >> "$T/aria2c.calls"; command aria2c "$@"; }
# run_engine NAME: the installer's engine section. Its output is kept, so that an aria2 download
# that failed and was saved by the curl fallback shows up as a failure.
run_engine(){
  : > "$T/aria2c.calls"
  ( HAVE_TAR=1; HAVE_UNZIP=1; . "$T/engine.sh" ) > "$T/$1.out" 2>&1; rc=$?
  cat "$T/$1.out"
  [ "$rc" = 0 ] || die "the installer's engine section stopped with an error"
  if [ "$USE_ARIA" = 1 ] && grep -q 'falling back to curl' "$T/$1.out"; then die "aria2 failed and the installer fell back to curl (see above)"; fi
  if [ "$USE_ARIA" = 1 ] && [ ! -s "$T/aria2c.calls" ]; then die "aria2 is in use, but the installer's downloader never called aria2c"; fi
}

ORIG="$T/oel-smoke-original"; ROOT="$ORIG/OfflineLibrary"
mkdir -p "$ROOT/AI-Offline/engine"
echo "== build the drive at $ROOT (engine for $WANT_DIR only)"
run_engine engine1
E="$ROOT/AI-Offline/engine"
[ -s "$E/BUILD.txt" ] || die "no llama.cpp build was picked: none of the recent releases has the files for all 8 platforms (see the engine: line above)"
TAG="$(head -n 1 "$E/BUILD.txt" | tr -d ' \r\n')"
[ -n "$(find "$E/$WANT_DIR" -name llama-cli -type f 2>/dev/null | head -n1)" ] || die "build $TAG has no llama-cli in engine/$WANT_DIR"
A="$E/$TAG-${ASSET%%:*}"
[ -s "$A" ] || die "the engine archive $(basename "$A") is not in engine/"

echo "== the installer's curl path (no aria2) downloads the same engine file"
# The installer's URL for this file, written down here like ASSET.
( USE_ARIA=0; fetch "https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-bin-${ASSET%%:*}" "$T/curl-copy" ) \
  || die "the installer's curl download stopped with an error"
cmp -s "$A" "$T/curl-copy" || die "the curl copy differs from the engine archive ($(wc -c < "$T/curl-copy" | tr -d ' ') vs $(wc -c < "$A" | tr -d ' ') bytes)"
rm -f "$T/curl-copy"
echo "  ok: $(wc -c < "$A" | tr -d ' ') bytes, same file"

echo "== a re-run of the engine section keeps the finished archive (re-running the installer)"
before="$(cksum < "$A")"
run_engine engine2
if [ "$(head -n 1 "$E/BUILD.txt" | tr -d ' \r\n')" != "$TAG" ]; then
  echo "  skipped: llama.cpp published a new build during this test, so the re-run downloaded that one"
  TAG="$(head -n 1 "$E/BUILD.txt" | tr -d ' \r\n')"   # the launchers below run this build now
else
  [ "$(cksum < "$A")" = "$before" ] || die "the re-run changed the finished engine archive $(basename "$A")"
  [ -n "$(find "$E/$WANT_DIR" -name llama-cli -type f 2>/dev/null | head -n1)" ] || die "after the re-run, engine/$WANT_DIR has no llama-cli"
  echo "  ok: archive unchanged, engine/$WANT_DIR unpacked again"
fi
( set +u; LITE=1; TRANSLATE=0; . "$T/launchers.sh" ) || die "the installer's launcher section stopped with an error"
[ -z "$(find "$ROOT/AI-Offline" -iname '*translat*')" ] || die "translator files were written without --translate"
eval "$(grep -m1 '^TR_MODEL=' get-offline-library.sh)"
( set +u; LITE=1; TRANSLATE=1; . "$T/launchers.sh" ) || die "the installer's translator launcher section stopped with an error"
( set +u; SCRIPTDIR="$REPO"; UA=Mozilla/5.0; . "$T/checkdrive.sh" ) || die "the installer's CHECK-DRIVE section stopped with an error"
( set +u; . "$T/sums.sh" ) || die "the installer's checksum section stopped with an error"
ls "$ROOT/AI-Offline"/*.sh >/dev/null 2>&1 || die "no .sh launcher was written"

echo "== every engine folder a launcher can pick is one the installer fills"
eval "$(grep -m1 '^LLAMA_ASSETS=' "$T/engine.sh")"
dirs=" $(for x in $LLAMA_ASSETS; do printf '%s ' "${x##*:}"; done)"
picks="$( { grep -oE ' P=[a-z0-9-]+' "$T/launchers.sh" | sed 's/^ P=//'; grep -oE 'engine\\[a-z0-9-]+\\' "$T/launchers.sh" | sed -E 's/^engine\\//; s/\\$//'; } | sort -u)"
[ "$(echo "$picks" | grep -c .)" -ge 5 ] || die "found only: $picks (launcher section changed shape?)"
for p in $picks; do case "$dirs" in *" $p "*) echo "  ok: $p";; *) die "a launcher picks engine/$p, but the installer has no such folder (folders: $dirs)";; esac; done

echo "== move the drive to a new path, and remove the old one"
NEW="$T/moved here/Library copy"
mkdir -p "$T/moved here" && mv "$ROOT" "$NEW" && rm -rf "$ORIG" || die "could not move the folder"

echo "== no file may name the old path"
hits(){ grep -rlF "oel-smoke-original" "$NEW" 2>/dev/null; }
echo "oel-smoke-original" > "$NEW/_probe.txt"; hits | grep -qxF "$NEW/_probe.txt" || die "self-test of the path scan failed"; rm -f "$NEW/_probe.txt"
h="$(hits)"; [ -z "$h" ] || die "these files contain the old path:
$h"
echo "  none"

echo "== launchers run from the new path (--version)"
for s in "$NEW/AI-Offline"/*.sh; do
  [ "$(basename "$s")" = translate-browser.sh ] && continue
  c="$NEW/AI-Offline/_smoke-$(basename "$s")"
  sed 's|^exec "\$BIN" |exec "$BIN" --version |' "$s" > "$c"
  [ "$(grep -c -- '--version' "$c")" = 1 ] || die "$(basename "$s"): its last line is not 'exec \"\$BIN\" ...' any more"
  out="$(bash "$c" </dev/null 2>&1)"; rc=$?
  rm -f "$c"
  [ "$rc" = 0 ] || die "$(basename "$s") exited $rc:
$out"
  # Older builds print "version: 6234 (abc)", newer ones "version: 0.9.0-dev (build 12128, commit abc)".
  v="$(echo "$out" | grep -m1 -E "version: .*[^0-9]${TAG#b}[^0-9]")" || die "$(basename "$s") did not report build $TAG:
$out"
  echo "  ok: $(basename "$s"): $v"
done

echo "== engine still accepts --cors-origins (the launchers pass it, #279)"
BIN="$(find "$NEW/AI-Offline/engine" -name llama-server -type f 2>/dev/null | head -n1)"
[ -n "$BIN" ] || die "no llama-server found under the moved engine folder"
out="$(LD_LIBRARY_PATH="$(dirname "$BIN")" DYLD_LIBRARY_PATH="$(dirname "$BIN")" "$BIN" --help 2>&1 </dev/null)"
grep -q -- '--cors-origins' <<<"$out" || die "this llama-server build has no --cors-origins option; the launchers pass it:
$out"
echo "  ok"

echo "== generated browser launcher rejects missing and invalid models without opening a browser"
mkdir -p "$T/browser-bin" "$NEW/AI-Offline/models"
printf '#!/usr/bin/env bash\necho UNEXPECTED_BROWSER_OPEN\n' > "$T/browser-bin/open"
cp "$T/browser-bin/open" "$T/browser-bin/xdg-open"; chmod +x "$T/browser-bin/"*
out="$(PATH="$T/browser-bin:$PATH" bash "$NEW/AI-Offline/translate-browser.sh" </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && echo "$out" | grep -q 'Translator model missing' || die "missing translator model (exit $rc): $out"
printf 'not a GGUF model\n' > "$NEW/AI-Offline/models/$TR_MODEL"
out="$(PATH="$T/browser-bin:$PATH" bash "$NEW/AI-Offline/translate-browser.sh" </dev/null 2>&1)"; rc=$?
rm -f "$NEW/AI-Offline/models/$TR_MODEL"
# An unreadable model makes the server exit at once, so it reports an early exit, not a timeout (#153).
[ "$rc" = 1 ] && echo "$out" | grep -q 'stopped right after it started' || die "invalid translator model (exit $rc): $out"
echo "$out" | grep -q 'UNEXPECTED_BROWSER_OPEN' && die "failed translator opened the browser"

echo "== CHECK-DRIVE from the new path"
for c in CHECK-DRIVE.sh CHECK-DRIVE.command; do
  out="$(bash "$NEW/$c" </dev/null 2>&1)"; rc=$?
  [ "$rc" = 0 ] && echo "$out" | grep -qE 'RESULT: ALL [1-9][0-9]* FILES OK' || die "$c failed (exit $rc):
$out"
  echo "  ok: $c: $(echo "$out" | grep -m1 RESULT)"
done
echo "== --only (#74) stops with a plain message before it downloads or creates anything"
O="$T/only-test"
chk(){ # text args...: the installer must exit 1 and say text
  want="$1"; shift
  out="$(bash get-offline-library.sh "$@" 2>&1 </dev/null)"; rc=$?
  [ "$rc" = 1 ] && printf '%s' "$out" | grep -qF -- "$want" || die "get-offline-library.sh $*: expected exit 1 and '$want', got exit $rc:
$out"
  echo "  ok: $*"
}
chk "needs at least one piece" --only -d "$O"
chk "unknown piece" --only bogus -d "$O"
chk "cannot be combined" --only translate --lite -d "$O"
chk "needs one full re-run" --only translate -d "$O"
[ ! -e "$O" ] || die "--only created $O although there was no finished library there"
mkdir -p "$O/OfflineLibrary"; echo "x  ./a" > "$O/OfflineLibrary/CHECKSUMS-SHA256.txt"
chk "needs the AI engine" --only translate -d "$O"
[ "$(find "$O" -type f | wc -l | tr -d ' ')" = 1 ] || die "--only translate wrote files although the AI engine is missing"
echo "== start-up mistakes stop with a plain message (#192)"
chk "-d needs a folder" -d
chk "--region needs a region name" -d "$O" --region
chk "--edu-lang needs a language" -d "$O" --edu-lang
chk "unknown option '--skip-wiki'" --skip-wiki -d "$O"
[ "$(find "$O" -type f | wc -l | tr -d ' ')" = 1 ] || die "a refused start-up wrote files"
echo "Smoke test: OK ($(uname -s) $(uname -m), llama.cpp $TAG)"
