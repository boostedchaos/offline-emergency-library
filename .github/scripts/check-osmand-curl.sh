#!/usr/bin/env bash
# OsmAnd's map address refuses aria2 with a 429, so both installers must fetch maps with curl
# from the start (#326), and never let curl resume a part-done aria2 file: it has gaps.
# Runs both installers' real fetch function with stand-in aria2c and curl, offline, in seconds.
set -u
cd "$(dirname "$0")/../.." || exit 1
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
MAP='https://download.osmand.net/download.php?standard=yes&file=Test_2.obf.zip'
OTHER='https://download.osmand.net/latest-night-build/OsmAndMapCreator-main.zip'

awk '!on && /^fetch\(\)/ {on=1} on {print} on && /^}/ {exit}' get-offline-library.sh > "$T/fetch.sh"
grep -q '^fetch()' "$T/fetch.sh" || { echo "FAIL: fetch not found in get-offline-library.sh"; exit 1; }
# The stand-ins note their name. curl resumes what is there, as 'curl -C -' does.
cat > "$T/run.sh" <<'EOF'
USE_ARIA=1; DL_TTY=0; log(){ echo "$*"; }; sleep(){ :; }
aria2c(){ echo aria2c >> "$CALLS"; printf 'from-aria2' > "$OUT"; }
curl(){ echo curl >> "$CALLS"; if [ -s "$OUT" ]; then printf '+rest' >> "$OUT"; else printf 'whole' > "$OUT"; fi; printf 200; }
. "$1"; fetch "$2" "$OUT"
EOF
cat > "$T/run.ps1" <<'EOF'
param($url)
$ErrorActionPreference = 'Stop'
$src = [IO.File]::ReadAllText($env:OEL_INSTALLER)
$ast = [System.Management.Automation.Language.Parser]::ParseInput($src, [ref]$null, [ref]$null)
$f = $ast.Find({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Fetch' }, $true)
if(-not $f){ Write-Host 'FAIL: Fetch not found in Get-OfflineLibrary.ps1'; exit 2 }
Invoke-Expression $f.Extent.Text
$UseAria = $true; $DlTty = $false
function Log($m){ Write-Host $m }
function Start-Sleep{}
function aria2c { [IO.File]::AppendAllText($env:CALLS, "aria2c`n"); [IO.File]::WriteAllText($env:OUT, 'from-aria2'); $global:LASTEXITCODE = 0 }
function curl.exe {
  [IO.File]::AppendAllText($env:CALLS, "curl`n")
  if((Test-Path $env:OUT) -and (Get-Item $env:OUT).Length -gt 0){ [IO.File]::AppendAllText($env:OUT, '+rest') } else { [IO.File]::WriteAllText($env:OUT, 'whole') }
  $global:LASTEXITCODE = 0; '200'
}
Fetch $url $env:OUT
exit 0
EOF
PS=""; command -v pwsh >/dev/null 2>&1 && PS=pwsh
[ -z "$PS" ] && command -v powershell.exe >/dev/null 2>&1 && PS=powershell.exe
wp(){ cygpath -w "$1" 2>/dev/null || printf '%s' "$1"; }

check(){ # name  url  before(none|plain|gaps)  expected-program  expected-content
  for sh in bash PowerShell; do
    [ "$sh" = PowerShell ] && [ -z "$PS" ] && continue
    d="$T/$sh"; rm -rf "$d"; mkdir "$d"; o="$d/map.part"; : > "$d/calls"
    [ "$3" = none ] || printf 'half' > "$o"
    [ "$3" = gaps ] && printf 'control' > "$o.aria2"
    if [ "$sh" = bash ]; then CALLS="$d/calls" OUT="$o" bash "$T/run.sh" "$T/fetch.sh" "$2" > "$d/log" 2>&1
    else CALLS="$(wp "$d/calls")" OUT="$(wp "$o")" OEL_INSTALLER="$(wp "$PWD/Get-OfflineLibrary.ps1")" "$PS" -NoProfile -ExecutionPolicy Bypass -File "$(wp "$T/run.ps1")" "$2" > "$d/log" 2>&1; fi
    rc=$?; calls="$(tr '\n' ' ' < "$d/calls")"; got="$(cat "$o" 2>/dev/null)"
    if [ "$rc" = 0 ] && [ "$calls" = "$4 " ] && [ "$got" = "$5" ] && [ ! -e "$o.aria2" ]; then echo "  OK   [$1] $sh"
    else echo "FAIL [$1] $sh: exit $rc, ran '$calls' (want '$4'), file '$got' (want '$5')"; sed 's/^/    /' "$d/log"; fail=1; fi
  done
}
check "a map is fetched with curl only"             "$MAP"   none  curl   whole
check "a curl part is resumed"                      "$MAP"   plain curl   half+rest
check "a part-done aria2 map is started over"       "$MAP"   gaps  curl   whole
check "other files still use aria2"                 "$OTHER" none  aria2c from-aria2
[ -z "$PS" ] && echo "  skip PowerShell half: no pwsh or powershell.exe"
[ "$fail" = 0 ] && echo "OsmAnd maps skip aria2: OK"
exit $fail
