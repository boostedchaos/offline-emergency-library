# Per-OS smoke test with a portability check (#69), Windows half
# (check-smoke.sh is the macOS and Linux half). No models, ZIMs or maps are downloaded.
#
# Runs the real engine, launcher, CHECK-DRIVE and checksum sections of Get-OfflineLibrary.ps1
# into a temp folder, downloading only the Windows x64 engine. The installer still picks the
# llama.cpp build the real way (a build that has the files for all 8 platforms), so a missing
# file for any OS fails the run. Then it moves the folder to a new path and, from there: scans
# every file for the old path, runs each .bat launcher with --version, and runs CHECK-DRIVE.
# Run it with Windows PowerShell 5.1 (what most Windows users have, and what CI uses).
# CHECK-DRIVE.bat started from PowerShell 7 (it clears the PSModulePath PowerShell 7 passes
# down) is covered by check-pwsh7-bat.ps1 (#117).
# The engine comes through the installer's own downloader (Fetch: aria2 when present, else curl
# with its retries and resume), then once more through its curl path, and the engine section runs
# a second time on the finished drive, as a re-run of the installer does (#117). aria2c is used
# when present (OEL_REQUIRE_ARIA=1 makes it required, as CI does; NO_ARIA=1 turns it off).
# Set GITHUB_TOKEN to avoid the API rate limit. Used by CI (smoke job).
$ErrorActionPreference = 'Continue'   # same as the installer
$ProgressPreference = 'SilentlyContinue'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
function Fail($m){ Write-Host "FAIL: $m"; exit 1 }

# What this computer must end up with, written down here and not read from the installer,
# so that a wrong folder name in the installer shows up as a failure.
if($env:PROCESSOR_ARCHITECTURE -ne 'AMD64'){ Fail "no expected engine for $($env:PROCESSOR_ARCHITECTURE): add it to this script" }
$Asset = 'win-cpu-x64.zip'; $WantDir = 'x64'

# ---- the installer's own code, cut out by its section markers ----
$src = [System.IO.File]::ReadAllText((Join-Path $repo 'Get-OfflineLibrary.ps1')) -replace "`r`n", "`n"
function Section($start, $end){
  $m = [regex]::Match($src, "(?ms)^($start.*?)^$end")
  if(-not $m.Success -or $m.Groups[1].Value.Length -lt 200){ Fail "section '$start' not found in Get-OfflineLibrary.ps1. Were its markers renamed?" }
  $m.Groups[1].Value
}
$engine    = Section '# =+ 1\. AI engine' '# =+ 2\. AI models'
$launchers = Section 'function WriteBat' '# =+ documentation'
$checkDrv  = Section '# CHECK-DRIVE scripts' "Log '=== Building README\.html"
$sums      = Section '# =+ drive check \(#28\)' '# =+ self-check'
$download  = Section '# Use aria2 \(multi-connection' 'function UA\(\)'
if($download -notmatch '(?m)^function Fetch\(' -or $download -notmatch 'aria2c '){ Fail 'downloader section: Fetch with its aria2c line was not found. Was it renamed?' }
# Download only this computer's engine: the build is still picked using all 8 files.
$loop = '(\$e = Join-Path \$Root ''AI-Offline\\engine''\s+foreach\(\$x in )\$LlamaAssets\.Keys(\)\{)'
if([regex]::Matches($engine, $loop).Count -ne 1){ Fail 'engine section: the download loop was not found. Was it renamed?' }
$engine = [regex]::Replace($engine, $loop, '$1$SmokeAssets$2')

# ---- the installer's helpers: its real downloader; Log and a token for the GitHub API replaced ----
# Log keeps each line, so that an aria2 download that failed and was saved by the curl fallback
# shows up as a failure.
$logLines = New-Object System.Collections.Generic.List[string]
function Log($m){ Write-Host "  $m"; $script:logLines.Add([string]$m) }
function Invoke-RestMethod { param($Uri, $Headers = @{})
  if($env:GITHUB_TOKEN -and $Uri -like 'https://api.github.com/*'){ $Headers = @{} + $Headers; $Headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
  Microsoft.PowerShell.Utility\Invoke-RestMethod -Uri $Uri -Headers $Headers
}
$NoAria = ($env:NO_ARIA -eq '1')
. ([scriptblock]::Create($download))
if($UseAria){ Write-Host "== downloader: aria2 ($(aria2c --version 2>$null | Select-Object -First 1))" } else { Write-Host '== downloader: curl' }
if(-not $UseAria -and $env:OEL_REQUIRE_ARIA -eq '1'){ Fail 'OEL_REQUIRE_ARIA=1, but the installer did not pick aria2 (aria2c not found, or NO_ARIA=1)' }
# aria2c, counted (defined after the installer picked its downloader, so the pick still looks for
# the real program): with aria2 in use, each engine run must call it.
$ariaExe = (Get-Command aria2c -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
$ariaCalls = 0
function aria2c { $script:ariaCalls++; & $ariaExe @args }
function Assert-NoFallback($step){
  if($UseAria -and ($logLines | Where-Object { $_ -like '*falling back to curl*' })){ Fail "aria2 failed and the installer fell back to curl ($step, see above)" }
  if($UseAria -and $ariaCalls -lt 1){ Fail "aria2 is in use, but the installer's Fetch never called aria2c ($step)" }
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('oel-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$orig = Join-Path $tmp 'oel-smoke-original'; $Root = Join-Path $orig 'OfflineLibrary'
New-Item -ItemType Directory -Force (Join-Path $Root 'AI-Offline\engine') | Out-Null
try {
  $SmokeAssets = @($Asset); $Lite = $true; $Translate = $false; $scriptDir = $repo
  Write-Host "== build the drive at $Root (engine for $WantDir only)"
  . ([scriptblock]::Create($engine))
  Assert-NoFallback 'engine section'
  $e = Join-Path $Root 'AI-Offline\engine'
  if(-not (Test-Path (Join-Path $e 'BUILD.txt'))){ Fail 'no llama.cpp build was picked: none of the recent releases has the files for all 8 platforms (see the engine: line above)' }
  $tag = (Get-Content (Join-Path $e 'BUILD.txt') -TotalCount 1).Trim()
  if(-not (Get-ChildItem -LiteralPath (Join-Path $e $WantDir) -Recurse -File -Filter 'llama-cli.exe' -ErrorAction SilentlyContinue)){ Fail "build $tag has no llama-cli.exe in engine\$WantDir" }
  $archive = Join-Path $e "$tag-$Asset"
  if(-not (Test-Path $archive -PathType Leaf)){ Fail "the engine archive $tag-$Asset is not in engine\" }

  Write-Host "== the installer's curl path (no aria2) downloads the same engine file"
  # The installer's URL for this file, written down here like $Asset.
  $copy = Join-Path $tmp 'curl-copy'; $wasAria = $UseAria; $UseAria = $false
  Fetch "https://github.com/ggml-org/llama.cpp/releases/download/$tag/llama-$tag-bin-$Asset" $copy
  $UseAria = $wasAria
  if((Get-FileHash $copy -Algorithm SHA256).Hash -ne (Get-FileHash $archive -Algorithm SHA256).Hash){ Fail "the curl copy differs from the engine archive ($((Get-Item $copy).Length) vs $((Get-Item $archive).Length) bytes)" }
  Remove-Item $copy -Force
  Write-Host "  ok: $((Get-Item $archive).Length) bytes, same file"

  Write-Host '== a re-run of the engine section keeps the finished archive (re-running the installer)'
  $before = (Get-FileHash $archive -Algorithm SHA256).Hash; $logLines.Clear(); $ariaCalls = 0
  . ([scriptblock]::Create($engine))
  Assert-NoFallback 're-run of the engine section'
  $tag2 = (Get-Content (Join-Path $e 'BUILD.txt') -TotalCount 1).Trim()
  if($tag2 -ne $tag){
    Write-Host '  skipped: llama.cpp published a new build during this test, so the re-run downloaded that one'
    $tag = $tag2   # the launchers below run this build now
  } else {
    if((Get-FileHash $archive -Algorithm SHA256).Hash -ne $before){ Fail "the re-run changed the finished engine archive $tag-$Asset" }
    if(-not (Get-ChildItem -LiteralPath (Join-Path $e $WantDir) -Recurse -File -Filter 'llama-cli.exe' -ErrorAction SilentlyContinue)){ Fail "after the re-run, engine\$WantDir has no llama-cli.exe" }
    Write-Host "  ok: archive unchanged, engine\$WantDir unpacked again"
  }
  . ([scriptblock]::Create($launchers))
  if(Get-ChildItem (Join-Path $Root 'AI-Offline') -Filter '*translat*'){ Fail 'translator files were written without -Translate' }
  # Exercise the real opt-in generator too; derive the model and prompt from production.
  . ([scriptblock]::Create(([regex]::Match($src, '(?m)^\$TrModel = .+$')).Value))
  $Translate = $true
  . ([scriptblock]::Create($launchers))
  $config = Get-Content (Join-Path $Root 'AI-Offline\translate-webui.json') -Raw | ConvertFrom-Json
  $cli = Get-Content (Join-Path $Root 'AI-Offline\TRANSLATE.bat') -Raw
  $prompt = [regex]::Match($cli, '-sys "([^"]+)"').Groups[1].Value
  $temperature = [double]([regex]::Match($cli, '--temp ([0-9.]+)').Groups[1].Value)
  if(-not $prompt -or $config.systemMessage -cne $prompt -or $config.temperature -ne $temperature){ Fail 'browser defaults differ from the CLI interpreter prompt or temperature' }
  if($config.useHuggingFaceHub -ne $false -or $config.enableDiscoverModels -ne $false){ Fail 'browser UI must not discover online models' }
  . ([scriptblock]::Create($checkDrv))
  . ([scriptblock]::Create($sums))
  if(-not (Get-ChildItem (Join-Path $Root 'AI-Offline') -Filter *.bat)){ Fail 'no .bat launcher was written' }

  Write-Host '== every engine folder a launcher uses is one the installer fills'
  $dirs = @($LlamaAssets.Values)
  $picks = @(Get-ChildItem (Join-Path $Root 'AI-Offline') -Filter *.bat | ForEach-Object { [regex]::Matches((Get-Content $_.FullName -Raw), 'engine\\([a-z0-9-]+)\\') | ForEach-Object { $_.Groups[1].Value } } | Sort-Object -Unique)
  if($picks.Count -lt 1){ Fail 'no engine folder found in the .bat launchers (launcher section changed shape?)' }
  foreach($p in $picks){ if($dirs -notcontains $p){ Fail "a launcher uses engine\$p, but the installer has no such folder (folders: $($dirs -join ' '))" }; Write-Host "  ok: $p" }

  Write-Host '== move the drive to a new path, and remove the old one'
  $newParent = Join-Path $tmp 'moved here'; $new = Join-Path $newParent 'Library copy'
  New-Item -ItemType Directory -Force $newParent | Out-Null
  Move-Item -LiteralPath $Root -Destination $new
  Remove-Item -LiteralPath $orig -Recurse -Force
  if((Test-Path $Root) -or -not (Test-Path $new)){ Fail 'could not move the folder' }

  Write-Host '== no file may name the old path'
  $latin1 = [System.Text.Encoding]::GetEncoding(28591)
  function PathHits($dir){
    Get-ChildItem -LiteralPath $dir -Recurse -File -Force | Where-Object {
      $latin1.GetString([System.IO.File]::ReadAllBytes($_.FullName)).IndexOf('oel-smoke-original', [System.StringComparison]::OrdinalIgnoreCase) -ge 0
    } | ForEach-Object { $_.FullName }
  }
  $probe = Join-Path $new '_probe.txt'
  Set-Content -Path $probe -Value 'C:\x\oel-smoke-original\y' -Encoding ascii
  if(@(PathHits $new) -notcontains $probe){ Fail 'self-test of the path scan failed' }
  Remove-Item $probe
  $hits = @(PathHits $new)
  if($hits.Count){ Fail "these files contain the old path:`n$($hits -join "`n")" }
  Write-Host '  none'

  Write-Host '== launchers run from the new path (--version)'
  $ao = Join-Path $new 'AI-Offline'
  foreach($b in @(Get-ChildItem $ao -Filter *.bat | Where-Object { $_.Name -ne 'TRANSLATE-BROWSER.bat' })){
    # A copy that asks for --version and does not wait on 'pause'; everything else is the launcher as written.
    $t = [System.IO.File]::ReadAllText($b.FullName)
    $c = $t.Replace('.exe" -m ', '.exe" --version -m ') -replace '(?m)^pause\r?$', ''
    if($c -eq $t -or $c -notmatch '--version'){ Fail "$($b.Name): its command line is not '...exe -m ...' any more" }
    $cp = Join-Path $ao "_smoke-$($b.Name)"
    [System.IO.File]::WriteAllText($cp, $c, [System.Text.Encoding]::ASCII)
    $out = (& $cp 2>&1 | Out-String); $rc = $LASTEXITCODE
    Remove-Item $cp
    if($rc -ne 0){ Fail "$($b.Name) exited ${rc}:`n$out" }
    # Older builds print "version: 6234 (abc)", newer ones "version: 0.9.0-dev (build 12128, commit abc)".
    $v = [regex]::Match($out, "version: [^\r\n]*[^0-9]$($tag.TrimStart('b'))[^0-9][^\r\n]*").Value.Trim()
    if(-not $v){ Fail "$($b.Name) did not report build ${tag}:`n$out" }
    Write-Host "  ok: $($b.Name): $v"
  }

  Write-Host '== engine still accepts --cors-origins (the launchers pass it, #279)'
  $srv = Get-ChildItem (Join-Path $ao 'engine') -Filter llama-server.exe -File -Recurse | Select-Object -First 1
  if(-not $srv){ Fail 'no llama-server.exe found under the moved engine folder' }
  $help = (cmd /c "`"$($srv.FullName)`" --help 2>&1" | Out-String)
  if($help -notmatch '--cors-origins'){ Fail "this llama-server build has no --cors-origins option; the launchers pass it:`n$help" }
  Write-Host '  ok'

  Write-Host '== generated browser launcher rejects missing and invalid models without opening a browser'
  # Intercept only the browser action. Engine execution is the generated launcher's real code.
  $wrapper = Join-Path $tmp 'browser-check.ps1'
  @'
param($Launcher)
function Start-Process {
  param($FilePath,$ArgumentList,$WorkingDirectory,[switch]$NoNewWindow,[switch]$PassThru,$RedirectStandardOutput,$RedirectStandardError)
  if($FilePath -like 'http*'){ Write-Host 'UNEXPECTED_BROWSER_OPEN'; return }
  Microsoft.PowerShell.Management\Start-Process @PSBoundParameters
}
& $Launcher
exit $LASTEXITCODE
'@ | Set-Content -Path $wrapper -Encoding ascii
  $browser = Join-Path $ao 'translate-browser.ps1'
  $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $wrapper $browser 2>&1 | Out-String); $rc = $LASTEXITCODE
  if($rc -ne 1 -or $out -notmatch 'Translator model missing' -or $out -match 'UNEXPECTED_BROWSER_OPEN'){ Fail "missing translator model (exit ${rc}):`n$out" }
  New-Item -ItemType Directory -Force (Join-Path $ao 'models') | Out-Null
  $model = Join-Path $ao "models\$TrModel"
  Set-Content -Path $model -Value 'not a GGUF model' -Encoding ascii
  try {
    $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $wrapper $browser 2>&1 | Out-String); $rc = $LASTEXITCODE
    # An unreadable model makes the server exit at once, so it reports an early exit, not a timeout (#153).
    if($rc -ne 1 -or $out -notmatch 'stopped right after it started' -or $out -match 'UNEXPECTED_BROWSER_OPEN'){ Fail "invalid translator model (exit ${rc}):`n$out" }
  } finally { Remove-Item -LiteralPath $model -Force }
  $global:LASTEXITCODE = 0

  Write-Host '== CHECK-DRIVE from the new path'
  $bat = [System.IO.File]::ReadAllText((Join-Path $new 'CHECK-DRIVE.bat')) -replace '(?m)^pause\r?$', ''
  $cp = Join-Path $new '_smoke-CHECK-DRIVE.bat'
  [System.IO.File]::WriteAllText($cp, $bat, [System.Text.Encoding]::ASCII)
  $out = (& $cp 2>&1 | Out-String); $rc = $LASTEXITCODE
  Remove-Item $cp
  if($rc -ne 0 -or $out -notmatch 'RESULT: ALL [1-9][0-9]* FILES OK'){ Fail "CHECK-DRIVE.bat failed (exit ${rc}):`n$out" }
  Write-Host "  ok: CHECK-DRIVE.bat: $(([regex]::Match($out, 'RESULT:.*')).Value.Trim())"
  Write-Host '== -Only (#74) stops with a plain message before it downloads or creates anything'
  $od = Join-Path $tmp 'only-test'
  function Chk($text, [string[]]$argv){
    $out = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'Get-OfflineLibrary.ps1') @argv 2>&1 | Out-String); $rc = $LASTEXITCODE
    if($rc -ne 1 -or $out -notlike "*$text*"){ Fail "Get-OfflineLibrary.ps1 $($argv -join ' '): expected exit 1 and '$text', got exit ${rc}:`n$out" }
    Write-Host "  ok: $($argv -join ' ')"
    $global:LASTEXITCODE = 0   # the expected exit 1 above must not become this script's exit code
  }
  Chk 'unknown piece' @('-Only','bogus','-Destination',$od)
  Chk 'cannot be combined' @('-Only','translate','-Lite','-Destination',$od)
  Chk 'needs one full re-run' @('-Only','translate','-Destination',$od)
  if(Test-Path $od){ Fail "-Only created $od although there was no finished library there" }
  New-Item -ItemType Directory -Force (Join-Path $od 'OfflineLibrary') | Out-Null
  Set-Content -Path (Join-Path $od 'OfflineLibrary\CHECKSUMS-SHA256.txt') -Value 'x  ./a' -Encoding ascii
  Chk 'needs the AI engine' @('-Only','translate','-Destination',$od)
  if(@(Get-ChildItem -LiteralPath $od -Recurse -File).Count -ne 1){ Fail '-Only translate wrote files although the AI engine is missing' }
  Write-Host '== an early stop exits 1, so install.bat does not say Done (#192)'
  $notDir = Join-Path $tmp 'not-a-folder.txt'; Set-Content -Path $notDir -Value x -Encoding ascii
  Chk 'Cannot create' @('-Destination',$notDir)
  Write-Host "Smoke test: OK (Windows $($env:PROCESSOR_ARCHITECTURE), llama.cpp $tag)"
}
finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
