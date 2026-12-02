#!/usr/bin/env bash
# Verifies that every upstream source the installers depend on still resolves.
# Used by CI (weekly + on push) to catch a provider changing a path before users do.
set -u
fail=0 warn=0

# plain URL checks (expect 2xx/3xx after following redirects)
urls=(
  "https://download.osmand.net/get_indexes"
  "https://download.kiwix.org/zim/ifixit/"
  "https://download.kiwix.org/zim/other/"
  "https://download.kiwix.org/zim/wikipedia/"
  "https://download.kiwix.org/zim/wikivoyage/"
  "https://download.kiwix.org/zim/wikibooks/"
  "https://download.kiwix.org/release/kiwix-desktop/"
  "https://download.osmand.net/latest-night-build/OsmAndMapCreator-main.zip"
  "https://download.osmand.net/download.php?standard=yes&file=World_basemap_mini_2.obf.zip"
  "https://master.dl.sourceforge.net/project/offroadosm/OffRoad_Unstable/0.6-beta2/OffRoad-bin-0.6-beta2.zip"
  "https://repo1.maven.org/maven2/org/xerial/sqlite-jdbc/3.46.1.3/sqlite-jdbc-3.46.1.3.jar"
  "https://api.adoptium.net/v3/binary/latest/21/ga/linux/x64/jre/hotspot/normal/eclipse"
  "https://api.adoptium.net/v3/binary/latest/21/ga/linux/aarch64/jre/hotspot/normal/eclipse"
  "https://api.adoptium.net/v3/binary/latest/21/ga/mac/x64/jre/hotspot/normal/eclipse"
  "https://api.adoptium.net/v3/binary/latest/21/ga/mac/aarch64/jre/hotspot/normal/eclipse"
  "https://api.adoptium.net/v3/binary/latest/21/ga/windows/x64/jre/hotspot/normal/eclipse"
  "https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF"
  "https://huggingface.co/bartowski/Meta-Llama-3.1-8B-Instruct-GGUF"
  "https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF"
  "https://huggingface.co/bartowski/Qwen_Qwen3-4B-Instruct-2507-GGUF"
  "https://f-droid.org/api/v1/packages/net.osmand.plus"
  "https://archive.org/metadata/fm-21-76-us-army-survival-manual"
  "https://archive.org/metadata/FemaEmergencyHandbook-areYouReady"
  "https://archive.org/metadata/knotssplicesrope00verr"
  "https://archive.org/metadata/canningfreezings00unit"
  "https://archive.org/metadata/FM2110MCRP411.1DFieldHygieneAndSanitation"
  "https://archive.org/metadata/armyfm5428concreteandmasonry"
  "https://archive.org/metadata/TM5-295"
  "https://archive.org/metadata/FM3-25x26"
  "https://archive.org/metadata/fm-31-70-basic-cold-weather-manual-1968"
  "https://archive.org/metadata/hunting-with-the-bow-and-arrow"
  "https://archive.org/metadata/bookofcampingwoo01keph"
  "https://archive.org/metadata/deadfalls-and-snares-by-a.-r.-harding-1907"
  "https://archive.org/metadata/baitanglingforco00rhearich"
  "https://archive.org/metadata/boymechanicthing01unse"
  "https://archive.org/metadata/cu31924089480218"
  "https://archive.org/download/handyfarmdevices00cobl/handyfarmdevices00cobl.pdf"
  "https://archive.org/metadata/soap-making-manual-a-practical-handbook-edgar-george-thomssen"
  "https://archive.org/metadata/CAT87202829"
  "https://archive.org/metadata/TM9-237"
  "https://archive.org/metadata/practicalblacksm00rich"
  "https://archive.org/metadata/textbookofelemen00smitrich"
  "https://archive.org/metadata/kingsamericandis01kinguoft"
  "https://archive.org/metadata/kingsamericandis02kinguoft"
  "https://archive.org/metadata/53357467.6000.emory.edu"
  "https://archive.org/metadata/productiveveget00lloy"
  "https://archive.org/metadata/productivepoult02lewigoog"
  "https://archive.org/metadata/cu31924003227729"
  "https://archive.org/metadata/cu31924001786965"
  "https://archive.org/download/productiveveget00lloy/productiveveget00lloy.pdf"
  "https://archive.org/download/cu31924003227729/cu31924003227729.pdf"
  "https://archive.org/download/cu31924001786965/cu31924001786965.pdf"
  "https://archive.org/metadata/specialreporton00unit"
  "https://archive.org/metadata/specialreportond00pear"
  "https://archive.org/download/specialreportond00pear/specialreportond00pear.pdf"
  "https://archive.org/metadata/cu31924003709270"
  "https://archive.org/metadata/CAT87202084"
  "https://archive.org/metadata/cu31924001396047"
  "https://archive.org/download/cu31924001396047/cu31924001396047.pdf"
  "https://archive.org/metadata/personalhygiene01lippgoog"
  "https://archive.org/metadata/CAT87202530"
  "https://archive.org/metadata/goodwinscoursein00good"
  "https://archive.org/download/goodwinscoursein00good/goodwinscoursein00good.pdf"
  "https://archive.org/metadata/105-page-survival-field-manual"
  "https://archive.org/metadata/Survival-FirstAidForSoldiers-AFieldManual"
  "https://archive.org/metadata/UsArmyFirstAidManualFm4-25.11"
  "https://archive.org/metadata/fm-3-05.70-survival-2002"
  "https://archive.org/metadata/fm-5-426-carpentry-1995"
  "https://archive.org/metadata/fm-90-3-desert-operations-1993"
  "https://archive.org/metadata/tm-10-412-armed-forces-recipe-service-2003"
  "https://archive.org/metadata/tm-9-8000-principles-of-automotive-vehicles-1985"
  "https://archive.org/metadata/u-s-army-guide-to-rigging"
  "https://archive.org/metadata/use-and-care-of-hand-tools-and-measuring-tools-1983"
  "https://archive.org/metadata/where-there-is-no-doctor"
  "https://archive.org/metadata/where-there-is-no-dentist-web-full-book"
  "https://nchfp.uga.edu/papers/guide/INTRO_HomeCanrev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE01_HomeCan_rev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE02_HomeCan_rev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE03_HomeCan_rev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE04_HomeCan_rev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE05_HomeCan_rev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE06_HomeCan_rev0715.pdf"
  "https://nchfp.uga.edu/papers/guide/GUIDE07_HomeCan_rev0715.pdf"
  "https://www.usuhs.edu/sites/default/files/2025-09/Layperson%27s_Guide_to_Prolonged_Casualty_Care_090825_ACC.pdf"
  "https://www.gutenberg.org/cache/epub/26923/pg26923-images.html"
  "https://www.epa.gov/sites/default/files/2017-09/documents/emergency_disinfection_of_drinking_water_sept2017.pdf"
  "https://iris.who.int/server/api/core/bitstreams/3bda1306-da5d-487d-b2ad-aff995112a7a/content"
  "https://iris.who.int/server/api/core/bitstreams/12fdb499-733d-4614-aafc-88dcbbb3c829/content"
  "https://api.github.com/repos/Crosstalk-Solutions/project-nomad-maps/contents/pmtiles"
  "https://github.com/Crosstalk-Solutions/project-nomad-maps/raw/refs/heads/master/base-assets.tar.gz"
  "https://unpkg.com/maplibre-gl@4.7.1/dist/maplibre-gl.js"
  "https://unpkg.com/maplibre-gl@4.7.1/dist/maplibre-gl.css"
  "https://unpkg.com/pmtiles@4.4.0/dist/pmtiles.js"
  "https://medlineplus.gov/xml.html"
)

# One-off 5xx/timeouts from external hosts are retried; a real 404 is not retried and fails at once.
retry=(--retry 3 --retry-delay 3 --retry-all-errors --retry-max-time 90)
# Token only on api.github.com (unauthenticated calls hit the rate limit and return 403).
gh_auth=()
[ -n "${GITHUB_TOKEN:-}" ] && gh_auth=(-H "Authorization: Bearer $GITHUB_TOKEN")

check() { # url
  local code auth=()
  case "$1" in https://api.github.com/*) auth=("${gh_auth[@]}");; esac
  # -r 0-0: ask for one byte, so a PDF or Java build is not downloaded in full (206 counts as OK).
  code=$(curl -s -L -r 0-0 -o /dev/null -w '%{http_code}' --max-time 45 "${retry[@]}" "${auth[@]}" -A "oel-ci" "$1")
  # A 4xx means the path moved or is gone: fail. A 5xx, 429 or no answer (000) is the host being
  # down or busy, which no PR can fix: warn, so an outage that lasts weeks (Gutenberg, Nov 2026)
  # does not turn every PR red. Optional downloads skip such a host (fetch ... soft, #298), but a
  # required one (e.g. MedlinePlus XML) still stops a fresh install. Same rule as check-doc-sources.sh.
  case "$code" in
    [23]??) echo "  OK  ($code)  $1" ;;
    5??|429|000) echo "  WARN ($code) $1"; echo "::warning title=Upstream source unreachable::HTTP $code $1"; warn=1 ;;
    *) echo "  FAIL ($code) $1"; fail=1 ;;
  esac
}

echo "== Upstream download sources =="
for u in "${urls[@]}"; do check "$u"; done

# GitHub release APIs (use token to avoid rate limits; verify a matching asset exists)
echo "== GitHub release assets =="
gh_hdr=(-H "Accept: application/vnd.github+json" "${gh_auth[@]}")

# gh_get url: the API answer goes to $gh_body, the HTTP code to $gh_code. Returns 1 when api.github.com
# is down or busy (5xx, 429, no answer): that is a WARN like check(), since an empty answer would
# otherwise read as "no asset" (#314). A 2xx with no matching asset, or a 4xx (repo moved), still fails.
gh_body="" gh_code=""
gh_get() { # url  label
  local tmp; tmp=$(mktemp)
  gh_code=$(curl -s -o "$tmp" -w '%{http_code}' "${gh_hdr[@]}" --max-time 45 "${retry[@]}" "$1")
  gh_body=$(cat "$tmp"); rm -f "$tmp"
  case "$gh_code" in
    5??|429|000) echo "  WARN ($gh_code) $2: api.github.com is down or busy"; echo "::warning title=GitHub API unreachable::HTTP $gh_code $1"; warn=1; return 1 ;;
  esac
  return 0
}

gh_has_asset() { # repo  releases-path  regex  label
  gh_get "https://api.github.com/repos/$1/$2" "$4" || return 0
  case "$gh_code" in 2??) ;; *) echo "  FAIL ($gh_code) $4: $1/$2"; fail=1; return ;; esac
  if printf '%s' "$gh_body" | grep -oE '"browser_download_url": *"[^"]+"' | grep -qE "$3"; then
    echo "  OK   $4"
  else
    echo "  FAIL $4 (no asset matching /$3/)"; fail=1
  fi
}
# The installer needs ONE recent llama.cpp release that has every archive in its LLAMA_ASSETS
# (it skips the engine otherwise), so check that same rule, not each file on its own.
llama_has_build() {
  local assets rels urls t x ok
  assets="$(sed -nE 's/^LLAMA_ASSETS="([^"]+)"/\1/p' "$(dirname "$0")/../../get-offline-library.sh")"
  [ -n "$assets" ] || { echo "  FAIL llama.cpp: LLAMA_ASSETS not found in get-offline-library.sh"; fail=1; return; }
  gh_get "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=20" "llama.cpp" || return 0
  case "$gh_code" in 2??) ;; *) echo "  FAIL ($gh_code) llama.cpp: ggml-org/llama.cpp/releases"; fail=1; return ;; esac
  rels=$gh_body
  urls=$(printf '%s' "$rels" | grep -oE '"browser_download_url": *"[^"]+"' | sed -E 's/.*"(https[^"]+)"$/\1/')
  for t in $(printf '%s' "$rels" | grep -oE '"tag_name": *"[^"]+"' | sed -E 's/.*"([^"]+)"$/\1/'); do
    ok=1
    for x in $assets; do printf '%s\n' "$urls" | grep -q "/download/$t/llama-$t-bin-${x%%:*}\$" || { ok=0; break; }; done
    [ "$ok" = 1 ] && { echo "  OK   llama.cpp $t has every platform build the installer needs"; return; }
  done
  echo "  FAIL llama.cpp: no recent release has every platform build in LLAMA_ASSETS ($assets)"; fail=1
}
llama_has_build
gh_has_asset "nomic-ai/gpt4all"     "releases/latest"      "installer-win64-v.*\\.exe"    "GPT4All Windows installer"
gh_has_asset "kiwix/kiwix-android"  "releases/latest"      "universal-standalone\\.apk"   "Kiwix Android APK"
gh_has_asset "caddyserver/caddy"    "releases/latest"      "_mac_arm64\\.tar\\.gz"       "Caddy web server (browser maps)"
gh_has_asset "learningequality/kolibri" "releases/latest"  "windows-setup\\.exe"          "Kolibri app installer"

echo ""
if [ "$fail" -ne 0 ]; then
  echo "One or more upstream sources failed. The installers may need updating."
  exit 1
fi
[ "$warn" -ne 0 ] && echo "Some hosts did not answer (WARN lines above); no path is known to have moved."
echo "No upstream source has moved or gone."
