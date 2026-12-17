<#
  Get-OfflineLibrary.ps1
  One-shot downloader for the Offline Emergency Library.
  Downloads: offline AI (3 models + CPU/GPU engines), GPT4All doc-Q&A, full Wikipedia
  (article text), offline US maps (OsmAnd), survival/repair/medical archives (Kiwix ZIM),
  public-domain Army field manuals + medical PDFs, the Kiwix reader, launchers, and all
  documentation (Markdown + HTML).

  Usage:
    .\Get-OfflineLibrary.ps1                      # guided: asks where to save, how much, which maps (#80)
    .\Get-OfflineLibrary.ps1 -Destination E:\     # non-interactive
    .\Get-OfflineLibrary.ps1 -Destination E:\ -Selection selection.json   # fresh install of a selection (#139)
  Everything is RESUMABLE: re-run to continue after an interruption.
#>
[CmdletBinding()]
param(
  [string]$Destination,
  [string]$Region = 'US',   # which country/region maps to download (default US). Examples:
                            #   -Region France   -Region "Germany,Austria"   -Region Europe
                            #   -Region US_texas   -Region world   (see -ListRegions)
  [switch]$ListRegions,     # print available map regions (optionally filtered by -Filter) and exit
  [string]$Filter,          # substring filter used with -ListRegions
  [switch]$Lite,            # quick start: small 4B AI chat, medical/survival references and regional maps
  [switch]$SkipWikipedia,   # Wikipedia is the biggest (~49 GB ZIM); allow skipping
  [switch]$SkipMaps,        # OsmAnd maps (~17 GB for US); allow skipping
  [switch]$SkipModels,      # the large AI chat models (~9 GB)
  [switch]$Education,        # OPT-IN: add Khan Academy (Kiwix ZIM, ~168 GB with videos)
  [string]$EduLang = 'en',   # Khan Academy language: en, es, or fr
  [switch]$Kolibri,          # OPT-IN: add the Kolibri learning app (pick subjects/low-res in-app)
  [switch]$BrowserMaps,      # OPT-IN: street maps in any web browser (US states, ~16.5 GB for all of the US)
  [switch]$ExtraZims,        # OPT-IN: add Wikivoyage travel guide + Wikibooks textbooks (Kiwix ZIM, ~5.8 GB)
  [switch]$Translate,        # OPT-IN: offline translator (the light chat's Qwen3 4B model on the AI engine; no extra download)
  [switch]$MedlinePlus,      # OPT-IN: MedlinePlus plain-language health topics (public domain, ~30 MB)
  [switch]$NoAria,           # force curl even if aria2c is installed
  [string[]]$Only,           # add just these pieces to a finished drive (#74): translate, medlineplus, extra-zims,
                             #   browser-maps, education, kolibri, wikipedia. Example: -Only translate,medlineplus
  [string]$Selection,        # fresh install from a selection file (#139) naming catalog.json ids and map regions:
                             #   {"pieces":["core","maps","medlineplus"],"regions":["US_delaware"]}
  [switch]$CheckSelection    # with -Selection: print what it would install, then stop (nothing is created)
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
# ---- -Selection: a fresh install from a selection file (#139) ----
# The file names catalog.json ids and map regions. They are turned into the switches above
# (-Lite, -Skip*, -Region, the opt-ins) and the normal install runs. Checked here, before
# anything is created or downloaded. .github/scripts/check-catalog.sh keeps $SelectPieces,
# $SelectNeeds, get-offline-library.sh and catalog.json the same.
$SelectPieces = 'core','gpt4all-repair','models','wikipedia','maps','browser-maps','education','kolibri','extra-zims','translate','medlineplus'
$SelectNeeds = @{ 'models' = 'gpt4all-repair'; 'wikipedia' = 'gpt4all-repair'; 'browser-maps' = 'maps'; 'translate' = 'core' }
# Size presets for the guided install (#80): the pieces in each one, in catalog order. They are
# the "presets" in catalog.json; .github/scripts/check-catalog.sh keeps them the same.
$PresetSmall = 'core','maps'
$PresetStandard = 'core','gpt4all-repair','models','wikipedia','maps'
$PresetEverything = 'core','gpt4all-repair','models','wikipedia','maps','browser-maps','education','kolibri','extra-zims','translate','medlineplus'
$GuideExtras = 'extra-zims','translate','medlineplus'   # the one yes/no for Small and Standard
$GuideUsGB = 16.6   # US OsmAnd maps in GB (catalog.json maps.gb_default_us): preset sizes assume US maps
$Guided = $false; $GuidedCmd = ''
function B($x){ [int][bool]$x }
function Gb($x){ ([double]$x).ToString('0.0', [cultureinfo]::InvariantCulture) }   # same text on every locale
# Resolve-Pieces pieces regions: catalog ids -> the install switches above, then print them.
# Used by -Selection (#139) and the guided install (#80), so both turn pieces into switches the
# same way. Sets $SelList and $SelSame (the switches as a command line).
function Resolve-Pieces($selP, $selR, [switch]$Quiet){
  $selP = @($selP); $selR = @($selR | Where-Object { $_ })
  $script:Lite = $selP -cnotcontains 'gpt4all-repair'
  $script:SkipModels = $selP -cnotcontains 'models'
  $script:SkipWikipedia = $selP -cnotcontains 'wikipedia'
  $script:SkipMaps = $selP -cnotcontains 'maps'
  $script:BrowserMaps = $selP -ccontains 'browser-maps'
  $script:Education = $selP -ccontains 'education'
  $script:Kolibri = $selP -ccontains 'kolibri'
  $script:ExtraZims = $selP -ccontains 'extra-zims'
  $script:Translate = $selP -ccontains 'translate'
  $script:MedlinePlus = $selP -ccontains 'medlineplus'
  $script:Region = if($selR.Count){ $selR -join ',' } else { 'US' }
  $script:SelList = (@($SelectPieces | Where-Object { $selP -ccontains $_ }) -join ' ')
  $same = @()
  if($Lite){ $same += '-Lite' } else { if($SkipModels){ $same += '-SkipModels' }; if($SkipWikipedia){ $same += '-SkipWikipedia' } }
  # quoted when it lists several: at a PowerShell prompt -Region a,b is an array and does not bind (#80)
  if($SkipMaps){ $same += '-SkipMaps' } elseif($Region -match ','){ $same += "-Region '$Region'" } else { $same += "-Region $Region" }
  if($BrowserMaps){ $same += '-BrowserMaps' }; if($Education){ $same += '-Education' }; if($Kolibri){ $same += '-Kolibri' }
  if($ExtraZims){ $same += '-ExtraZims' }; if($Translate){ $same += '-Translate' }; if($MedlinePlus){ $same += '-MedlinePlus' }
  $script:SelSame = $same -join ' '
  if($Quiet){ return }
  Write-Host "Pieces: $SelList"
  Write-Host $(if($SkipMaps){ 'Regions: (no maps)' } else { "Regions: $Region" })
  $rRegion = if($SkipMaps){ '-' } else { $Region }   # no region is resolved when maps are skipped (#167)
  Write-Host "Resolved: lite=$(B $Lite) skip-models=$(B $SkipModels) skip-wikipedia=$(B $SkipWikipedia) skip-maps=$(B $SkipMaps) region=$rRegion browser-maps=$(B $BrowserMaps) education=$(B $Education) kolibri=$(B $Kolibri) extra-zims=$(B $ExtraZims) translate=$(B $Translate) medlineplus=$(B $MedlinePlus)"
  Write-Host "Same as: $SelSame"
}
if($CheckSelection -and -not $PSBoundParameters.ContainsKey('Selection')){ Write-Host 'ERROR: -CheckSelection needs -Selection <file>.' -ForegroundColor Red; exit 1 }
$SelList = ''
if($PSBoundParameters.ContainsKey('Selection')){
  function SelFail($m){ Write-Host "ERROR: $m" -ForegroundColor Red; exit 1 }
  if($PSBoundParameters.ContainsKey('Only')){ SelFail '-Selection cannot be combined with -Only. -Only adds pieces to a finished drive; -Selection builds a new one from a selection file.' }
  if($Lite -or $SkipWikipedia -or $SkipMaps -or $SkipModels -or $Education -or $Kolibri -or $ExtraZims -or $Translate -or $MedlinePlus -or $BrowserMaps -or $PSBoundParameters.ContainsKey('Region')){
    SelFail '-Selection cannot be combined with -Lite, -Skip*, -Region or a piece switch. The selection file names the pieces and regions.' }
  if(-not $Selection){ SelFail '-Selection needs a selection file.' }
  if(-not (Test-Path -LiteralPath $Selection -PathType Leaf)){ SelFail "selection file not found: $Selection" }
  # The whole file must be exactly this shape (spaces and line breaks are ignored), so
  # nothing in it is skipped unread: {"pieces":["id",...],"regions":["name",...]}
  $selBytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Selection).ProviderPath)
  # Read as UTF-8 like bash does. Refuse UTF-16 (what Windows PowerShell 5.1 '>' / Out-File write)
  # so the same file is not accepted here but refused there (#167).
  if($selBytes.Length -ge 2 -and (($selBytes[0] -eq 0xFF -and $selBytes[1] -eq 0xFE) -or ($selBytes[0] -eq 0xFE -and $selBytes[1] -eq 0xFF))){
    SelFail "$Selection looks like UTF-16; save it as UTF-8 (both installers read the selection file as UTF-8)." }
  $sel = ([Text.Encoding]::UTF8.GetString($selBytes) -replace '^\uFEFF', '') -replace '[\t\r\n]', ' '
  # A space between two name characters is inside a name ("co re"): not a selection file.
  if($sel -match '[A-Za-z0-9_.-] +[A-Za-z0-9_.-]'){ $sel = 'bad' }
  $sel = $sel -replace ' ', ''
  $A = '\[("[A-Za-z0-9_.-]+"(,"[A-Za-z0-9_.-]+")*)?\]'
  if($sel -cnotmatch ('^\{("pieces":' + $A + '(,"regions":' + $A + ')?|"regions":' + $A + ',"pieces":' + $A + ')\}$')){
    SelFail ("$Selection is not a selection file. Expected: {""pieces"":[""core"",""maps""],""regions"":[""US_delaware""]} (regions optional). Pieces: " + ($SelectPieces -join ' ')) }
  $selP = @(([regex]::Match($sel, '"pieces":\[([^\]]*)\]').Groups[1].Value -split ',') | ForEach-Object { $_.Trim('"') } | Where-Object { $_ })
  $selR = @(([regex]::Match($sel, '"regions":\[([^\]]*)\]').Groups[1].Value -split ',') | ForEach-Object { $_.Trim('"') } | Where-Object { $_ })
  if(-not $selP.Count){ SelFail "the selection names no pieces. Pieces: $($SelectPieces -join ' ')" }
  foreach($p in $selP){ if($SelectPieces -cnotcontains $p){ SelFail "unknown piece '$p' in $Selection. Pieces: $($SelectPieces -join ' ')" } }
  if($selP -cnotcontains 'core'){ SelFail '''core'' is always installed; add "core" to the pieces.' }
  foreach($p in $selP){ $n = $SelectNeeds[$p]; if($n -and $selP -cnotcontains $n){ SelFail "'$p' needs '$n' in the same selection; add ""$n"" to the pieces." } }
  if($selR.Count -and $selP -cnotcontains 'maps'){ SelFail 'the selection lists regions but not ''maps''; add "maps" or remove the regions.' }
  Write-Host "Selection file: $Selection"
  Resolve-Pieces $selP $selR
  if($CheckSelection){ Write-Host 'Selection OK (-CheckSelection: nothing was created or downloaded).'; exit 0 }
}
if($Lite){ $SkipWikipedia = $true; $SkipModels = $true }
# ---- -Only: add pieces to a finished drive (#74) ----
# Everything else the installer does (engine, models, manuals, maps, docs) is off; only the
# named pieces run. Checked here, before anything is created or downloaded. A piece that needs
# something on the drive lists it in $PieceNeeds as @(file under OfflineLibrary, what it is
# called). When the component table (#67) lands, read both from it.
$OnlyPieces = 'translate','medlineplus','extra-zims','browser-maps','education','kolibri','wikipedia'
$PieceNeeds = @{ 'translate' = @('AI-Offline\engine\BUILD.txt','the AI engine (the translator runs on it)') }
$BmOnly = $false
if($PSBoundParameters.ContainsKey('Only')){
  $Only = @($Only | ForEach-Object { "$_" -split '[,; ]' } | Where-Object { $_ } | ForEach-Object { $_.ToLower() })
  if(-not $Only.Count){ Write-Host "ERROR: -Only needs at least one piece. Pieces: $($OnlyPieces -join ' ')" -ForegroundColor Red; exit 1 }
  if($Lite -or $SkipWikipedia -or $SkipMaps -or $SkipModels -or $Education -or $Kolibri -or $ExtraZims -or $Translate -or $MedlinePlus -or $BrowserMaps){
    Write-Host "ERROR: -Only cannot be combined with -Lite, -Skip* or a piece switch. Name the pieces after -Only instead. Pieces: $($OnlyPieces -join ' ')" -ForegroundColor Red; exit 1 }
  foreach($p in $Only){
    if($OnlyPieces -notcontains $p){ Write-Host "ERROR: unknown piece '$p'. Pieces: $($OnlyPieces -join ' ')" -ForegroundColor Red; exit 1 }
    switch($p){
      'translate'    { $Translate = $true }
      'medlineplus'  { $MedlinePlus = $true }
      'extra-zims'   { $ExtraZims = $true }
      'browser-maps' { $BrowserMaps = $true; $BmOnly = $true }
      'education'    { $Education = $true }
      'kolibri'      { $Kolibri = $true }
    }
  }
  $SkipModels = $true; $SkipMaps = $true; $SkipWikipedia = ($Only -notcontains 'wikipedia')
} else { $Only = $null }
$RepoRaw = 'https://raw.githubusercontent.com/elhajahmadj/offline-emergency-library/main'
$Continents = @('africa','asia','australia-oceania','centralamerica','europe','northamerica','southamerica')
# Common names / ISO codes -> OsmAnd region token (unknown input passes through unchanged)
$RegionAlias = @{
  'us'='US';'usa'='US';'america'='US';'united-states'='US'
  'uk'='Gb';'gb'='Gb';'gbr'='Gb';'britain'='Gb';'great-britain'='Gb';'england'='Gb';'united-kingdom'='Gb'
  'deu'='Germany';'ger'='Germany';'fra'='France';'esp'='Spain';'ita'='Italy'
  'nld'='Netherlands';'holland'='Netherlands';'che'='Switzerland';'swiss'='Switzerland'
  'aut'='Austria';'bel'='Belgium';'prt'='Portugal';'irl'='Ireland';'swe'='Sweden';'nor'='Norway'
  'dnk'='Denmark';'fin'='Finland';'pol'='Poland';'cze'='Czech-republic';'czech'='Czech-republic';'czechia'='Czech-republic';'grc'='Greece'
  'can'='Canada';'mex'='Mexico';'bra'='Brazil';'arg'='Argentina';'nzl'='New-zealand';'new-zealand'='New-zealand'
  'aus'='Australia-oceania';'australia'='Australia-oceania'   # OsmAnd splits it by state: Australia-oceania_<state>_*.obf.zip
  'jpn'='Japan';'kor'='South-korea';'korea'='South-korea';'chn'='China';'ind'='India';'idn'='Indonesia';'rus'='Russia'
  'zaf'='South-africa';'ken'='Kenya';'egy'='Egypt';'nga'='Nigeria';'tur'='Turkey';'turkiye'='Turkey'
  'sau'='Saudi-arabia';'saudi'='Saudi-arabia';'are'='United-arab-emirates';'uae'='United-arab-emirates'
}
function Resolve-RegionToken($t){ $k=$t.ToLower(); if($RegionAlias.ContainsKey($k)){ $RegionAlias[$k] } else { $t } }

# Get-Small url out [curl options]: a small file (repo files, the OsmAnd index); out '-' prints it.
# 4 tries, 3 s apart; a try with no data for a minute is cut off. Not curl's --retry, which sleeps
# as long as a server's Retry-After asks (#298, #302); --max-time does not end that sleep.
# The result is in LASTEXITCODE: 0, curl's code, or null when curl did not start (#132).
function Get-Small($url, $out, $curlOpts = @()){
  for($try = 1; ; $try++){
    $global:LASTEXITCODE = $null
    curl.exe -fLsS --speed-limit 1 --speed-time 60 @curlOpts -o $out $url
    if($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE -or $try -ge 4){ return }
    Start-Sleep -Seconds 3
  }
}

# ---------------------------------------------------------------- -ListRegions (discovery, no download)
if($ListRegions){
  $tmp = Join-Path $env:TEMP 'osmand_idx.xml'
  Get-Small 'https://download.osmand.net/get_indexes' $tmp
  # exit 1, not return: return ends the script with exit code 0 (#192)
  try { if($LASTEXITCODE -ne 0){ throw 'download failed' }; [xml]$ix = Get-Content $tmp } catch { Write-Host "Could not fetch the OsmAnd region index." -ForegroundColor Red; exit 1 }
  $maps = $ix.osmand_regions.region | Where-Object { $_.type -eq 'map' }
  if($Filter){
    Write-Host "Regions / sub-regions matching '$Filter' (pass any of these to -Region):"
    $rx = '_(' + ($Continents -join '|') + ')_\d+\.obf\.zip$'
    $maps | Where-Object { $_.name -match [regex]::Escape($Filter) } | ForEach-Object { $_.name -replace $rx,'' } | Sort-Object -Unique | ForEach-Object { Write-Host "  $_" }
  } else {
    Write-Host "Available top-level regions (pass one to -Region, e.g. -Region France):"
    $maps | ForEach-Object { ($_.name -split '_')[0] } | Group-Object | Sort-Object Name | ForEach-Object { Write-Host ("  {0,-26} {1} file(s)" -f $_.Name, $_.Count) }
    Write-Host ""
    Write-Host "Continents: $($Continents -join ', '), or 'world' for everything."
    Write-Host "To see a country's sub-regions:  -ListRegions -Filter US"
  }
  return
}

# Space estimate for the chosen flags (#68). Sizes in GB (1024^3 bytes), measured on a full
# drive; keep them the same as in get-offline-library.sh so both installers agree.
# Get-SpaceEstimate mapGB: one GB value per piece, for the switches set now. The install runs it
# once; the guided install (#80) also runs it per preset.
function Get-SpaceEstimate($mapGB){
  $est = [ordered]@{}
  if(-not $Only){ $est['core (AI engine, 4B chat and 3B reader models, medical, survival, manuals, Kiwix, phone apps)'] = 8.6 }
  if(-not $SkipModels){ $est['8B + 7B AI models'] = 8.9 }
  if((-not $Lite) -and (-not $Only)){ $est['GPT4All, iFixit, Appropedia'] = 4.5 }
  if(-not $SkipWikipedia){ $est['Wikipedia'] = 49.1 }
  if((-not $SkipMaps) -or $BmOnly){
    if(-not $SkipMaps){ $est["maps for '$Region' + desktop viewer"] = [math]::Round($mapGB + 0.7, 1) }
    if($BrowserMaps){
      $rt = @(($Region -split '[,; ]') | Where-Object { $_ } | ForEach-Object { (Resolve-RegionToken $_.Trim()).ToLower() })
      # all of the US ~15.4 GB; states ~0.4 of their OsmAnd size (#102); always + the world map
      $bm = if(@($rt | Where-Object { $_ -in 'us','world','northamerica' }).Count){ 15.4 } elseif(@($rt | Where-Object { $_.StartsWith('us_') }).Count){ 0.4 * $mapGB } else { 0 }
      $est['browser maps'] = [math]::Round($bm + 0.2, 1)
    }
  }
  if($Education){ $est['Khan Academy'] = 168 }
  if($ExtraZims){ $est['Wikivoyage + Wikibooks'] = 5.8 }
  if($Translate){ $est['translator (uses the light chat model)'] = 0 }
  if($Translate -and $Only){ $est['4B model, if the drive does not have it yet'] = 2.3 }
  if($MedlinePlus){ $est['MedlinePlus health topics'] = 0.1 }
  $est
}

# ---------------------------------------------------------------- guided install (#80)
# With no switches at all and someone at the console, ask how much to install (three size
# presets, the biggest that fits is preselected), which maps, and one yes/no; then run exactly as
# if the matching switches were given (Resolve-Pieces, as -Selection does) and print them as a
# command. Any switch turns this off, and with redirected input nothing here runs.
function Invoke-GuidedQuestions {
  # free space where the files will go (the folder may not exist yet: use its nearest parent)
  $free = $null
  try {
    $d = $Destination
    while($d -and -not (Test-Path -LiteralPath $d -PathType Container)){ $d = Split-Path $d -Parent }
    if($d){ $free = [math]::Round((Get-PSDrive (Get-Item -LiteralPath $d).PSDrive.Name).Free/1GB, 1) }
  } catch { $free = $null }
  function Size($p){ Resolve-Pieces $p @() -Quiet; [math]::Round(((Get-SpaceEstimate $GuideUsGB).Values | Measure-Object -Sum).Sum, 1) }
  function Fits($n){ ($null -ne $free) -and ($n -le $free) }
  $s1 = Size $PresetSmall; $s2 = Size $PresetStandard; $s3 = Size $PresetEverything
  $pick = 1; if(Fits $s2){ $pick = 2 }; if(Fits $s3){ $pick = 3 }
  if($null -eq $free){ $pick = 2 }
  Write-Host ''
  if($null -ne $free){ Write-Host "  Free space there: $(Gb $free) GB." } else { Write-Host '  Free space there: unknown (the folder could not be measured).' }
  Write-Host '  How much do you want to install? Sizes include the US maps.'
  Write-Host ('    1) Small       about {0,5} GB  AI chat (small model), medical, survival, Army manuals, maps' -f (Gb $s1))
  Write-Host ('    2) Standard    about {0,5} GB  Small + Wikipedia, bigger AI models, repair and DIY guides' -f (Gb $s2))
  Write-Host ('    3) Everything  about {0,5} GB  Standard + Khan Academy (168 GB), browser maps, translator,' -f (Gb $s3))
  Write-Host '                                   Wikivoyage, Wikibooks, MedlinePlus, Kolibri'
  if(($null -ne $free) -and -not (Fits $s1)){ Write-Host "  None of these fits. Pick Small, then a small map area or 'none' below." }
  while($true){
    $a = "$(Read-Host "  Choose 1, 2 or 3 [$pick]")".Trim()
    if(-not $a){ $a = "$pick"; break }; if($a -in '1','2','3'){ break }; Write-Host '  Please type 1, 2 or 3.'
  }
  $preset = $a
  $p = @(switch($preset){ '1' { $PresetSmall } '2' { $PresetStandard } default { $PresetEverything } })
  Write-Host ''
  Write-Host '  Maps: press Enter for the whole US. Or type a country, a US state or a continent'
  Write-Host "  (examples: UK, France, US_texas, Germany,Austria, Europe), or 'none' for no maps."
  while($true){
    $a = "$(Read-Host '  Maps [US]')".Trim()
    if($a -match '[^A-Za-z0-9_.,; -]'){ Write-Host "  Please use letters, numbers, '_', '-' and commas only."; continue }; break
  }
  $r = @($a -split '[,; ]' | Where-Object { $_ })
  if(($r -join ',') -in 'none','no','skip'){ $p = @($p | Where-Object { $_ -notin 'maps','browser-maps' }); $r = @() }
  elseif(($r -join ',') -eq 'us'){ $r = @() }
  if($preset -ne '3'){   # Everything has these already
    $with = Size ($p + $GuideExtras); $less = Size $p
    $more = $with - $less
    $def = if(Fits $with){ 'Y' } else { 'N' }
    Write-Host ''
    while($true){
      $a = "$(Read-Host "  Also add a translator, MedlinePlus health pages, Wikivoyage and Wikibooks (about $(Gb $more) GB)? [$def]")".Trim()
      if(-not $a){ $a = $def; break }; if($a -match '^(y|yes|n|no)$'){ break }; Write-Host '  Please type y or n.'
    }
    if($a -match '^(y|yes)$'){ $p += $GuideExtras }
  }
  # catalog order, so the Pieces line and the command are the same every time
  $sorted = @($SelectPieces | Where-Object { $p -ccontains $_ })
  Write-Host ''
  Resolve-Pieces $sorted $r
  $script:Guided = $true
  $script:GuidedCmd = ".\Get-OfflineLibrary.ps1 -Destination '$($Destination -replace "'", "''")' $SelSame"
  Write-Host ''
  Write-Host '  The same install as one command (run it next time to skip these questions):'
  Write-Host "    $GuidedCmd"
  Write-Host ''
}

# ---------------------------------------------------------------- destination
if($Lite -and -not $SkipMaps -and -not $PSBoundParameters.ContainsKey('Selection')){
  Write-Host "LITE MAP SIZE: maps for '$Region' are still included. The default US maps alone are about 17 GB." -ForegroundColor Yellow
  Write-Host '  Keep all US maps: use -Lite with no -Region (the default).'
  Write-Host '  Smaller area: use -Lite -Region US_delaware (example); sizes vary by region.'
  Write-Host '  No maps, viewer or OsmAnd app: use -Lite -SkipMaps.'
  Write-Host '  List available US sub-regions: run with -ListRegions -Filter US (then exit).'
  Write-Host '  To change this selection, cancel with Ctrl+C and re-run with the flags above.'
}
if (-not $Destination) {
  Write-Host ''
  Write-Host '  Offline Emergency Library installer' -ForegroundColor Cyan
  Write-Host '  -----------------------------------'
  $Destination = Read-Host $(if($Only){ 'Where is the drive you want to add to (the folder that holds OfflineLibrary)?' } else { 'Where would you like to save these files?' })
  # Someone just typed the destination at the console, so asking more is safe. Redirected input
  # (CI, a pipe) keeps today's behaviour. Not [Environment]::UserInteractive: it is False in an
  # ssh console, where the questions work like in bash.
  if($PSBoundParameters.Count -eq 0 -and $Destination -and -not [Console]::IsInputRedirected){ Invoke-GuidedQuestions }
}
if (-not $Destination) { Write-Host 'No destination given. Exiting.' -ForegroundColor Red; exit 1 }
$Root = Join-Path $Destination 'OfflineLibrary'
if($Only){
  # A finished drive has CHECKSUMS-SHA256.txt (the installer's last step). Never build a new one here.
  if(-not (Test-Path (Join-Path $Root 'CHECKSUMS-SHA256.txt') -PathType Leaf)){
    Write-Host "ERROR: no finished library found at $Root." -ForegroundColor Red
    Write-Host '  -Only adds to a drive the installer has already filled. Run the installer without -Only first, or fix -Destination.'
    Write-Host '  A drive made before this installer added CHECKSUMS-SHA256.txt needs one full re-run (without -Only) first.'; exit 1 }
  foreach($p in $Only){
    $need = $PieceNeeds[$p]; if(-not $need){ continue }
    if(-not (Test-Path (Join-Path $Root $need[0]) -PathType Leaf)){
      Write-Host "ERROR: '$p' needs $($need[1]), which is not on this drive (missing: $($need[0]))." -ForegroundColor Red
      Write-Host '  Nothing was downloaded. Run the installer without -Only to add it first.'; exit 1 }
  }
}
# New-Item can fail without an error (a path under a file): check the folder is there (#192).
try { New-Item -ItemType Directory -Force $Root -ErrorAction Stop | Out-Null
  if(-not (Test-Path -LiteralPath $Root -PathType Container)){ throw 'the folder was not created' } }
catch { Write-Host "Cannot create $Root : $($_.Exception.Message)" -ForegroundColor Red; exit 1 }

$Log = Join-Path $Root '_download.log'
function Log($m){ $s = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m; Add-Content $Log $s; Write-Host $s }
# Use aria2 (multi-connection, resumable) when present for a big speed-up; curl fallback.
$UseAria = (-not $NoAria) -and [bool](Get-Command aria2c -ErrorAction SilentlyContinue)
# Show a live progress meter (percent/size/speed/ETA) only when attached to a real
# console; stay quiet when output is redirected (CI/logging) so it doesn't fill with bars.
$DlTty = -not [Console]::IsOutputRedirected
# Fetch url out [-Soft]: with -Soft (an optional download) a failed download throws instead of
# ending the run, so the caller's try/catch can skip it (#272). Ctrl+C (aria2 exit 7) still stops.
function Fetch($url,$out,[switch]$Soft){
  $aria = $UseAria
  # OsmAnd's map address answers 429 to aria2 itself, even with one connection: use curl (#326).
  # A part-done aria2 file from an older run has gaps that 'curl -C -' would keep: start it over.
  if("$url" -like 'https://download.osmand.net/download.php*'){
    $aria = $false
    if(Test-Path -LiteralPath "$out.aria2"){ Remove-Item -LiteralPath $out, "$out.aria2" -Force -ErrorAction SilentlyContinue }
  }
  if($aria){
    # --summary-interval=0 always: any other value prints a 5-line block that scrolls the screen,
    # while the one-line live readout needs no flag. With no console, also turn the readout (about a
    # line a second) and the results table off; errors still print (#34).
    $ariaQuiet = if($DlTty){ @() } else { @('--show-console-readout=false', '--download-result=hide') }
    # A native program that cannot start leaves LASTEXITCODE unchanged (#132).
    $global:LASTEXITCODE = $null
    aria2c -c -x16 -s16 -k1M --max-tries=10 --retry-wait=5 --console-log-level=warn --summary-interval=0 @ariaQuiet --follow-metalink=mem --allow-overwrite=false --auto-file-renaming=false -d (Split-Path $out -Parent) -o (Split-Path $out -Leaf) $url
    if($LASTEXITCODE -eq 0 -and (Test-Path $out -PathType Leaf)){ return }
    # Stop, do not fall back to curl, on Ctrl+C (aria2 exit 7) or when aria2 left a
    # part-done file: it is preallocated with gaps, so 'curl -C -' would keep a corrupt
    # copy. aria2 resumes it from its .aria2 control file on the next run.
    if($LASTEXITCODE -eq 7 -or (Test-Path "$out.aria2")){
      if($Soft -and $LASTEXITCODE -ne 7){ throw "download stopped: $url -> $out (optional, skipped; re-run to resume)" }
      Log "ERROR: download stopped: $url -> $out. Re-run the installer to resume."
      exit 1
    }
    Log '  (aria2 failed, falling back to curl)'
  }
  $curlProg = if($DlTty){ '-#' } else { '-sS' }
  # Retry here, not with curl's --retry (#298): that one sleeps as long as the server's
  # Retry-After asks (gutenberg.org: 6 hours) and restarts a dropped download from where this
  # run began. --retry-max-time is no way out: curl 8.14.1 and 8.23.0 then exit 0 on the failed
  # download (curl/curl#23838). Each try here resumes; one with no data for 2 minutes is cut off.
  $fresh = -not ((Test-Path $out -PathType Leaf) -and (Get-Item $out).Length -gt 0)
  for($try = 2; ; $try++){
    $had = (Test-Path $out -PathType Leaf) -and (Get-Item $out).Length -gt 0
    $global:LASTEXITCODE = $null
    $code = curl.exe -fL -C - --speed-limit 1 --speed-time 120 $curlProg -w '%{http_code}' -o $out $url
    # No exit code: curl did not start (#132), so do not try again.
    if($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE -or $try -gt 11){ break }
    # Asked to resume this run's own part, but the server sent the whole file (200): start over.
    if($had -and $fresh -and "$code" -eq '200'){ Remove-Item $out -Force }
    $pause = if("$code" -eq '429'){ 60 } else { 5 }
    Log "  (download failed, try $try of 11 in $pause s)"
    Start-Sleep -Seconds $pause
  }
  if($LASTEXITCODE -ne 0 -or -not (Test-Path $out -PathType Leaf) -or (Get-Item $out).Length -eq 0){
    if($Soft){ throw "download failed: $url -> $out (optional, skipped; re-run to try again)" }
    Log "ERROR: download failed: $url -> $out. Re-run the installer to resume."
    exit 1
  }
}
function UA(){ 'Mozilla/5.0' }
# Size of a remote file in bytes after redirects ('' if the server does not say). Only a 2xx
# answer counts: an error page's or a redirect's own length is not the file's (#289). $ok starts
# true because a file:// source prints no status line.
# When HEAD gives no size (iris.who.int answers every HEAD with 500 and no length), ask for one
# byte and take the total from a 206's Content-Range ("bytes 0-0/*" gives none). A server that
# ignores Range answers 200: that gives no size, and --max-filesize 1 stops the body (--max-time
# bounds a 200 of no stated length, which an older curl does not cut off). http(s) only: a
# file:// source has no status line, and its HEAD already gives the size.
# The HEAD is cut off after 30 s too, or a server that never answers holds the run (#303).
function Remote-Size($url){
  $n = ''; $ok = $true
  foreach($l in (curl.exe -sIL --max-time 30 -A (UA) $url 2>$null)){ if("$l" -match '^HTTP/\S+\s+(\d)'){ $ok = $Matches[1] -eq '2'; $n = '' } elseif($ok -and "$l" -match '^\s*content-length:\s*(\d+)'){ $n = $Matches[1] } }
  if(-not ($n -and [int64]$n -gt 0) -and "$url" -match '^https?://'){
    $n = ''; $ok = $false; $nul = if($IsLinux -or $IsMacOS){ '/dev/null' } else { 'NUL' }
    foreach($l in (curl.exe -sL -r 0-0 --max-filesize 1 --max-time 30 -A (UA) -D - -o $nul $url 2>$null)){ if("$l" -match '^HTTP/\S+\s+(\d+)'){ $ok = $Matches[1] -eq '206'; $n = '' } elseif($ok -and "$l" -match '^\s*content-range:.*/(\d+)\s*$'){ $n = $Matches[1] } }
  }
  if($n -and [int64]$n -gt 0){ $n } else { '' }
}
# Fetch-Sized url out bytes [-Soft]: for a file whose name stays the same when the source
# publishes a new edition (#57). A file of the right size is kept. Otherwise the new
# edition goes to a part file whose name carries its size, so a re-run never resumes
# one edition into another, and it replaces the old file only once it is complete.
# With no size known (#289), a finished copy is kept and a missing one downloads whole to
# "$out.unknown.part": never a resume, which could join two editions. With -Soft, a size mismatch from the source
# changing mid-download is not fatal: it throws (caught by the optional viewer's try) so
# the run continues (#99). -Soft also reaches Fetch, so a failed download throws too (#272).
function Fetch-Sized($url,$out,$bytes,[switch]$Soft){
  if(-not $bytes){
    # Size unknown (the HEAD failed or gave no length): never resume, since the copy on the
    # drive may be an older edition (#289). Keep a finished copy; else download it whole.
    if((Test-Path $out -PathType Leaf) -and (Get-Item $out).Length -gt 0 -and -not (Test-Path "$out.aria2")){ Log "  kept: $(Split-Path $out -Leaf) (source size unknown; a re-run checks for a new edition)"; return }
    $part = "$out.unknown.part"; Remove-Item -LiteralPath $part, "$part.aria2" -Force -ErrorAction SilentlyContinue
    Fetch $url $part -Soft:$Soft
    Remove-Item -LiteralPath "$out.aria2" -Force -ErrorAction SilentlyContinue; Move-Item -LiteralPath $part -Destination $out -Force
    Get-ChildItem -Path (Split-Path $out -Parent) -Filter ((Split-Path $out -Leaf) + '.*.part') -ErrorAction SilentlyContinue |
      ForEach-Object { Remove-Item -LiteralPath $_.FullName, ($_.FullName + '.aria2') -Force -ErrorAction SilentlyContinue }
    return
  }
  if((Test-Path $out -PathType Leaf) -and -not (Test-Path "$out.aria2") -and (Get-Item $out).Length -eq [int64]$bytes){ return }
  $part = "$out.$bytes.part"
  # Compare names: FullName is the resolved path, and $out may spell the folder another way (8.3, relative, #305).
  Get-ChildItem -Path (Split-Path $out -Parent) -Filter ((Split-Path $out -Leaf) + '.*.part') -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne (Split-Path $part -Leaf) } |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath ($_.FullName + '.aria2') -Force -ErrorAction SilentlyContinue }
  if(Test-Path $out -PathType Leaf){ Log "  re-download: $(Split-Path $out -Leaf) (size on disk is not the source's $bytes bytes)" }
  Fetch $url $part -Soft:$Soft
  $got = (Get-Item $part).Length
  if($got -ne [int64]$bytes){
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath "$part.aria2" -Force -ErrorAction SilentlyContinue
    if($Soft){ throw "$(Split-Path $out -Leaf) changed on the server mid-download ($got bytes, not $bytes); the latest build was replaced. Re-run to try again; any existing copy is kept." }
    Log "ERROR: $(Split-Path $out -Leaf): got $got bytes, expected $bytes. Re-run the installer."
    exit 1
  }
  Remove-Item -LiteralPath "$out.aria2" -Force -ErrorAction SilentlyContinue
  Move-Item -LiteralPath $part -Destination $out -Force
}
# A file a publisher can replace under the same URL (PDFs, models): never resume one
# version into another (#274). One HEAD request (and a one-byte GET if it gives no size, see
# Remote-Size); with no size known, see Fetch-Sized.
function Fetch-Remote($url,$out){ Fetch-Sized $url $out (Remote-Size $url) }
if($UseAria){ Log 'Downloader: aria2 (fast, multi-connection)' } else { Log "Downloader: curl (tip: install 'aria2' for much faster downloads)" }
if($Lite -and -not $PSBoundParameters.ContainsKey('Selection') -and -not $Guided){ Log "Lite preset: small 4B AI chat, medical/survival references and maps for '$Region' (unless skipped). Size depends on region; use -Region for a small area or -SkipMaps. Re-run without -Lite to add the full library." }
if($SelList -and -not $Guided){ Log "Selection from ${Selection}: $SelList (same as: $SelSame)" }
if($Guided){ Log "Guided install: $SelList (same as: $GuidedCmd)" }
if($Only){ Log "Adding to the finished library: $($Only -join ', ') (nothing else is downloaded)" }
# Repo files fetched later (guides, map viewer, helpers) come from the commit main is on now,
# not from a main that moved during a run of several hours (#193). Falls back to main.
$repoSha = "$(Get-Small 'https://api.github.com/repos/elhajahmadj/offline-emergency-library/commits/main' '-' @('-H', 'Accept: application/vnd.github.sha', '-H', 'User-Agent: oel') 2>$null)".Trim()
if($LASTEXITCODE -eq 0 -and $repoSha -cmatch '^[0-9a-f]{40}$'){ $RepoRaw = $RepoRaw -replace '/main$', "/$repoSha"; Log "Repo files: commit $repoSha" }
else { Log 'Repo files: main (could not look up its commit)' }
# Get-RepoFile path out: one file of this repo; retries a network blip, fails on a 404 or 5xx (#193).
function Get-RepoFile($path, $out){
  Get-Small "$RepoRaw/$path" $out @('-A', (UA))
  $LASTEXITCODE -eq 0
}

# OsmAnd map files for -Region, picked now so the space estimate below knows their size.
$sel = @(); $osmErr = $null
if((-not $SkipMaps) -or $BmOnly){   # -Only browser-maps needs the sizes for its estimate, not the maps
  try{
    $idxFile = Join-Path $env:TEMP 'osmand_idx.xml'
    Get-Small 'https://download.osmand.net/get_indexes' $idxFile
    if($LASTEXITCODE -ne 0){ throw 'could not download the OsmAnd map index' }
    [xml]$idx = Get-Content $idxFile
    $allmaps = $idx.osmand_regions.region | Where-Object { $_.type -eq 'map' }
    # resolve the -Region tokens (comma/space separated) to a file set
    $tokens = ($Region -split '[,; ]') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    # The typed word decides 'continent': the Australia alias is a map-name prefix, not the continent.
    foreach($raw in $tokens){
      $t = Resolve-RegionToken $raw
      if($t -ieq 'world'){ $sel = $allmaps; break }
      elseif($Continents -contains $raw.ToLower()){ $sel += $allmaps | Where-Object { $_.name -match ('_' + [regex]::Escape($t.ToLower()) + '_') } }
      else { $sel += $allmaps | Where-Object { $_.name -match ('^' + [regex]::Escape($t) + '_') } }
    }
    $sel = @($sel | Sort-Object name -Unique)
  }catch{ $osmErr = $_.Exception.Message }
  # Maps were asked for but none matched: stop now, not after hours of other downloads (#192).
  if(-not $SkipMaps -and -not $sel.Count){
    if($osmErr -or -not $allmaps){ Log "ERROR: could not read the OsmAnd map index (download.osmand.net). Check the connection and re-run, or use -SkipMaps." }
    else { Log "ERROR: no maps matched region '$Region'. Run with -ListRegions to see valid names, or use -SkipMaps." }
    Log '  Nothing was downloaded.'; exit 1
  }
}

# Space estimate for the chosen flags (#68): Get-SpaceEstimate, defined above.
$mapGB = 0
if((-not $SkipMaps) -or $BmOnly){ $mapGB = [double](($sel | ForEach-Object { [double]$_.containerSize } | Measure-Object -Sum).Sum) / 1GB }
$est = Get-SpaceEstimate $mapGB
$estGB = [math]::Round(($est.Values | Measure-Object -Sum).Sum, 1)
# Folder bytes do not prove this selection's downloads are complete: they can be
# unrelated files, old editions, unpacked maps or preallocated partial files (#102).
$needGB = $estGB
# A network share (\\server\share) has no PSDrive, so the free space can be unknown (#276).
$freeGB = $null
try { $freeGB = [math]::Round((Get-PSDrive (Get-Item $Root).PSDrive.Name).Free/1GB,1) } catch {}
Log "Destination: $Root   (free space: $(if($null -ne $freeGB){ "$(Gb $freeGB) GB" } else { 'unknown' }))"
Log "Space estimate for this selection: about $(Gb $estGB) GB"
foreach($k in $est.Keys){ Log ("  {0,6} GB  {1}" -f (Gb $est[$k]), $k) }
if($Kolibri){ Log '     (Kolibri content is not counted: you pick it in the app)' }
if($null -ne $freeGB){
  Log "Conservative space budget: $(Gb $needGB) GB. Free: $(Gb $freeGB) GB."
  Log "Existing files are not subtracted; a re-run may need less space."
  if($needGB -gt $freeGB){
    Log "WARNING: NOT ENOUGH SPACE for the full selection. Budget about $(Gb $needGB) GB, but only $(Gb $freeGB) GB is free."
    Log '  Use a bigger drive, free up space, or choose less: -Lite, -SkipWikipedia (49 GB), -SkipModels (9 GB),'
    Log '  a smaller -Region, -SkipMaps, or leave off an opt-in.'
    # Wait for an answer when someone is at the console; with none (redirected, CI), carry on as before (#192).
    if(-not [Console]::IsInputRedirected -and [Environment]::UserInteractive){
      $ans = Read-Host 'Continue anyway? (y/N)'
      if($ans -notmatch '^\s*(y|yes)\s*$'){ Log 'Stopped: not enough space. Nothing was downloaded.'; exit 1 }
      Log "  Continuing at the user's request."
    }
  }
}

# ---------------------------------------------------------------- folder tree
$dirs = @(
 'AI-Offline','AI-Offline\engine','AI-Offline\models','AI-Offline\DocReader-GPT4All',
 'Manuals','Manuals\ArmyFieldManuals','Manuals\Repair-iFixit','Manuals\DIY-Appropedia','Manuals\Household-DIY','Manuals\Metalworking',
 'Manuals\Survival-Preparedness','Manuals\Radio-Communications','Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015','Manuals\Food-Growing',
 'Medical','Medical\WikiMed','Medical\Manuals-PDF','Medical\Natural-Medicine','Medical\Emergency-Childbirth',
 'Wikipedia','OsmAnd','Kiwix-Reader','Kiwix-Reader\app','Phone-Apps','Education'
)
if(-not $Only){ foreach($d in $dirs){ New-Item -ItemType Directory -Force (Join-Path $Root $d) | Out-Null } }

# ---------------------------------------------------------------- helpers
function Latest-Zim($dirUrl,$prefix){
  $html = curl.exe -sL -A (UA) $dirUrl
  $names = [regex]::Matches($html, [regex]::Escape($prefix)+'[^"<]*\.zim') | ForEach-Object {$_.Value} | Sort-Object -Unique
  if($names){ return ($names | Select-Object -Last 1) } else { return $null }
}
# Fetch-Zim url out: Kiwix names carry their month (name_YYYY-MM.zim). Once the newest edition
# is complete, remove older or part-done editions of the same archive in that folder (#275).
function Fetch-Zim($url,$out){
  Fetch $url $out
  $leaf = Split-Path $out -Leaf
  if($leaf -notmatch '^(.+)\d{4}-\d{2}\.zim$'){ return }
  $pre = $Matches[1]
  Get-ChildItem -LiteralPath (Split-Path $out -Parent) -File -Filter '*.zim' -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne $leaf -and $_.Name.StartsWith($pre) -and $_.Name.Substring($pre.Length) -match '^\d{4}-\d{2}\.zim$' } |
    ForEach-Object { Log "  removed old edition: $($_.Name)"; Remove-Item -LiteralPath $_.FullName, "$($_.FullName).aria2" -Force -ErrorAction SilentlyContinue }
}
function Gh-ReleaseWith($repo,$needle){
  $rels = Invoke-RestMethod "https://api.github.com/repos/$repo/releases?per_page=20" -Headers @{'User-Agent'='ps'}
  foreach($r in $rels){ if($r.assets | Where-Object { $_.name -match $needle }){ return $r } }
  return $null
}

# ================================================================ 1. AI engine
# llama.cpp for Windows, macOS and Linux, all from ONE build, so a drive made on any
# computer runs the AI on any other. Folder names match the .bat/.sh launchers below.
Log '=== [1/8] Offline AI engine (llama.cpp) for Windows, macOS and Linux ==='
$LlamaAssets = [ordered]@{ 'win-cpu-x64.zip'='x64'; 'win-cpu-arm64.zip'='arm64'; 'win-vulkan-x64.zip'='vulkan-x64'
  'macos-arm64.tar.gz'='macos-arm64'; 'macos-x64.tar.gz'='macos-x64'
  'ubuntu-x64.tar.gz'='linux-x64'; 'ubuntu-arm64.tar.gz'='linux-arm64'; 'ubuntu-vulkan-x64.tar.gz'='linux-vulkan-x64' }
# The last llama.cpp build with all 8 files. llama.cpp stopped publishing macos-x64 (Intel Macs)
# after it (ggml-org/llama.cpp#34402), so it is used when no recent build has them all.
$LlamaLastFull = 'b13171'
# Windows' own tar.exe (bsdtar) by full path, for the .tar.gz files. From Git Bash, plain
# 'tar.exe' finds Git's GNU tar, which reads 'C:\...' as a remote host and fails (#273).
$WinTar = if($env:SystemRoot -and (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\tar.exe'))){ Join-Path $env:SystemRoot 'System32\tar.exe' } else { 'tar' }
# Expand-Tgz: unpack a .tar.gz with its symlinks turned into real files. exFAT has no symlinks
# and Windows tar often cannot create them, so unpack to a temp folder, replace each link
# with a copy of its target, then copy the result onto the drive.
function Expand-Tgz($file,$dest){
  $t = Join-Path ([System.IO.Path]::GetTempPath()) ('oel-untar-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force $t, $dest | Out-Null
  try {
    $names = @(& $WinTar -tzf $file 2>$null)
    if($LASTEXITCODE -ne 0 -or $names.Count -eq 0){ throw "$(Split-Path -Leaf $file) cannot be read (tar exit $LASTEXITCODE)" }
    & $WinTar -xzf $file -C $t 2>$null
    $links = @(& $WinTar -tvzf $file | Where-Object { $_ -match '^l' -and $_ -match ' -> ' })
    for ($pass = 0; $pass -lt 5; $pass++) {          # a link can point at another link: repeat
      foreach ($l in $links) {
        $m = [regex]::Match($l, '\s(\S+) -> (\S+)$'); if (-not $m.Success) { continue }
        $lp = Join-Path $t $m.Groups[1].Value
        $tp = Join-Path (Split-Path $lp -Parent) $m.Groups[2].Value
        $item = Get-Item -LiteralPath $lp -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType) { Remove-Item -LiteralPath $lp -Force; $item = $null }
        if (-not $item -and (Test-Path -LiteralPath $tp -PathType Leaf)) { Copy-Item -LiteralPath $tp $lp }
      }
    }
    # Not the exit code: without admin rights, Windows tar exits 1 because it cannot make the
    # symlinks, and the loop above fills them in. Check every entry is on disk instead.
    $miss = @($names | Where-Object { $_ -and -not $_.EndsWith('/') -and -not (Test-Path -LiteralPath (Join-Path $t $_)) })
    if($miss.Count){ throw "$($miss.Count) of $($names.Count) entries in $(Split-Path -Leaf $file) did not unpack (first: $($miss[0]))" }
    Copy-Item (Join-Path $t '*') $dest -Recurse -Force
  } finally { Remove-Item $t -Recurse -Force -ErrorAction SilentlyContinue }
}
# Expand-Zip: unpack a .zip with Windows' own tar.exe (bsdtar), which checks every file's CRC.
# PowerShell 5.1 Expand-Archive does not, so a damaged zip of the right size unpacked silently
# (#255). A damaged zip is deleted (a re-run downloads it again) and the caller's catch logs it.
# The full path: from Git Bash, plain 'tar.exe' finds Git's GNU tar, which cannot read zips.
function Expand-Zip($file,$dest){
  $ErrorActionPreference = 'Continue'   # native stderr must not throw before the exit code is read
  $tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
  # shortcut: Windows 10 before 1803 has no tar.exe, so no CRC check there; it unpacks as before.
  if(-not (Test-Path -LiteralPath $tarExe)){ Expand-Archive -LiteralPath $file -DestinationPath $dest -Force; return }
  New-Item -ItemType Directory -Force $dest | Out-Null
  $msg = @(& $tarExe -xf $file -C $dest 2>&1)
  if($LASTEXITCODE -ne 0){
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    throw "$(Split-Path -Leaf $file) is damaged and was deleted ($($msg | Select-Object -First 1)); re-run the installer to download it again"
  }
}
if($Only){ Log 'engine: not touched (-Only)' } else {   # -Only adds pieces to a finished drive: no engine download (#74)
try{
  $rels = Invoke-RestMethod 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=20' -Headers @{'User-Agent'='ps'}
  $lt = $null
  foreach($r in @($rels)){
    $names = @($r.assets | ForEach-Object { $_.name })
    $ok = $true; foreach($x in $LlamaAssets.Keys){ if($names -notcontains "llama-$($r.tag_name)-bin-$x"){ $ok = $false; break } }
    if($ok){ $lt = $r.tag_name; break }
  }
  if(-not $lt -and @($rels).Count -gt 0){
    $lt = $LlamaLastFull; Log "engine: no recent llama.cpp build has all 8 platform files - using $lt, the last one that does"
  }
  if(-not $lt){ Log 'engine: could not read the list of llama.cpp builds from api.github.com' }
  else {
    Log "engine: llama.cpp $lt"
    $e = Join-Path $Root 'AI-Offline\engine'
    foreach($x in $LlamaAssets.Keys){
      # The build tag is in the file name: a re-run on a newer build must not resume into
      # the old build's archive (curl -C - / aria2 -c would append to it - see #35).
      $out = Join-Path $e "$lt-$x"; $dest = Join-Path $e $LlamaAssets[$x]
      Log "engine: $x"; Fetch "https://github.com/ggml-org/llama.cpp/releases/download/$lt/llama-$lt-bin-$x" $out
      if(Test-Path $dest){ Remove-Item $dest -Recurse -Force }   # fresh unpack: no files left from an older build
      try{ if($x -like '*.zip'){ Expand-Zip $out $dest } else { Expand-Tgz $out $dest } }
      catch{ Log "ERROR: could not unpack ${x} ($out): $($_.Exception.Message). Delete it and re-run."; exit 1 }
      # A damaged zip can unpack to nothing with no error on PowerShell 5.1 (#35): check the program is there.
      if(-not (Get-ChildItem -LiteralPath $dest -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'llama-cli' -or $_.Name -eq 'llama-cli.exe' } | Select-Object -First 1)){ Log "ERROR: unpacked ${x} ($out), but llama-cli is not in it. Delete it and re-run."; exit 1 }
    }
    # Archives from other builds (and the old names without a tag) are no longer needed.
    Get-ChildItem -LiteralPath $e -File | Where-Object { ($_.Name -like '*.zip' -or $_.Name -like '*.tar.gz') -and -not $_.Name.StartsWith("$lt-") } | Remove-Item -Force
    Set-Content -Path (Join-Path $e 'BUILD.txt') -Value $lt -Encoding ascii
  }
}catch{ Log "engine ERROR: $($_.Exception.Message)" }
}

# ================================================================ 2. AI models
Log '=== [2/8] AI chat models (GGUF, Q4_K_M) ==='
$models = @(
 @{n='Llama-3.2-3B-Instruct-Q4_K_M.gguf';      u='https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF/resolve/main/Llama-3.2-3B-Instruct-Q4_K_M.gguf'; big=$false}
 @{n='Meta-Llama-3.1-8B-Instruct-Q4_K_M.gguf'; u='https://huggingface.co/bartowski/Meta-Llama-3.1-8B-Instruct-GGUF/resolve/main/Meta-Llama-3.1-8B-Instruct-Q4_K_M.gguf'; big=$true}
 @{n='Qwen2.5-7B-Instruct-Q4_K_M.gguf';        u='https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF/resolve/main/Qwen2.5-7B-Instruct-Q4_K_M.gguf'; big=$true}
)
foreach($m in $models){
  if($Only){ continue }   # -Only adds pieces: the core models are not touched (#74)
  if($SkipModels -and $m.big){ Log "model (skipped): $($m.n)"; continue }
  Log "model: $($m.n)"; Fetch-Remote $m.u (Join-Path $Root "AI-Offline\models\$($m.n)")
}
# The light chat, the web UI and the translator all run Qwen3 4B (#299: fewer harmful answers than
# Llama 3.2 3B in a blind test, evaluations/issue-299). A full run always gets it; -Only translate
# gets it for a drive made before the switch. The translator adds only an interpreter prompt.
$TrModel = 'Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf'
if((-not $Only) -or $Translate){
  Log "model: $TrModel (light chat, web UI, translator)"
  Fetch-Remote "https://huggingface.co/bartowski/Qwen_Qwen3-4B-Instruct-2507-GGUF/resolve/main/$TrModel" (Join-Path $Root "AI-Offline\models\$TrModel")
}
if(-not $Translate){ Log '=== Translator not selected - add -Translate to include (no extra download: it uses the light chat model) ===' }
# Every model the installer can download, for the self-check (only files on the drive are checked).
$GgufUrls = @($models | ForEach-Object { $_.u }) + "https://huggingface.co/bartowski/Qwen_Qwen3-4B-Instruct-2507-GGUF/resolve/main/$TrModel"

# ================================================================ 3. GPT4All
Log '=== [3/8] GPT4All (offline document Q&A) ==='
if($Only){ Log 'gpt4all: not touched (-Only)' }
elseif(-not $Lite){
try{
  $rel = Gh-ReleaseWith 'nomic-ai/gpt4all' 'installer-win64-v'
  $a = $rel.assets | Where-Object { $_.name -match 'installer-win64-v.*\.exe$' -and $_.name -notmatch 'arm' } | Select-Object -First 1
  if($a){ Log "gpt4all: $($a.name)"; Fetch $a.browser_download_url (Join-Path $Root "AI-Offline\DocReader-GPT4All\$($a.name)") }
}catch{ Log "gpt4all ERROR: $($_.Exception.Message)" }
} else {
  Log 'gpt4all: skipped (lite preset)'
  @(
    'GPT4All (offline document Q&A) is NOT included in a -Lite install.',
    '',
    'This lite drive includes the source-citing manual reader:',
    '  AI-Offline\Manual-QA\START-DOCS.bat',
    'It uses the 3B model and downloaded source text. Check the original PDF before acting.',
    '',
    'To add GPT4All and its source-citing LocalDocs workflow:',
    '  - re-run the installer into this same drive WITHOUT -Lite, or',
    '  - install GPT4All from gpt4all.io while you still have internet.',
    'See HOW-TO-ASK-YOUR-DOCS.html in this folder.'
  ) | Set-Content -LiteralPath (Join-Path $Root 'AI-Offline\DocReader-GPT4All\GPT4All-NOT-INCLUDED-IN-LITE.txt') -Encoding UTF8
}

# ================================================================ 4. Kiwix reader
Log '=== [4/8] Kiwix reader (portable) ==='
if($Only){ Log 'kiwix: not touched (-Only)' } else {
try{
  $kdir = 'https://download.kiwix.org/release/kiwix-desktop/'
  $html = curl.exe -sL -A (UA) $kdir
  $zip = [regex]::Matches($html,'kiwix-desktop_windows_x64_[0-9][^"<]*\.zip') | ForEach-Object {$_.Value} | Sort-Object -Unique | Select-Object -Last 1
  if($zip){
    $out = Join-Path $Root "Kiwix-Reader\$zip"
    Log "kiwix: $zip"; Fetch ($kdir+$zip) $out
    try{ Expand-Zip $out (Join-Path $Root 'Kiwix-Reader\app') }catch{ Log "  extract failed: $($_.Exception.Message)" }
  }
}catch{ Log "kiwix ERROR: $($_.Exception.Message)" }
}

# ================================================================ 5. ZIM archives
Log '=== [5/8] Offline archives (Kiwix ZIM: repair, DIY, medical) ==='
# NOTE: the zimgit-* collections (post-disaster, water, food-preparation, knots, medicine)
# were removed in #122: they are collections of third-party PDFs with no stated license, and
# some items are all rights reserved (e.g. the SAS Survival Handbook, Foxfire). This kit only
# ships content that is free, openly licensed, or public domain. Survival/water/food/first-aid
# are covered by the Army field manuals, USDA canning guide, Appropedia, WikiMed and the
# Hesperian/WHO PDFs. A license-cleared replacement for knots is tracked in #78.
$zims = @(
 @{dir='https://download.kiwix.org/zim/ifixit/'; pre='ifixit_en_all_';            d='Manuals\Repair-iFixit'}
 @{dir='https://download.kiwix.org/zim/other/';  pre='appropedia_en_all_maxi_';   d='Manuals\DIY-Appropedia'}
 @{dir='https://download.kiwix.org/zim/wikipedia/'; pre='wikipedia_en_medicine_maxi_'; d='Medical\WikiMed'}
)
foreach($z in $zims){
  if($Only){ Log 'zim: core archives not touched (-Only)'; break }
  if($Lite -and $z.d -in @('Manuals\Repair-iFixit','Manuals\DIY-Appropedia')){ continue }
  $name = Latest-Zim $z.dir $z.pre
  if($name){ Log "zim: $name"; Fetch-Zim ($z.dir+$name) (Join-Path $Root "$($z.d)\$name") }
  else { Log "zim: NOT FOUND for prefix $($z.pre)" }
}

# ================================================================ 5b. Education (opt-in)
if($Education){
  Log "=== [5b] Education: Khan Academy (Kiwix ZIM, ~168 GB with videos, lang=$EduLang) ==="
  New-Item -ItemType Directory -Force (Join-Path $Root 'Education\KhanAcademy') | Out-Null
  $kaName = Latest-Zim 'https://download.kiwix.org/zim/other/' "khanacademy_$($EduLang)_all_"
  if($kaName){ Log "zim: $kaName"; Fetch-Zim ("https://download.kiwix.org/zim/other/$kaName") (Join-Path $Root "Education\KhanAcademy\$kaName") }
  else { Log "Khan Academy: no ZIM found for language '$EduLang' (try -EduLang en|es|fr)" }
} else { Log "=== [5b] Education (Khan Academy) not selected - add -Education to include (~168 GB) ===" }

# ================================================================ 5c. Kolibri app (opt-in)
if($Kolibri){
  Log "=== [5c] Kolibri learning app (pick subjects + low-res in-app) ==="
  $kdir = Join-Path $Root 'Education\Kolibri'; New-Item -ItemType Directory -Force $kdir | Out-Null
  $rel = Gh-ReleaseWith 'learningequality/kolibri' 'windows-setup\.exe'
  if($rel){
    foreach($p in @('windows-setup\.exe$','\.dmg$','_all\.deb$','\.pex$')){
      $a = $rel.assets | Where-Object { $_.name -match $p } | Select-Object -First 1
      if($a){ Log "kolibri: $($a.name)"; Fetch $a.browser_download_url (Join-Path $kdir $a.name) }
    }
    $apk = $rel.assets | Where-Object { $_.name -match 'universal\.apk$' } | Select-Object -First 1
    if($apk){ New-Item -ItemType Directory -Force (Join-Path $Root 'Phone-Apps') | Out-Null; Log "kolibri apk: $($apk.name)"; Fetch $apk.browser_download_url (Join-Path $Root "Phone-Apps\$($apk.name)") }
  } else { Log 'Kolibri: no release found' }
} else { Log "=== [5c] Kolibri not selected - add -Kolibri to include ===" }

# ================================================================ 5d. Extra archives (opt-in)
# Wikivoyage (travel guide, ~1.1 GB) + Wikibooks (open textbooks, ~4.7 GB), both CC BY-SA.
# WikiHow is not included: download.kiwix.org no longer publishes it.
if($ExtraZims){
  Log '=== [5d] Extra archives: Wikivoyage + Wikibooks (Kiwix ZIM, ~5.8 GB) ==='
  $extra = @(
   @{dir='https://download.kiwix.org/zim/wikivoyage/'; pre='wikivoyage_en_all_maxi_'; d='Extra-Archives\Wikivoyage'}
   @{dir='https://download.kiwix.org/zim/wikibooks/';  pre='wikibooks_en_all_maxi_';  d='Extra-Archives\Wikibooks'}
  )
  foreach($z in $extra){
    New-Item -ItemType Directory -Force (Join-Path $Root $z.d) | Out-Null
    $name = Latest-Zim $z.dir $z.pre
    if($name){ Log "zim: $name"; Fetch-Zim ($z.dir+$name) (Join-Path $Root "$($z.d)\$name") }
    else { Log "zim: NOT FOUND for prefix $($z.pre)" }
  }
} else { Log "=== [5d] Extra archives (Wikivoyage + Wikibooks) not selected - add -ExtraZims to include (~5.8 GB) ===" }

# ================================================================ 5e. MedlinePlus (opt-in)
# Plain-language health topic summaries (English + Spanish) from the US National Library of
# Medicine's daily XML file: public domain. Only the summaries: the MedlinePlus encyclopedia
# (A.D.A.M.) and drug pages (ASHP) are copyrighted, so the Kiwix MedlinePlus ZIM is not used.
# The XML goes inside one offline page (medlineplus\MedlinePlus.html) that lists and searches it.
if($MedlinePlus){
  Log '=== [5e] MedlinePlus health topics (public domain, ~30 MB) ==='
  $md = Join-Path $Root 'Medical\MedlinePlus'; New-Item -ItemType Directory -Force $md | Out-Null
  $mx = [regex]::Matches((curl.exe -sL -A (UA) 'https://medlineplus.gov/xml.html' | Out-String), 'mplus_topics_\d{4}-\d{2}-\d{2}\.xml') | ForEach-Object {$_.Value} | Sort-Object -Unique | Select-Object -Last 1
  if($mx){
    $xf = Join-Path $md $mx
    Log "medlineplus: $mx"; Fetch "https://medlineplus.gov/xml/$mx" $xf
    $xt = [System.IO.File]::ReadAllText($xf, [System.Text.Encoding]::UTF8)
    # '</script' would end the data block early; real topic XML never has it (all HTML is escaped).
    if(-not $xt.StartsWith('<?xml', [StringComparison]::Ordinal) -or -not $xt.Contains('<health-topics') -or $xt -match '(?i)</script'){
      Remove-Item -LiteralPath $xf -Force; Log "ERROR: $mx is not MedlinePlus topic XML (removed). Re-run the installer."; exit 1 }
    $sd = if($PSScriptRoot){$PSScriptRoot}else{(Get-Location).Path}
    $lp = Join-Path $sd 'medlineplus\MedlinePlus.html'; $tpl = Join-Path $md '_MedlinePlus.html'
    if(Test-Path $lp){ Copy-Item $lp $tpl -Force }
    elseif(-not (Get-RepoFile 'medlineplus/MedlinePlus.html' $tpl)){ Log 'ERROR: download failed: medlineplus/MedlinePlus.html'; exit 1 }
    $page = [System.IO.File]::ReadAllText($tpl, [System.Text.Encoding]::UTF8)
    $mark = '<script type="text/xml" id="data"></script>'
    if(-not $page.Contains($mark)){ Log 'ERROR: medlineplus/MedlinePlus.html has no data marker. Re-run the installer.'; exit 1 }
    if(-not $xt.EndsWith("`n")){ $xt += "`n" }  # match the Bash awk splice, which always ends the data with a newline
    $out = Join-Path $md 'MedlinePlus-Health-Topics.html'
    [System.IO.File]::WriteAllText($out, $page.Replace($mark, '<script type="text/xml" id="data">' + $xt + '</script>'), [System.Text.UTF8Encoding]::new($false))
    # The page holds all the data: drop the XML (and any older day's copy) and the template.
    Get-ChildItem -LiteralPath $md -File | Where-Object { $_.Name -like 'mplus_topics_*' -or $_.Name -eq '_MedlinePlus.html' } | Remove-Item -Force
    Log ("medlineplus: Medical\MedlinePlus\MedlinePlus-Health-Topics.html ({0:N0} MB)" -f ((Get-Item $out).Length/1MB))
  } else { Log 'medlineplus: NOT FOUND (no topic file listed on medlineplus.gov/xml.html)' }
} else { Log '=== [5e] MedlinePlus health topics not selected - add -MedlinePlus to include (~30 MB) ===' }

# ================================================================ 6. PDFs (Internet Archive)
Log '=== [6/8] Public-domain manuals (PDF) ==='
$pdfs = @(
 @{id='fm-21-76-us-army-survival-manual';                    n='FM 21-76 Army Survival Manual.pdf';               d='Manuals\ArmyFieldManuals'}
 @{id='fm-3-05.70-survival-2002';                            n='FM 3-05.70 Survival (2002).pdf';                  d='Manuals\ArmyFieldManuals'}
 @{id='105-page-survival-field-manual';                      n='105-Page Survival Field Manual.pdf';              d='Manuals\ArmyFieldManuals'}
 @{id='UsArmyFirstAidManualFm4-25.11';                       n='FM 4-25.11 First Aid.pdf';                        d='Manuals\ArmyFieldManuals'}
 @{id='Survival-FirstAidForSoldiers-AFieldManual';           n='Survival and First Aid for Soldiers.pdf';         d='Manuals\ArmyFieldManuals'}
 @{id='use-and-care-of-hand-tools-and-measuring-tools-1983'; n='TM 9-243 Use and Care of Hand Tools.pdf';         d='Manuals\ArmyFieldManuals'}
 @{id='fm-5-426-carpentry-1995';                             n='FM 5-426 Carpentry.pdf';                          d='Manuals\ArmyFieldManuals'}
 @{id='tm-9-8000-principles-of-automotive-vehicles-1985';    n='TM 9-8000 Principles of Automotive Vehicles.pdf'; d='Manuals\ArmyFieldManuals'}
 @{id='u-s-army-guide-to-rigging';                           n='FM 5-125 Army Guide to Rigging.pdf';              d='Manuals\ArmyFieldManuals'}
 @{id='fm-90-3-desert-operations-1993';                      n='FM 90-3 Desert Operations.pdf';                   d='Manuals\ArmyFieldManuals'}
 @{id='tm-10-412-armed-forces-recipe-service-2003';          n='TM 10-412 Armed Forces Recipe Service.pdf';       d='Manuals\ArmyFieldManuals'}
 @{id='FM2110MCRP411.1DFieldHygieneAndSanitation';           n='FM 21-10 Field Hygiene and Sanitation.pdf';       d='Manuals\ArmyFieldManuals'}
 @{id='armyfm5428concreteandmasonry';                        n='FM 5-428 Concrete and Masonry.pdf';               d='Manuals\ArmyFieldManuals'}
 @{id='TM5-295';                                             n='TM 5-295 Water Supply and Water Purification.pdf'; d='Manuals\ArmyFieldManuals'}
 # More public-domain US Army manuals (#130): navigation, engineering and cold-weather survival.
 @{id='FM3-25x26';                                           n='FM 3-25.26 Map Reading and Land Navigation.pdf';  d='Manuals\ArmyFieldManuals'}
 @{id='fm-31-70-basic-cold-weather-manual-1968';             n='FM 31-70 Basic Cold Weather Manual (1968).pdf';   d='Manuals\ArmyFieldManuals'}
 @{id='where-there-is-no-doctor';                            n='Where There Is No Doctor.pdf';                    d='Medical\Manuals-PDF'}
 @{id='where-there-is-no-dentist-web-full-book';             n='Where There Is No Dentist.pdf';                   d='Medical\Manuals-PDF'}
 # Caring for the sick at home when help is delayed (public domain; #130). Historical -- NOT current medical advice; see Medical\READ-ME-FIRST
 @{id='personalhygiene01lippgoog';                           n='Personal Hygiene and Home Nursing (Lippitt 1919).pdf'; d='Medical\Manuals-PDF'}
 # Advanced care when help is delayed: USUHS + Henry M. Jackson Foundation, 2025, CC BY-NC-SA 4.0 (not public domain)
 @{u='https://www.usuhs.edu/sites/default/files/2025-09/Layperson%27s_Guide_to_Prolonged_Casualty_Care_090825_ACC.pdf'; n='A Practical Guide to Prolonged Casualty Care (USUHS-HJF 2025).pdf'; d='Medical\Manuals-PDF'}
 # WHO childbirth references (CC BY-NC-SA 3.0 IGO); citations, audience and update cautions in Medical/READ-ME-FIRST.
 @{u='https://iris.who.int/server/api/core/bitstreams/3bda1306-da5d-487d-b2ad-aff995112a7a/content'; n='WHO Managing Complications in Pregnancy and Childbirth 2017.pdf'; d='Medical\Manuals-PDF'}
 @{u='https://iris.who.int/server/api/core/bitstreams/12fdb499-733d-4614-aafc-88dcbbb3c829/content'; n='WHO Recommendations on Maternal Health 2025.pdf'; d='Medical\Manuals-PDF'}
 # USDA Complete Guide to Home Canning (AIB 539, revised 2015; US-government work): 8 official PDFs from the USDA-funded NCHFP
 @{u='https://nchfp.uga.edu/papers/guide/INTRO_HomeCanrev0715.pdf'; n='0 Introduction.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE01_HomeCan_rev0715.pdf'; n='1 Principles of Home Canning.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE02_HomeCan_rev0715.pdf'; n='2 Fruit and Fruit Products.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE03_HomeCan_rev0715.pdf'; n='3 Tomatoes and Tomato Products.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE04_HomeCan_rev0715.pdf'; n='4 Vegetables and Vegetable Products.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE05_HomeCan_rev0715.pdf'; n='5 Poultry, Red Meats, and Seafoods.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE06_HomeCan_rev0715.pdf'; n='6 Fermented Foods and Pickled Vegetables.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 @{u='https://nchfp.uga.edu/papers/guide/GUIDE07_HomeCan_rev0715.pdf'; n='7 Jams and Jellies.pdf'; d='Manuals\Food-Preservation\USDA-Complete-Guide-to-Home-Canning-2015'}
 # Canning, Freezing, Storing Garden Produce (USDA Agriculture Information Bulletin 410; US-government work, public domain)
 @{id='canningfreezings00unit';                              n='USDA Canning, Freezing, Storing Garden Produce (AIB 410).pdf'; d='Manuals\Food-Preservation'}
 # Preserving meat without refrigeration and making dairy (public domain; #130)
 @{id='CAT87202084';                                         n='Meat on the Farm - Butchering, Curing and Keeping (USDA Farmers Bulletin 183, 1903).pdf'; d='Manuals\Food-Preservation'}
 @{u='https://archive.org/download/cu31924001396047/cu31924001396047.pdf'; n='Cheese Making (Decker 1913).pdf'; d='Manuals\Food-Preservation'}
 # Survival & preparedness (public domain)
 @{id='FemaEmergencyHandbook-areYouReady';                   n='FEMA Are You Ready - Citizen Preparedness.pdf';    d='Manuals\Survival-Preparedness'}
 @{id='knotssplicesrope00verr';                              n='Knots, Splices and Rope Work (Verrill).pdf';       d='Manuals\Survival-Preparedness'}
 @{u='https://www.epa.gov/sites/default/files/2017-09/documents/emergency_disinfection_of_drinking_water_sept2017.pdf'; n='EPA Emergency Disinfection of Drinking Water.pdf'; d='Manuals\Survival-Preparedness'}
 # Hunting with the Bow and Arrow, Saxton Pope (1923; public domain): making and shooting bows, hunting game
 @{id='hunting-with-the-bow-and-arrow';                       n='Hunting with the Bow and Arrow (Pope 1923).pdf';   d='Manuals\Survival-Preparedness'}
 # Live off the land: fishing, trapping and outdoor living (public domain; #130).
 @{id='bookofcampingwoo01keph';                              n='The Book of Camping and Woodcraft (Kephart 1910).pdf'; d='Manuals\Survival-Preparedness'}
 @{id='deadfalls-and-snares-by-a.-r.-harding-1907';          n='Deadfalls and Snares (Harding 1907).pdf';          d='Manuals\Survival-Preparedness'}
 @{id='baitanglingforco00rhearich';                          n='Bait Angling for Common Fishes (Rhead 1907).pdf';  d='Manuals\Survival-Preparedness'}
 # Finding wild food: Useful Wild Plants of the United States and Canada (Saunders 1920; public domain). Pin the exact .pdf by direct link (this item also carries a larger _bw.pdf; #184). IDENTIFY WITH CERTAINTY BEFORE EATING -- see Manuals\READ-ME-FIRST
 @{u='https://archive.org/download/cu31924001786965/cu31924001786965.pdf'; n='Useful Wild Plants of the United States and Canada (Saunders 1920).pdf'; d='Manuals\Survival-Preparedness'}
 # Household do-it-yourself from common materials (public domain). Dated; some projects unsafe by modern standards -- see Manuals\READ-ME-FIRST
 @{id='boymechanicthing01unse';                              n='The Boy Mechanic Vol 1 - 700 Things to Do (1913).pdf'; d='Manuals\Household-DIY'}
 # Old household self-reliance skills from common materials (public-domain classics; #130): a practical-recipes encyclopedia, farm/home devices, soap making and home leather tanning
 @{id='cu31924089480218';                                     n='Household Discoveries - Encyclopaedia of Practical Recipes (Morse 1909).pdf'; d='Manuals\Household-DIY'}
 # Handy Farm Devices: Library of Congress colour scan, pinned by direct link (item also has a _bw.pdf; #184)
 @{u='https://archive.org/download/handyfarmdevices00cobl/handyfarmdevices00cobl.pdf'; n='Handy Farm Devices and How to Make Them (Cobleigh 1910).pdf'; d='Manuals\Household-DIY'}
 @{id='soap-making-manual-a-practical-handbook-edgar-george-thomssen'; n='Soap-Making Manual (Thomssen 1922).pdf'; d='Manuals\Household-DIY'}
 @{id='CAT87202829';                                          n='Home Tanning of Leather and Small Fur Skins (USDA Farmers Bulletin 1334, 1923).pdf'; d='Manuals\Household-DIY'}
 # Household food and clothing skills (public domain; #130): baking bread at home, and sewing/mending
 @{id='CAT87202530';                                         n='Bread and Bread Making in the Home (USDA Farmers Bulletin 807, 1917).pdf'; d='Manuals\Household-DIY'}
 @{u='https://archive.org/download/goodwinscoursein00good/goodwinscoursein00good.pdf'; n='Goodwins Course in Sewing - Practical Instruction in Needlework (1910).pdf'; d='Manuals\Household-DIY'}
 # Metalworking trades (public domain; #130): welding, forging and machine-shop work.
 @{id='TM9-237';                                             n='TM 9-237 Welding Theory and Application.pdf';      d='Manuals\Metalworking'}
 @{id='practicalblacksm00rich';                              n='Practical Blacksmithing (1888).pdf';               d='Manuals\Metalworking'}
 @{id='textbookofelemen00smitrich';                          n='Elements of Machine Work (1910).pdf';              d='Manuals\Metalworking'}
 # Natural-medicine historical references (public domain; historical, NOT current medical advice -- see Medical\READ-ME-FIRST)
 @{id='kingsamericandis01kinguoft';                          n='Kings American Dispensatory Vol 1.pdf';            d='Medical\Natural-Medicine'}
 @{id='kingsamericandis02kinguoft';                          n='Kings American Dispensatory Vol 2.pdf';            d='Medical\Natural-Medicine'}
 @{id='53357467.6000.emory.edu';                             n='Culpepers Complete Herbal.pdf';                    d='Medical\Natural-Medicine'}
 # Food growing & raising animals (public-domain classics; #130). Core skills timeless; some pest/chemical advice is dated.
 @{u='https://archive.org/download/productiveveget00lloy/productiveveget00lloy.pdf'; n='Productive Vegetable Growing (Lloyd 1918).pdf'; d='Manuals\Food-Growing'}
 @{id='productivepoult02lewigoog';                           n='Productive Poultry Husbandry (Lewis 1913).pdf';    d='Manuals\Food-Growing'}
 @{u='https://archive.org/download/cu31924003227729/cu31924003227729.pdf'; n='Langstroth on the Hive and the Honey-Bee (1904).pdf'; d='Manuals\Food-Growing'}
 # Keeping animals healthy (public domain; #130): common livestock and poultry diseases, for a remote setting without a vet
 @{id='specialreporton00unit';                              n='Special Report on Diseases of Cattle (USDA 1923).pdf'; d='Manuals\Food-Growing'}
 @{u='https://archive.org/download/specialreportond00pear/specialreportond00pear.pdf'; n='Special Report on Diseases of the Horse (USDA 1907).pdf'; d='Manuals\Food-Growing'}
 @{id='cu31924003709270';                                   n='Poultry Diseases - Causes, Symptoms and Treatment (Wortley 1919).pdf'; d='Manuals\Food-Growing'}
)
foreach($p in $pdfs){
  if($Only){ Log 'pdf: manuals not touched (-Only)'; break }
  try{
    if($p.u){ $url = $p.u } else {   # direct link, or an archive.org item
      $meta = curl.exe -sL "https://archive.org/metadata/$($p.id)" -A (UA) | ConvertFrom-Json
      $f = $meta.files | Where-Object {$_.name -match '\.pdf$' -and $_.name -notmatch '_text\.pdf$'} | Sort-Object {[double]$_.size} -Descending | Select-Object -First 1
      $url = if($f){ "https://archive.org/download/$($p.id)/$([uri]::EscapeDataString($f.name))" } else { $null }
    }
    if($url){
      $out = Join-Path $Root "$($p.d)\$($p.n)"
      Log "pdf: $($p.n)"
      Fetch-Remote $url $out   # exits on a missing or empty file
      $fs = New-Object IO.FileStream($out,'Open'); $b = New-Object byte[] 4; [void]$fs.Read($b,0,4); $fs.Close()
      if(-not ([System.Text.Encoding]::ASCII.GetString($b) -eq '%PDF')){ Log "  ERROR: $($p.n) not a valid PDF (removed)"; Remove-Item $out -Force; exit 1 }
    } else { Log "pdf: NO PDF for $($p.id)" }
  }catch{ Log "pdf ERROR $($p.n): $($_.Exception.Message)" }
}

# Emergency Childbirth (US Office of Civil Defense + Public Health Service; US-government work,
# public domain). Project Gutenberg #26923 e-text (HTML + figures), header kept. Opens offline in a browser.
function Html-Ok($f){   # a whole HTML page?
  if(-not (Test-Path -LiteralPath $f -PathType Leaf)){ return $false }
  $t = [IO.File]::ReadAllText($f); ($t -match '<html') -and ($t -match '</html>')
}
function Html-Imgs($f){ [regex]::Matches([IO.File]::ReadAllText($f),'src="images/([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique }
# Get-HtmlDoc baseurl htmlfile localname destdir: an HTML page + every images/<file> it links, so it
# opens fully offline in a browser. Its host can be down for days (#298): what cannot be downloaded
# is logged and skipped, and the self-check names it. A whole page on the drive is replaced only by
# another whole page.
function Get-HtmlDoc($base,$file,$name,$dir){
  $out = Join-Path $dir $name
  Log "html: $name"
  $n = Remote-Size "$base/$file"
  if(-not (Html-Ok $out) -or ($n -and (Get-Item -LiteralPath $out).Length -ne [int64]$n)){
    $new = "$out.new"
    Remove-Item -LiteralPath $new, "$new.aria2" -Force -ErrorAction SilentlyContinue
    $got = $false
    try{ Fetch "$base/$file" $new -Soft; $got = Html-Ok $new }catch{ Log "  $($_.Exception.Message)" }
    if($got){ Move-Item -LiteralPath $new -Destination $out -Force }
    else {
      Remove-Item -LiteralPath $new, "$new.aria2" -Force -ErrorAction SilentlyContinue
      Log "  note: could not download $name (skipped, any copy on the drive is kept; re-run to try again)"
      if(-not (Html-Ok $out)){ return }
    }
  }
  $imgs = @(Html-Imgs $out)
  if($imgs){ New-Item -ItemType Directory -Force (Join-Path $dir 'images') | Out-Null }
  foreach($im in $imgs){
    try{ Fetch-Sized "$base/images/$im" (Join-Path $dir "images\$im") (Remote-Size "$base/images/$im") -Soft }
    catch{ Log "  $($_.Exception.Message)"; Log "  note: could not download images/$im of $name (skipped; re-run to try again)"; return }
  }
}
if(-not $Only){ Get-HtmlDoc 'https://www.gutenberg.org/cache/epub/26923' 'pg26923-images.html' 'Emergency Childbirth (US Civil Defense).html' (Join-Path $Root 'Medical\Emergency-Childbirth') }

# ================================================================ 7. Wikipedia + Maps
if(-not $SkipWikipedia){
  Log '=== [7/8] Wikipedia (full, no images - Kiwix ZIM, ~49 GB) ==='
  New-Item -ItemType Directory -Force (Join-Path $Root 'Wikipedia') | Out-Null
  $wk = Latest-Zim 'https://download.kiwix.org/zim/wikipedia/' 'wikipedia_en_all_nopic_'
  if($wk){ Log "zim: $wk"; Fetch-Zim ("https://download.kiwix.org/zim/wikipedia/$wk") (Join-Path $Root "Wikipedia\$wk") }
  else { Log 'Wikipedia: ZIM not found' }
} else { Log '=== [7/8] Wikipedia SKIPPED ===' }

if(-not $SkipMaps){
  Log "=== [8/8] Offline maps (OsmAnd) - region: $Region ==="
  try{
    if($osmErr){
      Log "osmand ERROR: $osmErr"
    } elseif(-not $sel){
      Log "osmand: no maps matched region '$Region'. Run with -ListRegions to see valid names. Skipping maps."
    } else {
      $mb = ($sel | Measure-Object -Property size -Sum).Sum
      Log ("osmand: {0} map files for '{1}' (~{2:N1} GB download)" -f $sel.Count, $Region, ($mb/1024))
      if($mb -gt 40000){ Log ("WARNING: that's ~{0:N0} GB of maps - make sure you have room (and time)." -f ($mb/1024)) }
      # OsmAnd republishes maps under the same name: the index's containerSize (bytes)
      # tells a current copy from an older edition (#57).
      foreach($r in $sel){
        $out = Join-Path $Root "OsmAnd\$($r.name)"
        Fetch-Sized "https://download.osmand.net/download.php?standard=yes&file=$($r.name)" $out $r.containerSize
      }
    }
    # OffRoad draws the maps at every zoom level and asks for this world map on first start.
    # It is small, region-independent, and also usable by the Android app.
    $world = 'World_basemap_mini_2.obf.zip'
    $worldPath = Join-Path $Root "OsmAnd\$world"
    $worldRow = $idx.osmand_regions.region | Where-Object { $_.name -eq $world } | Select-Object -First 1
    if((-not $BmOnly) -and -not (Test-Path $worldPath) -and $worldRow){
      Log "osmand: $world (world basemap for the desktop viewer)"
      # optional: a failed download skips it and the run goes on, like bash's ( ... ) || true (#272)
      try{ Fetch-Sized "https://download.osmand.net/download.php?standard=yes&file=$world" $worldPath $worldRow.containerSize -Soft }catch{ Log "  note: $($_.Exception.Message)" }
    } elseif((-not $BmOnly) -and -not (Test-Path $worldPath)) {
      Log "osmand note: $world is not in the current index; skipping the optional basemap."
    }
  }catch{ Log "osmand ERROR: $($_.Exception.Message)" }
} else { Log '=== [8/8] Maps SKIPPED ===' }

# ---------------- desktop map viewer (use the maps on a PC, no phone needed) -----------
if(-not $SkipMaps){
  Log '=== [8b] Desktop map viewers (OffRoad + OsmAndMapCreator + portable Java) ==='
  $mvd = Join-Path $Root 'OsmAnd\MapViewer-Desktop'
  New-Item -ItemType Directory -Force $mvd,(Join-Path $mvd 'app') | Out-Null
  try{
    $mc = Join-Path $mvd 'OsmAndMapCreator.zip'
    Log 'mapviewer: OsmAndMapCreator'
    # "latest" URLs keep their file name across new editions: fetch by remote size (#57)
    $mcu = 'https://download.osmand.net/latest-night-build/OsmAndMapCreator-main.zip'
    # Each download gets its own try, so a rebuilt-nightly soft failure keeps any existing copy,
    # logs a note like bash, and still lets the other download run (#179).
    $gotViewer = $true
    try{ Fetch-Sized $mcu $mc (Remote-Size $mcu) -Soft }catch{ Log "  note: $($_.Exception.Message)"; $gotViewer = $false }
    if($gotViewer){
      # unpack to a new folder; replace the working viewer only if the unpack worked.
      # (An unpack can "succeed" on a damaged zip with 0 files, so check the file.)
      $appNew = Join-Path $mvd 'app.new'
      if(Test-Path $appNew){ Remove-Item $appNew -Recurse -Force }
      try{ Expand-Zip $mc $appNew }catch{ Log "  extract failed: $($_.Exception.Message)" }
      # if the zip nested everything in a single subfolder, pull it up to \app.new
      if((Test-Path $appNew) -and -not (Test-Path (Join-Path $appNew 'OsmAndMapCreator.bat'))){
        $inner = Get-ChildItem $appNew -Directory | Select-Object -First 1
        if($inner -and (Test-Path (Join-Path $inner.FullName 'OsmAndMapCreator.bat'))){
          Get-ChildItem $inner.FullName -Force | Move-Item -Destination $appNew -Force
        }
      }
      if(Test-Path (Join-Path $appNew 'OsmAndMapCreator.bat')){
        $app = Join-Path $mvd 'app'; if(Test-Path $app){ Remove-Item $app -Recurse -Force }
        Move-Item $appNew $app
      } else {
        Remove-Item $appNew -Recurse -Force -ErrorAction SilentlyContinue
        Log '  mapviewer ERROR: could not unpack OsmAndMapCreator.zip (old viewer kept). Delete it and re-run.'
      }
    }
    $jz = Join-Path $mvd 'jre.zip'
    Log 'mapviewer: portable Java runtime'
    $jru = 'https://api.adoptium.net/v3/binary/latest/21/ga/windows/x64/jre/hotspot/normal/eclipse'
    $gotJava = $true
    try{ Fetch-Sized $jru $jz (Remote-Size $jru) -Soft }catch{ Log "  note: $($_.Exception.Message)"; $gotJava = $false }
    if($gotJava){
      $tmp = Join-Path $mvd '_jre_tmp'
      if(Test-Path $tmp){ Remove-Item $tmp -Recurse -Force }
      try{ Expand-Zip $jz $tmp }catch{ Log "  extract failed: $($_.Exception.Message)" }
      $jreSrc = Get-ChildItem $tmp -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
      if($jreSrc -and (Test-Path (Join-Path $jreSrc.FullName 'bin\java.exe'))){
        $jreDst = Join-Path $mvd 'jre'
        if(Test-Path $jreDst){ Remove-Item $jreDst -Recurse -Force }
        Move-Item $jreSrc.FullName $jreDst
      } else { Log '  mapviewer ERROR: could not unpack jre.zip (old Java kept). Delete it and re-run.' }
      Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    # OffRoad is a cross-platform OsmAnd-format viewer: it renders the .obf files locally
    # on Windows and macOS too, which the bundled OsmAndMapCreator cannot (#107).
    $orc = Join-Path $mvd 'OffRoad.zip'
    $oru = 'https://master.dl.sourceforge.net/project/offroadosm/OffRoad_Unstable/0.6-beta2/OffRoad-bin-0.6-beta2.zip'
    Log 'mapviewer: OffRoad 0.6-beta2'
    $gotOffroad = $true
    try{ Fetch-Sized $oru $orc 41634058 -Soft }catch{ Log "  note: $($_.Exception.Message)"; $gotOffroad = $false }
    if($gotOffroad){
      $offNew = Join-Path $mvd 'offroad.new'
      if(Test-Path $offNew){ Remove-Item $offNew -Recurse -Force }
      try{ Expand-Zip $orc $offNew }catch{ Log "  extract failed: $($_.Exception.Message)" }
      if(Test-Path (Join-Path $offNew 'OffRoad.jar')){
        $offDst = Join-Path $mvd 'offroad'
        if(Test-Path $offDst){ Remove-Item $offDst -Recurse -Force }
        Move-Item $offNew $offDst
      } else {
        Remove-Item $offNew -Recurse -Force -ErrorAction SilentlyContinue
        Log '  mapviewer ERROR: could not unpack OffRoad.zip (old viewer kept). Delete it and re-run.'
      }
    }
  }catch{ Log "mapviewer ERROR: $($_.Exception.Message)" }

  # helper: unzip the downloaded .obf.zip map files into an \obf folder the viewer can read
  $prep = @'
$ErrorActionPreference='Stop'
$maps = Split-Path -Parent $PSScriptRoot      # ...\OsmAnd
$obf  = Join-Path $maps 'obf'
New-Item -ItemType Directory -Force $obf | Out-Null
$zips = Get-ChildItem (Join-Path $maps '*.obf.zip') -ErrorAction SilentlyContinue
$i=0
foreach($z in $zips){
  $i++
  $target = Join-Path $obf ($z.Name -replace '\.zip$','')
  $stamp = "$target.sha256"
  $fingerprint = (Get-FileHash -LiteralPath $z.FullName -Algorithm SHA256).Hash
  if(-not (Test-Path -LiteralPath $target -PathType Leaf) -or
     -not (Test-Path -LiteralPath $stamp -PathType Leaf) -or
     (Get-Content -LiteralPath $stamp -TotalCount 1) -ne $fingerprint){
    Write-Host ("[{0}/{1}] unzipping {2}" -f $i,$zips.Count,$z.Name)
    $stage = Join-Path $obf ('.prepare-' + [guid]::NewGuid().ToString('N'))
    try{
      New-Item -ItemType Directory $stage | Out-Null
      # Windows' tar.exe checks every file's CRC; PowerShell 5.1 Expand-Archive does not (#255)
      $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
      if(Test-Path -LiteralPath $tar){
        $err = & { $ErrorActionPreference = 'Continue'; & $tar -xf $z.FullName -C $stage 2>&1 }
        if($LASTEXITCODE -ne 0){ throw "$($z.Name) is damaged ($(@($err)[0])). Delete it and run the installer again." }
      } else { Expand-Archive -LiteralPath $z.FullName -DestinationPath $stage -Force }
      $unpacked = Join-Path $stage (Split-Path -Leaf $target)
      if(-not (Test-Path -LiteralPath $unpacked -PathType Leaf)){ throw 'Archive does not contain the expected map.' }
      Move-Item -LiteralPath $unpacked -Destination $target -Force
      Set-Content -LiteralPath $stamp -Value $fingerprint -Encoding ascii
    }finally{ Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
  }
}
Write-Host "Maps ready in: $obf"
'@
  Set-Content -Path (Join-Path $mvd 'prepare-maps.ps1') -Value $prep -Encoding utf8

  $mvbat = @"
@echo off
setlocal
title Offline Maps on PC - OsmAndMapCreator
cd /d "%~dp0"
set "JAVA_HOME=%~dp0jre"
set "PATH=%~dp0jre\bin;%PATH%"
rem Started from PowerShell 7, Windows PowerShell would load its modules and fail (#117).
set "PSModulePath="
echo Preparing map files for desktop viewing (first run can take several minutes)...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0prepare-maps.ps1"
if errorlevel 1 exit /b 1
echo.
echo Launching the desktop map viewer...
echo In the app, your maps are the .obf files in the  OsmAnd\obf  folder.
echo.
echo If the map area stays BLANK: on Windows this viewer draws online map tiles, not the
echo drive's maps, so it is blank with no internet (issue 15). Offline:
echo   - best: use the browser maps - run  Maps-Browser\OPEN-MAPS.bat  (if you built the
echo     drive with -BrowserMaps; US street maps, work with no internet), or
echo   - use the maps on an Android phone/tablet (see OsmAnd\HOW-TO-VIEW-MAPS.html).
cd /d "%~dp0app"
call OsmAndMapCreator.bat
pause
"@
  Set-Content -Path (Join-Path $mvd 'VIEW-MAPS-ON-PC.bat') -Value $mvbat -Encoding ascii

  $offbat = @"
@echo off
setlocal
title Offline Maps on PC - OffRoad
cd /d "%~dp0"
set "JAVA_HOME=%~dp0jre"
set "PATH=%~dp0jre\bin;%PATH%"
rem Started from PowerShell 7, Windows PowerShell would load its modules and fail (#117).
set "PSModulePath="
echo Preparing map files for offline viewing (first run can take several minutes)...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0prepare-maps.ps1"
if errorlevel 1 goto :failed
set "OFFROAD_HOME=%LOCALAPPDATA%\OfflineLibrary-OffRoad"
if not exist "%OFFROAD_HOME%\.OffRoad" mkdir "%OFFROAD_HOME%\.OffRoad"
if not exist "%OFFROAD_HOME%\.OffRoad\offroad.properties" type nul > "%OFFROAD_HOME%\.OffRoad\offroad.properties"
rem Keep the junction on local NTFS so exFAT libraries work; recreate it after moves.
rmdir "%OFFROAD_HOME%\.OffRoad\maps" >nul 2>&1
mklink /J "%OFFROAD_HOME%\.OffRoad\maps" "%~dp0..\obf" >nul
if errorlevel 1 goto :link_failed
if not exist "%~dp0offroad\OffRoad.jar" goto :viewer_missing
set "JAVA=%~dp0jre\bin\java.exe"
if not exist "%JAVA%" set "JAVA=java"
echo Launching the OffRoad map viewer (fully offline)...
"%JAVA%" "-Duser.home=%OFFROAD_HOME%" "-Dcom.sun.xml.bind.v2.bytecode.ClassTailor.noOptimize=true" -jar "%~dp0offroad\OffRoad.jar"
pause
exit /b

:failed
echo ERROR: could not prepare the map files.
pause
exit /b 1

:link_failed
echo ERROR: could not link the map folder for OffRoad.
pause
exit /b 1

:viewer_missing
echo ERROR: OffRoad viewer is missing. Re-run the installer.
pause
exit /b 1
"@
  Set-Content -Path (Join-Path $mvd 'VIEW-MAPS-OFFLINE.bat') -Value $offbat -Encoding ascii
}

# ================================================================ 8c. Browser maps (opt-in)
# Street maps in any web browser on Windows, macOS and Linux - no app, no Java. Protomaps
# state maps made by Project NOMAD (MIT; map data (c) OpenStreetMap contributors, ODbL),
# NOMAD's style/fonts/symbols, the MapLibre GL JS viewer (BSD-3) and Caddy (Apache-2.0) as a
# local web server. NOMAD has US states only; any region also gets a low-detail world map.
if(((-not $SkipMaps) -or $BmOnly) -and $BrowserMaps){
  Log '=== [8c] Browser maps (Project NOMAD / Protomaps + MapLibre + Caddy) ==='
  $mb = Join-Path $Root 'Maps-Browser'
  foreach($d in 'pmtiles','viewer\lib','server'){ New-Item -ItemType Directory -Force (Join-Path $mb $d) | Out-Null }
  $nm = 'https://github.com/Crosstalk-Solutions/project-nomad-maps/raw/refs/heads/master'
  try{
    # which states: US / world / northamerica = all; Us_<state>[_<area>] = that state
    $want = @(($Region -split '[,; ]') | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object {
      $t = (Resolve-RegionToken $_).ToLower()
      if(@('us','world','northamerica') -contains $t){ 'ALL' } elseif($t.StartsWith('us_')){ $t.Substring(3).Replace('-','_') }
    })
    $names = @((Invoke-RestMethod 'https://api.github.com/repos/Crosstalk-Solutions/project-nomad-maps/contents/pmtiles' -Headers @{'User-Agent'='ps'}) |
      ForEach-Object { $_.name } | Where-Object { $_ -cmatch '^[a-z_-]+_\d{4}-\d{2}\.pmtiles$' } | Sort-Object)
    # newest file per map (names end _YYYY-MM.pmtiles); the world map first so states draw over it
    $list = @()
    foreach($g in ($names | Group-Object { $_ -replace '_\d{4}-\d{2}\.pmtiles$','' } | Sort-Object Name)){
      $r = $g.Name
      $keep = $r.StartsWith('global')
      foreach($w in $want){ if($w -eq 'ALL' -or $w -eq $r -or $w.StartsWith($r + '_')){ $keep = $true } }
      if($keep){ $list += ($g.Group | Sort-Object | Select-Object -Last 1) }
    }
    $list = @($list | Where-Object { $_.StartsWith('global') }) + @($list | Where-Object { -not $_.StartsWith('global') })
    $ns = @($list | Where-Object { -not $_.StartsWith('global') }).Count
    if($ns -eq 0){ Log "browser maps: no US state in region '$Region' (these maps cover the US) - adding the world map only" }
    Log "browser maps: $($list.Count) map files ($ns US states)"
    $ok = @()
    foreach($fn in $list){
      $out = Join-Path $mb "pmtiles\$fn"
      Log "map: $fn"; Fetch "$nm/pmtiles/$fn" $out
      # no published fingerprints: check the PMTiles header (the file starts with "PMTiles")
      $hdr = ''; if(Test-Path $out){ $fs = [System.IO.File]::OpenRead($out); $buf = New-Object byte[] 7; [void]$fs.Read($buf,0,7); $fs.Close(); $hdr = [System.Text.Encoding]::ASCII.GetString($buf) }
      if($hdr -eq 'PMTiles'){ $ok += $fn } else { Log "  WARN: $fn is not a PMTiles file (removed) - run again"; Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue }
    }
    if($ok.Count){ [System.IO.File]::WriteAllText((Join-Path $mb 'regions.json'), ('[' + (($ok | ForEach-Object { '"' + $_ + '"' }) -join ',') + "]`n"), [System.Text.UTF8Encoding]::new($false)) }
    # map style, fonts and symbols (one archive, no symlinks inside)
    $ba = Join-Path $mb 'base-assets.tar.gz'; Fetch-Sized "$nm/base-assets.tar.gz" $ba (Remote-Size "$nm/base-assets.tar.gz")   # same name on every update (#57)
    $new = Join-Path $mb 'assets-new'; if(Test-Path $new){ Remove-Item $new -Recurse -Force }; New-Item -ItemType Directory -Force $new | Out-Null
    & $WinTar -xzf $ba -C $new 2>$null
    if(Test-Path (Join-Path $new 'tozip\nomad-base-styles.json')){
      $old = Join-Path $mb 'assets'; if(Test-Path $old){ Remove-Item $old -Recurse -Force }
      Move-Item (Join-Path $new 'tozip') $old
    } else { Log '  WARN: could not unpack the map style and fonts (base-assets.tar.gz)' }
    Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue
    # map viewer libraries (pinned versions). unpkg often answers a resume request with the
    # whole file (200, not 206), so 'curl -C -' on a copy already here fails (56) and the re-run
    # stops (#101). The files are small: fetch a fresh copy each run, then swap it in.
    foreach($u in 'maplibre-gl@4.7.1/dist/maplibre-gl.js','maplibre-gl@4.7.1/dist/maplibre-gl.css','pmtiles@4.4.0/dist/pmtiles.js'){
      $f = Join-Path $mb ('viewer\lib\' + (Split-Path $u -Leaf)); $n = "$f.new"
      Remove-Item -LiteralPath $n, "$n.aria2" -Force -ErrorAction SilentlyContinue; Fetch "https://unpkg.com/$u" $n
      if((Test-Path -LiteralPath $n) -and (Select-String -LiteralPath $n -Pattern 'maplibregl|pmtiles' -Quiet)){ Move-Item -LiteralPath $n -Destination $f -Force }
      else { Log "  WARN: $(Split-Path $u -Leaf) did not download (old copy kept, if any)"; Remove-Item -LiteralPath $n -Force -ErrorAction SilentlyContinue }
    }
    # Caddy web server for every platform (one release); folder = <os>-<arch>
    $crel = Invoke-RestMethod 'https://api.github.com/repos/caddyserver/caddy/releases/latest' -Headers @{'User-Agent'='ps'}
    foreach($ck in 'windows_amd64.zip','windows_arm64.zip','mac_arm64.tar.gz','mac_amd64.tar.gz','linux_amd64.tar.gz','linux_arm64.tar.gz'){
      $a = $crel.assets | Where-Object { $_.name -like "*_$ck" } | Select-Object -First 1
      if(-not $a){ Log "  WARN: caddy $ck not in the latest Caddy release"; continue }
      $dir = ($ck -replace '\.(zip|tar\.gz)$','') -replace '_','-'
      $out = Join-Path $mb "server\$($a.name)"; $dest = Join-Path $mb "server\$dir"
      Log "caddy: $($a.name)"; Fetch $a.browser_download_url $out
      if(Test-Path $dest){ Remove-Item $dest -Recurse -Force }; New-Item -ItemType Directory -Force $dest | Out-Null   # keeps Caddy's LICENSE (Apache-2.0)
      # Caddy archives have no symlinks, so tar's exit code is the check (#273)
      try{ if($ck -like '*.zip'){ Expand-Zip $out $dest } else { $err = @(& $WinTar -xzf $out -C $dest 2>&1); if($LASTEXITCODE -ne 0){ throw "tar exit ${LASTEXITCODE}: $($err | Select-Object -First 1)" } } }catch{ Log "  WARN: could not unpack ${ck}: $($_.Exception.Message)" }
    }
    # viewer page + OPEN-MAPS launchers: from the repo (local clone, else GitHub). The .bat gets
    # Windows line ends and the .sh Unix line ends, whatever the source had.
    $sd = if($PSScriptRoot){$PSScriptRoot}else{(Get-Location).Path}
    foreach($f in 'index.html','OPEN-MAPS.sh','OPEN-MAPS.bat'){
      $lp = Join-Path $sd "maps-viewer\$f"; $tmp = Join-Path $mb "_$f"
      if(Test-Path $lp){ Copy-Item $lp $tmp -Force }
      elseif(-not (Get-RepoFile "maps-viewer/$f" $tmp)){ Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue; Log "ERROR: download failed: maps-viewer/$f. Re-run the installer."; exit 1 }
    }
    Move-Item (Join-Path $mb '_index.html') (Join-Path $mb 'viewer\index.html') -Force
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $sh = [System.IO.File]::ReadAllText((Join-Path $mb '_OPEN-MAPS.sh')).Replace("`r`n","`n")
    [System.IO.File]::WriteAllText((Join-Path $mb 'OPEN-MAPS.sh'), $sh, $utf8)
    $bat = [System.IO.File]::ReadAllText((Join-Path $mb '_OPEN-MAPS.bat')).Replace("`r`n","`n").Replace("`n","`r`n")
    [System.IO.File]::WriteAllText((Join-Path $mb 'OPEN-MAPS.bat'), $bat, $utf8)
    Remove-Item (Join-Path $mb '_OPEN-MAPS.sh'),(Join-Path $mb '_OPEN-MAPS.bat') -Force
    Log 'browser maps: run Maps-Browser\OPEN-MAPS (.bat on Windows, .sh on macOS/Linux)'
  }catch{ Log "browser maps ERROR: $($_.Exception.Message)" }
} else {
  Log "=== [8c] Browser maps not selected - add -BrowserMaps to include (~16.5 GB for the US) ==="
  if(-not $SkipMaps){ Log "  Tip (Windows): run OsmAnd\MapViewer-Desktop\VIEW-MAPS-OFFLINE.bat for offline maps on this PC, any region. Browser maps remain optional US street detail." }
}

# ================================================================ phone apps
Log '=== Phone apps (port the library to a phone) ==='
$pa = Join-Path $Root 'Phone-Apps'
if($Only){ Log 'phone apps: not touched (-Only)' } else {
New-Item -ItemType Directory -Force $pa | Out-Null
# Kiwix for Android — reads ALL the .zim archives (Wikipedia, medical, repair, survival)
try{
  $kr = Invoke-RestMethod 'https://api.github.com/repos/kiwix/kiwix-android/releases/latest' -Headers @{'User-Agent'='ps'}
  $ka = $kr.assets | Where-Object { $_.name -match 'universal-standalone\.apk$' } | Select-Object -First 1
  if(-not $ka){ $ka = $kr.assets | Where-Object { $_.name -match '\.apk$' } | Select-Object -First 1 }
  if($ka){ Log "phone app: Kiwix ($($ka.name))"; Fetch $ka.browser_download_url (Join-Path $pa $ka.name) }
}catch{ Log "kiwix apk ERROR: $($_.Exception.Message)" }
}
# OsmAnd for Android — offline maps (only if maps were downloaded)
if(-not $SkipMaps){
  try{
    $api = Invoke-RestMethod 'https://f-droid.org/api/v1/packages/net.osmand.plus' -Headers @{'User-Agent'='ps'}
    $vc = $api.suggestedVersionCode
    Log "phone app: OsmAnd~ (net.osmand.plus_$vc)"
    Fetch "https://f-droid.org/repo/net.osmand.plus_$vc.apk" (Join-Path $pa "OsmAnd-$vc.apk")
  }catch{ Log "osmand apk ERROR: $($_.Exception.Message)" }
}

# ================================================================ launchers
Log '=== Writing launchers (.bat + .sh) ==='
function WriteBat($path,$text){ Set-Content -Path $path -Value $text -Encoding ascii }
$ao = Join-Path $Root 'AI-Offline'
if(-not $Only){   # -Only writes just the launchers of the piece it adds (#74)
WriteBat (Join-Path $ao 'CHAT-3B-light.bat') @"
@echo off
title Offline AI - Qwen3 4B (light)
cd /d "%~dp0"
echo Warning: this AI can give wrong or dangerous advice, for example on carbon monoxide, insulin or heat stroke.
echo In an emergency, call your local emergency number. For anything safety-critical, follow the bundled manuals.
"%~dp0engine\x64\llama-cli.exe" -m "%~dp0models\Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf" -c 4096
pause
"@
if(-not $Lite -and -not $SkipModels){
WriteBat (Join-Path $ao 'CHAT-8B-smart.bat') @"
@echo off
title Offline AI - Llama 3.1 8B (smart)
cd /d "%~dp0"
echo Warning: this AI can give wrong or dangerous advice, for example on carbon monoxide, insulin or heat stroke.
echo In an emergency, call your local emergency number. For anything safety-critical, follow the bundled manuals.
"%~dp0engine\x64\llama-cli.exe" -m "%~dp0models\Meta-Llama-3.1-8B-Instruct-Q4_K_M.gguf" -c 4096
pause
"@
WriteBat (Join-Path $ao 'CHAT-GPU-Qwen7B.bat') @"
@echo off
title Offline AI - Qwen2.5 7B (GPU)
cd /d "%~dp0"
echo If this errors with out-of-memory, your GPU is too small - change -ngl 99 to a lower
echo number (e.g. -ngl 20) or use a CPU launcher instead.
echo Warning: this AI can give wrong or dangerous advice, for example on carbon monoxide, insulin or heat stroke.
echo In an emergency, call your local emergency number. For anything safety-critical, follow the bundled manuals.
"%~dp0engine\vulkan-x64\llama-cli.exe" -m "%~dp0models\Qwen2.5-7B-Instruct-Q4_K_M.gguf" -c 4096 -ngl 99
pause
"@
}
WriteBat (Join-Path $ao 'WEB-UI.bat') @"
@echo off
title Offline AI - Web UI
cd /d "%~dp0"
echo When it says "server listening", open a browser to http://127.0.0.1:8080
echo Warning: this AI can give wrong or dangerous advice, for example on carbon monoxide, insulin or heat stroke.
echo In an emergency, call your local emergency number. For anything safety-critical, follow the bundled manuals.
"%~dp0engine\x64\llama-server.exe" -m "%~dp0models\Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf" -c 4096 --host 127.0.0.1 --port 8080 --cors-origins localhost
pause
"@
}

# .sh launchers for macOS / Linux: same text as get-offline-library.sh writes (LF line ends,
# UTF-8 without BOM). Each one picks the engine folder for the computer it runs on.
$ShTemplate = @'
#!/usr/bin/env bash
# Offline AI (macOS / Linux). Uses the engine folder for this computer.
DIR="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) P=macos-arm64 ;;
  Darwin-*) P=macos-x64 ;;
  Linux-aarch64|Linux-arm64) P=linux-arm64 ;;
  *) P=linux-x64 ;;
esac
[ "__GPU__" = 1 ] && [ "$P" = linux-x64 ] && P=linux-vulkan-x64
BIN="$(find "$DIR/engine/$P" -name __TOOL__ -type f 2>/dev/null | head -n1)"
[ -z "$BIN" ] && { echo "AI engine for this computer not found: $DIR/engine/$P"; exit 1; }
chmod +x "$BIN" 2>/dev/null
LIBDIR="$(dirname "$BIN")"
export LD_LIBRARY_PATH="$LIBDIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" DYLD_LIBRARY_PATH="$LIBDIR${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
echo "__NOTE__"
echo "Warning: this AI can give wrong or dangerous advice, for example on carbon monoxide, insulin or heat stroke."
echo "In an emergency, call your local emergency number. For anything safety-critical, follow the bundled manuals."
exec "$BIN" -m "$DIR/models/__MODEL__" __ARGS__
'@
function WriteSh($name,$tool,$model,$gpu,$argv,$note){
  $t = $ShTemplate.Replace("`r`n","`n").Replace('__TOOL__',$tool).Replace('__MODEL__',$model).Replace('__GPU__',$gpu).Replace('__ARGS__',$argv).Replace('__NOTE__',$note)
  if(-not $t.EndsWith("`n")){ $t += "`n" }
  [System.IO.File]::WriteAllText((Join-Path $ao $name), $t, [System.Text.UTF8Encoding]::new($false))
}
if(-not $Only){
WriteSh 'chat-3B-light.sh'   'llama-cli'    'Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf' '0' '-c 4096' 'Offline AI - Qwen3 4B (light). Ctrl+C to quit.'
if(-not $Lite -and -not $SkipModels){
WriteSh 'chat-8B-smart.sh'   'llama-cli'    'Meta-Llama-3.1-8B-Instruct-Q4_K_M.gguf' '0' '-c 4096' 'Offline AI - Llama 3.1 8B (smart). Ctrl+C to quit.'
WriteSh 'chat-GPU-Qwen7B.sh' 'llama-cli'    'Qwen2.5-7B-Instruct-Q4_K_M.gguf'        '1' '-c 4096 -ngl 99' 'Offline AI - Qwen2.5 7B on the GPU (Metal on a Mac, Vulkan on Linux).'
}
WriteSh 'web-ui.sh'          'llama-server' 'Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf' '0' '-c 4096 --host 127.0.0.1 --port 8080 --cors-origins localhost' "Open http://127.0.0.1:8080 when it says 'server is listening'."
}
if($Translate){
# Same text as get-offline-library.sh. No batch special characters in the prompt or notes.
$TrPrompt = 'You are an interpreter between two people. Their first message names two languages: reply only with Ready. After that, for every message: if it is written in the first language, translate it into the second language; if it is written in the second language, translate it into the first language. Never repeat a message in the language it was written in. Write only the translation, with no notes. Keep names, numbers, doses and times exactly as written.'
$TrArgs = '-c 4096 --temp 0.2 -sys "' + $TrPrompt + '"'
WriteBat (Join-Path $ao 'TRANSLATE.bat') @"
@echo off
title Offline translator - Qwen3 4B
cd /d "%~dp0"
echo Offline translator. First type the two languages, for example: English and Spanish. Then type what to translate.
echo Check anything about medicine, doses or safety by translating it back. Use short, simple sentences.
echo Warning: this AI can give wrong or dangerous advice, for example on carbon monoxide, insulin or heat stroke.
echo In an emergency, call your local emergency number. For anything safety-critical, follow the bundled manuals.
"%~dp0engine\x64\llama-cli.exe" -m "%~dp0models\$TrModel" $TrArgs
pause
"@
WriteSh 'translate.sh' 'llama-cli' $TrModel '0' $TrArgs 'Offline translator. First type the two languages, for example: English and Spanish. Check anything about medicine, doses or safety by translating it back. Ctrl+C to quit.'
# Flat UI defaults, verified against llama.cpp b12110 settings-keys.constants.ts.
# The prompt contains no JSON escapes. Keep it shared with the tested CLI.
$utf8 = [System.Text.UTF8Encoding]::new($false)
[System.IO.File]::WriteAllText((Join-Path $ao 'translate-webui.json'), ('{"systemMessage":"' + $TrPrompt + '","temperature":0.2,"useHuggingFaceHub":false,"enableDiscoverModels":false}' + "`n"), $utf8)
$browserSh = @'
#!/usr/bin/env bash
# Offline translator in llama.cpp's bundled browser UI.
DIR="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) P=macos-arm64 ;;
  Darwin-*) P=macos-x64 ;;
  Linux-aarch64|Linux-arm64) P=linux-arm64 ;;
  *) P=linux-x64 ;;
esac
BIN="$(find "$DIR/engine/$P" -name llama-server -type f 2>/dev/null | head -n1)"
[ -n "$BIN" ] || { echo "Translator server missing: $DIR/engine/$P. Re-run the installer."; exit 1; }
[ -s "$DIR/models/__MODEL__" ] || { echo "Translator model missing. Re-run the installer with --translate."; exit 1; }
[ -s "$DIR/translate-webui.json" ] || { echo "Missing translate-webui.json. Re-run the installer with --translate."; exit 1; }
command -v curl >/dev/null || { echo "The browser translator needs curl. Install curl or use translate.sh."; exit 1; }
case "$P" in macos-*) OPENER=open ;; *) OPENER=xdg-open ;; esac
command -v "$OPENER" >/dev/null || { echo "The browser translator needs $OPENER and a desktop browser. Use translate.sh instead."; exit 1; }
chmod +x "$BIN" 2>/dev/null
LIBDIR="$(dirname "$BIN")"
export LD_LIBRARY_PATH="$LIBDIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" DYLD_LIBRARY_PATH="$LIBDIR${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
LOG="$(mktemp "${TMPDIR:-/tmp}/oel-translator.XXXXXX")" || exit 1
PID=
cleanup(){
  if [ -n "$PID" ]; then kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; fi
  rm -f "$LOG"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
URL=http://127.0.0.1:8087
ALIAS="oel-translator-$$-$(date +%s)"
echo "Starting offline translator (up to 120 seconds). Ctrl+C stops the server."
"$BIN" -m "$DIR/models/__MODEL__" -c 4096 -ngl 0 --temp 0.2 --offline --host 127.0.0.1 --port 8087 --cors-origins localhost --alias "$ALIAS" --webui-config-file "$DIR/translate-webui.json" >"$LOG" 2>&1 &
PID=$!
READY=0
SECONDS=0
for ((attempt=0; attempt<120 && SECONDS<120; attempt++)); do
  kill -0 "$PID" 2>/dev/null || break
  # A response from an occupied port must never open an unrelated service.
  if curl --noproxy '*' -fsS --max-time 1 "$URL/v1/models" 2>/dev/null | grep -qE '"id"[[:space:]]*:[[:space:]]*"'"$ALIAS"'"'; then
    kill -0 "$PID" 2>/dev/null && READY=1
    break
  fi
  sleep 1
done
if [ "$READY" != 1 ]; then
  cat "$LOG"
  if kill -0 "$PID" 2>/dev/null; then
    echo "Translator did not start within 120 seconds. Check port 8087, available RAM and the engine version (b12110 or compatible)."
  else
    wait "$PID" 2>/dev/null; SRC=$?; PID=
    echo "The translator server stopped right after it started (exit code $SRC). The log is above. If it says it could not bind, another program is using port 8087."
  fi
  exit 1
fi
echo "Opening $URL. First send the two languages, for example: English and Spanish."
echo "Use a private browser window for sensitive conversations. Closing the tab does not stop the server."
"$OPENER" "$URL" >/dev/null 2>&1 || echo "Could not open the browser. Open $URL manually."
wait "$PID"; RC=$?
PID=
[ "$RC" = 0 ] || cat "$LOG"
exit "$RC"
'@
[System.IO.File]::WriteAllText((Join-Path $ao 'translate-browser.sh'), ($browserSh.Replace("`r`n","`n").Replace('__MODEL__',$TrModel) + "`n"), $utf8)
$browserCommand = @'
#!/usr/bin/env bash
cd "$(dirname "$0")" || exit 1
bash ./translate-browser.sh
RC=$?
read -r -p "Press Return to close this window. "
exit "$RC"
'@
[System.IO.File]::WriteAllText((Join-Path $ao 'translate-browser.command'), ($browserCommand.Replace("`r`n","`n") + "`n"), $utf8)
if(Get-Command chmod -ErrorAction SilentlyContinue){ & chmod +x (Join-Path $ao 'translate-browser.command') }
WriteBat (Join-Path $ao 'TRANSLATE-BROWSER.bat') @'
@echo off
setlocal
title Offline translator - browser
rem Started from PowerShell 7, Windows PowerShell would load its modules and fail (#117).
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0translate-browser.ps1"
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
'@
$browserPs = @'
# Offline translator in llama.cpp's bundled browser UI. Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
$server = $null
$logs = @()
try {
  $arch = if($env:PROCESSOR_ARCHITEW6432){ $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
  $p = if($arch -eq 'ARM64'){ 'arm64' } else { 'x64' }
  $bin = Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot "engine\$p") -Filter llama-server.exe -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
  if(-not $bin){ throw "Translator server missing: engine\$p. Re-run the installer." }
  $model = Join-Path $PSScriptRoot 'models\__MODEL__'
  $config = Join-Path $PSScriptRoot 'translate-webui.json'
  if(-not (Test-Path -LiteralPath $model -PathType Leaf)){ throw 'Translator model missing. Re-run the installer with -Translate.' }
  if(-not (Test-Path -LiteralPath $config -PathType Leaf)){ throw 'Missing translate-webui.json. Re-run the installer with -Translate.' }
  $id = 'oel-translator-' + [guid]::NewGuid().ToString('N')
  $logs = @((Join-Path ([IO.Path]::GetTempPath()) "$id.out"), (Join-Path ([IO.Path]::GetTempPath()) "$id.err"))
  $url = 'http://127.0.0.1:8087'
  Write-Host 'Starting offline translator (up to 120 seconds). Ctrl+C stops the server.'
  $argv = "-m `"$model`" -c 4096 -ngl 0 --temp 0.2 --offline --host 127.0.0.1 --port 8087 --cors-origins localhost --alias $id --webui-config-file `"$config`""
  $server = Start-Process -FilePath $bin.FullName -ArgumentList $argv -WorkingDirectory $bin.DirectoryName -NoNewWindow -PassThru -RedirectStandardOutput $logs[0] -RedirectStandardError $logs[1]
  $timer = [Diagnostics.Stopwatch]::StartNew()
  $ready = $false
  for($attempt = 0; $attempt -lt 120 -and $timer.Elapsed.TotalSeconds -lt 120; $attempt++){
    if($server.HasExited){ break }
    try {
      $request = [Net.HttpWebRequest]::Create("$url/v1/models")
      $request.Proxy = $null
      $request.Timeout = 1000
      $request.ReadWriteTimeout = 1000
      $response = $request.GetResponse()
      try {
        $reader = New-Object IO.StreamReader($response.GetResponseStream())
        try { $models = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
        if($models.data.id -contains $id -and -not $server.HasExited){ $ready = $true; break }
      } finally { $response.Dispose() }
    } catch [Net.WebException] {
      if($_.Exception.Response){ $_.Exception.Response.Dispose() }
    }
    Start-Sleep -Milliseconds 1000
  }
  if(-not $ready){
    if($server.HasExited){ throw "The translator server stopped right after it started (exit code $($server.ExitCode)). The log is below. If it says it could not bind, another program is using port 8087. On Windows, security software or Smart App Control can block llama-server.exe or its DLLs." }
    throw 'Translator did not start within 120 seconds. Check port 8087, available RAM and the engine version (b12110 or compatible).'
  }
  Write-Host "Opening $url. First send the two languages, for example: English and Spanish."
  Write-Host 'Use a private browser window for sensitive conversations. Closing the tab does not stop the server.'
  try { Start-Process $url } catch { Write-Host "Could not open the browser. Open $url manually." }
  [void](Read-Host 'Press Enter here to stop the translator')
} catch {
  Write-Host $_.Exception.Message
  foreach($log in $logs){ if(Test-Path -LiteralPath $log){ Get-Content -LiteralPath $log -Tail 30 } }
  exit 1
} finally {
  if($server -and -not $server.HasExited){ Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server.WaitForExit() }
  foreach($log in $logs){ Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue }
}
'@
[System.IO.File]::WriteAllText((Join-Path $ao 'translate-browser.ps1'), ($browserPs.Replace("`r`n","`n").Replace('__MODEL__',$TrModel).Replace("`n","`r`n") + "`r`n"), $utf8)
}

# ================================================================ documentation
Log '=== Documentation (Markdown + HTML) ==='
# doc source: local .\docs if present (repo clone), else download pre-rendered files from GitHub raw
$scriptDir = if($PSScriptRoot){$PSScriptRoot}else{(Get-Location).Path}
$localDocs = Join-Path $scriptDir 'docs'
# Byte-for-byte copy so UTF-8 (em dashes, emoji) is never re-encoded/garbled.
function PlaceDoc($srcName,$destPath,$title){
  $base = $srcName -replace '\.md$',''
  foreach($ext in '.md','.html'){
    $dest = "$destPath$ext"
    $lp = Join-Path $localDocs ($base + $ext)
    if(Test-Path $lp){ Copy-Item $lp $dest -Force }
    elseif(-not (Get-RepoFile "docs/$base$ext" $dest)){ Log "ERROR: documentation download failed: $base$ext"; exit 1 }
  }
}
if($Only){
  Log 'docs: already on the drive (not placed again by -Only)'
  # -Only writes just the piece it adds, including that piece's own guide (#152).
  if($Only -contains 'translate'){ PlaceDoc 'HOW-TO-TRANSLATE.md' (Join-Path $Root 'AI-Offline\HOW-TO-TRANSLATE') 'Offline translator - How To'; Log 'docs: refreshed HOW-TO-TRANSLATE for -Only translate' }
} else {
PlaceDoc 'START-HERE.md'            (Join-Path $Root 'START-HERE')                                  'Offline Emergency Kit - Start Here'
PlaceDoc 'I-NEED-TO.md'             (Join-Path $Root 'I-NEED-TO')                                   'I need to - Emergency Quick Index'
PlaceDoc 'EMERGENCY-ESSENTIALS.md'  (Join-Path $Root 'EMERGENCY-ESSENTIALS')                        'Emergency essentials - print this one page'
PlaceDoc 'POWER-AND-DEVICES.md'     (Join-Path $Root 'POWER-AND-DEVICES')                           'Power and devices'
PlaceDoc 'HOW-TO-RUN-OFFLINE-AI.md' (Join-Path $Root 'AI-Offline\HOW-TO-RUN-OFFLINE-AI')            'Offline AI - How To Run'
PlaceDoc 'HOW-TO-ASK-YOUR-DOCS.md'  (Join-Path $Root 'AI-Offline\DocReader-GPT4All\HOW-TO-ASK-YOUR-DOCS') 'Ask Your Documents - GPT4All'
PlaceDoc 'HOW-TO-TRANSLATE.md'      (Join-Path $Root 'AI-Offline\HOW-TO-TRANSLATE')                 'Offline translator - How To'
PlaceDoc 'HOW-TO-USE-KIWIX.md'      (Join-Path $Root 'Kiwix-Reader\HOW-TO-USE-KIWIX')               'How to Use Kiwix'
PlaceDoc 'Manuals-READ-ME-FIRST.md' (Join-Path $Root 'Manuals\READ-ME-FIRST')                       'Manuals - Read Me First'
PlaceDoc 'Medical-READ-ME-FIRST.md' (Join-Path $Root 'Medical\READ-ME-FIRST')                       'Medical - Read Me First'
PlaceDoc 'PSYCHOLOGICAL-FIRST-AID.md' (Join-Path $Root 'Medical\PSYCHOLOGICAL-FIRST-AID')            'Psychological first aid - helping people cope'
PlaceDoc 'RADIO-GUIDE.md'           (Join-Path $Root 'Manuals\Radio-Communications\RADIO-GUIDE')     'Emergency Radio Communications Guide'
PlaceDoc 'RADIO-FREQUENCIES.md'     (Join-Path $Root 'Manuals\Radio-Communications\RADIO-FREQUENCIES') 'Radio Frequency Reference'
PlaceDoc 'HOW-TO-VIEW-MAPS.md'      (Join-Path $Root 'OsmAnd\HOW-TO-VIEW-MAPS')                      'Offline Maps - How to View'
PlaceDoc 'MAP-AND-COMPASS.md'       (Join-Path $Root 'OsmAnd\MAP-AND-COMPASS')                       'Map and compass - navigation without a device'
PlaceDoc 'USE-ON-PHONE.md'          (Join-Path $Root 'Phone-Apps\USE-ON-PHONE')                      'Use the Library on a Phone'
PlaceDoc 'Education-READ-ME-FIRST.md' (Join-Path $Root 'Education\READ-ME-FIRST')                     'Education - Khan Academy Offline'
PlaceDoc 'HOW-TO-KOLIBRI.md'          (Join-Path $Root 'Education\HOW-TO-KOLIBRI')                     'Kolibri - Offline Learning App'
}

# ================================================================ manual Q&A
$DocQaFailures = 0
if(-not $Only){
  $setup = Join-Path $scriptDir 'doc-qa\install.ps1'
  if(-not (Test-Path -LiteralPath $setup)){
    $setup = Join-Path $Root 'AI-Offline\install-doc-qa.ps1'
    if(Test-Path -LiteralPath $setup){ Remove-Item -LiteralPath $setup -Force }
    # Not Fetch: a failed helper download must not fail a library that otherwise installed.
    [void](Get-RepoFile 'doc-qa/install.ps1' $setup 2>$null)
  }
  if(Test-Path -LiteralPath $setup){
    try {
      . $setup
      $DocQaFailures = Install-ManualQA $Root $scriptDir $RepoRaw
    } catch { $DocQaFailures = 1; Log "doc-QA ERROR: $($_.Exception.Message)" }
  } else { $DocQaFailures = 1; Log 'doc-QA ERROR: reader setup helper unavailable; re-run when online' }
}

# ================================================================ README index
# CHECK-DRIVE scripts (#28), placed before the index so README.html lists them.
foreach($f in 'CHECK-DRIVE.sh','check-drive.ps1','CHECK-DRIVE.bat'){
  $dest = Join-Path $Root $f
  $lp = Join-Path (Join-Path $scriptDir 'drive') $f
  if(Test-Path $lp){ Copy-Item $lp $dest -Force }
  elseif(-not (Get-RepoFile "drive/$f" $dest)){ Log "ERROR: download failed: drive/$f"; exit 1 }
}
# A raw download is the LF git copy; cmd.exe wants CRLF. The .sh must stay LF.
$bat = Join-Path $Root 'CHECK-DRIVE.bat'
[System.IO.File]::WriteAllText($bat, (([System.IO.File]::ReadAllText($bat) -replace "`r", '') -replace "`n", "`r`n"), [System.Text.Encoding]::ASCII)
Copy-Item (Join-Path $Root 'CHECK-DRIVE.sh') (Join-Path $Root 'CHECK-DRIVE.command') -Force   # macOS double-click

Log '=== Building README.html (full index of everything) ==='
# File names into the page (#278): Esc2 escapes cell text; Href also encodes what would end or change a link path.
function Esc2($s){ $s -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace "'",'&#39;' }
function Href($p){ Esc2 ($p -replace '%','%25' -replace '#','%23' -replace '\?','%3F' -replace "'",'%27') }
function Rel2($full){ ($full.Substring($Root.Length)).TrimStart('\','/') -replace '\\','/' }
function Nice2($name){ ($name -replace '\.[A-Za-z0-9]+$','') -replace '[-_]',' ' }
function Human2($b){ if($b -ge 1GB){"{0:N2} GB" -f ($b/1GB)}elseif($b -ge 1MB){"{0:N0} MB" -f ($b/1MB)}else{"{0:N0} KB" -f ($b/1KB)} }
$idxCss = @'
<style>:root{--bg:#0f1420;--card:#171f2e;--ink:#e7ecf3;--muted:#9fb0c3;--accent:#4fd1c5;--accent2:#f6ad55;--line:#273246;--code:#0b0f17}@media(prefers-color-scheme:light){:root{--bg:#f4f6fb;--card:#fff;--ink:#15202b;--muted:#56657a;--accent:#0d9488;--accent2:#b45309;--line:#e2e8f0;--code:#f1f5f9}}*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.65 -apple-system,Segoe UI,Roboto,Arial,sans-serif}.wrap{max-width:1000px;margin:0 auto;padding:28px 20px 80px}h1{font-size:30px;background:linear-gradient(135deg,var(--accent),var(--accent2));-webkit-background-clip:text;background-clip:text;color:transparent}h2{font-size:21px;border-bottom:2px solid var(--line);padding-bottom:6px;margin-top:32px}a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}code{background:var(--code);padding:2px 6px;border-radius:6px;font-family:Consolas,monospace;font-size:13px}table{border-collapse:collapse;width:100%;margin:10px 0;font-size:14.5px}th,td{border:1px solid var(--line);padding:8px 11px;text-align:left;vertical-align:top}th{background:rgba(127,127,127,.12)}.muted{color:var(--muted);font-size:13px}.hero{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:18px 20px;margin:14px 0}</style>
'@
try{
  $all = Get-ChildItem $Root -Recurse -File -ErrorAction SilentlyContinue
  $htmlDocs = $all | Where-Object {$_.Extension -eq '.html' -and $_.Name -ne 'README.html'} | Sort-Object {Rel2 $_.FullName}
  $mdDocs   = $all | Where-Object {$_.Extension -eq '.md'} | Sort-Object {Rel2 $_.FullName}
  $pdfs     = $all | Where-Object {$_.Extension -eq '.pdf'} | Sort-Object {Rel2 $_.FullName}
  $zims     = $all | Where-Object {$_.Extension -eq '.zim'} | Sort-Object {Rel2 $_.FullName}
  $apks     = $all | Where-Object {$_.Extension -eq '.apk'} | Sort-Object {Rel2 $_.FullName}
  $progs    = $all | Where-Object {$e=$_.Extension.ToLower(); ($e -in @('.bat','.sh','.command','.appimage','.run','.dmg')) -or ($e -eq '.exe' -and $_.Name -match 'installer|kiwix-desktop')} | Sort-Object {Rel2 $_.FullName}
  $data     = $all | Where-Object {$_.Name -like '*.bz2' -or $_.Name -like '*.obf.zip'} | Sort-Object {Rel2 $_.FullName}
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><meta name=`"viewport`" content=`"width=device-width,initial-scale=1`"><title>Offline Emergency Library - Full Index</title>$idxCss</head><body><div class=`"wrap`">")
  [void]$sb.Append("<h1>&#128703; Offline Emergency Library &mdash; Full Index</h1>")
  [void]$sb.Append("<div class='hero'>Every guide, document, manual, archive, app and data file on this drive, with links.<br><span class='muted'>Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm')</span></div>")
  if(Test-Path (Join-Path $Root 'START-HERE.html')){ [void]$sb.Append("<p>&#128073; New here? Start with <a href='START-HERE.html'><b>START-HERE.html</b></a>.</p>") }
  [void]$sb.Append("<h2>&#128214; Guides &amp; Documentation</h2><table><tr><th>Guide</th><th>Folder</th><th>Open</th></tr>")
  foreach($h in $htmlDocs){ $rel=Rel2 $h.FullName; $dir=Split-Path $rel -Parent; if(-not $dir){$dir='(root)'}; $mdRel=$rel -replace '\.html$','.md'; $mdLink=if(Test-Path (Join-Path $Root $mdRel)){" &middot; <a href='$(Href $mdRel)'>md</a>"}else{''}; [void]$sb.Append("<tr><td>$(Esc2 (Nice2 $h.Name))</td><td class='muted'>$(Esc2 $dir)</td><td><a href='$(Href $rel)'>HTML</a>$mdLink</td></tr>") }
  [void]$sb.Append("</table>")
  if($pdfs){ [void]$sb.Append("<h2>&#128218; Manuals &amp; Books (PDF)</h2><table><tr><th>Document</th><th>Folder</th><th>Size</th><th>Open</th></tr>"); foreach($p in $pdfs){ $rel=Rel2 $p.FullName; [void]$sb.Append("<tr><td>$(Esc2 (Nice2 $p.Name))</td><td class='muted'>$(Esc2 (Split-Path $rel -Parent))</td><td>$(Human2 $p.Length)</td><td><a href='$(Href $rel)'>PDF</a></td></tr>") }; [void]$sb.Append("</table>") }
  if($zims){ [void]$sb.Append("<h2>&#127760; Offline Archives (ZIM &mdash; open with Kiwix)</h2><table><tr><th>Archive</th><th>Folder</th><th>Size</th><th>File</th></tr>"); foreach($z in $zims){ $rel=Rel2 $z.FullName; [void]$sb.Append("<tr><td>$(Esc2 (Nice2 $z.Name))</td><td class='muted'>$(Esc2 (Split-Path $rel -Parent))</td><td>$(Human2 $z.Length)</td><td><a href='$(Href $rel)'>open</a></td></tr>") }; [void]$sb.Append("</table>") }
  if($progs){ [void]$sb.Append("<h2>&#9881; Programs &amp; Launchers</h2><table><tr><th>Item</th><th>Folder</th></tr>"); foreach($x in $progs){ $rel=Rel2 $x.FullName; $dir=Split-Path $rel -Parent; if(-not $dir){$dir='(root)'}; [void]$sb.Append("<tr><td><a href='$(Href $rel)'>$(Esc2 $x.Name)</a></td><td class='muted'>$(Esc2 $dir)</td></tr>") }; [void]$sb.Append("</table>") }
  if($apks){ [void]$sb.Append("<h2>&#128241; Phone Apps (Android APK)</h2><table><tr><th>App</th><th>Folder</th><th>Size</th></tr>"); foreach($a in $apks){ $rel=Rel2 $a.FullName; [void]$sb.Append("<tr><td><a href='$(Href $rel)'>$(Esc2 $a.Name)</a></td><td class='muted'>$(Esc2 (Split-Path $rel -Parent))</td><td>$(Human2 $a.Length)</td></tr>") }; [void]$sb.Append("</table>") }
  if($data){ [void]$sb.Append("<h2>&#128451; Data</h2><table><tr><th>Item</th><th>Folder</th><th>Size</th></tr>"); foreach($d in ($data|Where-Object{$_.Name -like '*.bz2'})){ $rel=Rel2 $d.FullName; [void]$sb.Append("<tr><td>$(Esc2 $d.Name) <span class='muted'>(Wikipedia)</span></td><td class='muted'>$(Esc2 (Split-Path $rel -Parent))</td><td>$(Human2 $d.Length)</td></tr>") }; $maps=$data|Where-Object{$_.Name -like '*.obf.zip'}; if($maps){ $sum=($maps|Measure-Object Length -Sum).Sum; [void]$sb.Append("<tr><td>Offline maps (OsmAnd) - $($maps.Count) files</td><td class='muted'>OsmAnd</td><td>$(Human2 $sum)</td></tr>") }; [void]$sb.Append("</table>") }
  [void]$sb.Append("</div></body></html>")
  [System.IO.File]::WriteAllText((Join-Path $Root 'README.html'), $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
  Log "README.html index written."
}catch{ Log "README index ERROR: $($_.Exception.Message)" }

# ================================================================ drive check (#28)
# One SHA-256 line per file, so CHECK-DRIVE can find damage later. Runs last, after README.html.
# Format (same on every OS): "<lowercase sha256>  ./path/with/forward/slashes", byte-sorted, LF, UTF-8.
Log '=== Drive check list: CHECKSUMS-SHA256.txt ==='
# -Only (#195): hash only what the pieces write ($rh, paths as "./..."), plus any file the old
# list lacks; keep every other line; files that are gone drop out. Not by modification time:
# unzip and tar restore an archive's old times. get-offline-library.sh builds the same RH.
$oldSums = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::Ordinal)
$rh = 'README\.html|CHECK-DRIVE\.(sh|command|bat)|check-drive\.ps1'
$listPath = Join-Path $Root 'CHECKSUMS-SHA256.txt'
if($Only -and (Test-Path -LiteralPath $listPath -PathType Leaf)){
  foreach($l in [System.IO.File]::ReadAllLines($listPath)){ if($l.Length -gt 66){ $oldSums[$l.Substring(66)] = $l } }
  foreach($p in $Only){ switch($p){
    'translate'    { $rh += "|AI-Offline/[^/]+|AI-Offline/models/$TrModel" }
    'medlineplus'  { $rh += '|Medical/MedlinePlus/.*' }
    'extra-zims'   { $rh += '|Extra-Archives/.*' }
    'browser-maps' { $rh += '|Maps-Browser/.*' }
    'education'    { $rh += '|Education/KhanAcademy/.*' }
    'kolibri'      { $rh += '|Education/Kolibri/.*|Phone-Apps/.*' }
    'wikipedia'    { $rh += '|Wikipedia/.*' }
  } }
  Log "Hashing only the files -Only wrote ($($Only -join ' ')); the other lines are kept..."
} else { Log 'Hashing every file (one pass over the whole drive - this can take a while)...' }
$rh = '^\./(' + $rh + ')$'
$skipNames = '^(CHECKSUMS-SHA256\.txt.*|_download\.log|_filelist\.txt|_index\.xml|.*\.part|.*\.aria2|\._.*|\.DS_Store)$'
$skipDirs  = '^(\.Spotlight-V100|\.fseventsd|\.Trashes|System Volume Information)/'
$rootFull = (Get-Item -LiteralPath $Root).FullName.TrimEnd('\','/')
$sumLines = New-Object System.Collections.Generic.List[string]
$hashFail = New-Object System.Collections.Generic.List[string]
foreach($fi in (Get-ChildItem -LiteralPath $rootFull -Recurse -File -Force -ErrorAction SilentlyContinue)){
  $rel = $fi.FullName.Substring($rootFull.Length).TrimStart('\','/') -replace '\\','/'
  if($fi.Name -match $skipNames -or $rel -match $skipDirs){ continue }
  if($oldSums.ContainsKey("./$rel") -and "./$rel" -cnotmatch $rh){ $sumLines.Add($oldSums["./$rel"]); continue }
  try { $h = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256 -ErrorAction Stop).Hash.ToLower(); $sumLines.Add("$h  ./$rel") }
  catch { $hashFail.Add($rel) }
}
if($hashFail.Count){ Log "ERROR: could not read these files for the checksum list: $($hashFail -join ', ')"; exit 1 }
# Byte (ordinal) order of the path, the same order as LC_ALL=C sort on macOS/Linux.
$arr = $sumLines.ToArray(); $keys = [string[]]@($arr | ForEach-Object { $_.Substring(66) })
[System.Array]::Sort($keys, $arr, [System.StringComparer]::Ordinal)
$text = if($arr.Count){ ($arr -join "`n") + "`n" } else { '' }
$listNew = Join-Path $Root 'CHECKSUMS-SHA256.txt.new'
[System.IO.File]::WriteAllText($listNew, $text, (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $listNew (Join-Path $Root 'CHECKSUMS-SHA256.txt') -Force
Log "CHECKSUMS-SHA256.txt: $($arr.Count) files. Run CHECK-DRIVE every few months."

# ================================================================ self-check (#30)
# Read-only checks of what was built, so a broken kit never ends with a bare DONE.
# Writes nothing to the drive (CHECKSUMS-SHA256.txt above stays correct).
Log '=== Self-check ==='
$scFail = 0; $scBlocked = $false
function ScPass($m){ Log "  PASS  $m" }
function ScWarn($m){ Log "  WARN  $m" }
function ScFail($m){ Log "  FAIL  $m"; $script:scFail++ }
if($DocQaFailures){ ScWarn 'manual Q&A source coverage is incomplete (see doc-QA lines above); those PDFs still open directly' }
$e = Join-Path $Root 'AI-Offline\engine'
$build = Join-Path $e 'BUILD.txt'
# 1. Every engine folder has its program (a failed unpack leaves a folder empty).
if(Test-Path $build){
  $miss = @()
  foreach($d in $LlamaAssets.Values){
    $t = if($d -in 'x64','arm64','vulkan-x64'){ 'llama-cli.exe' } else { 'llama-cli' }
    $dir = Join-Path $e $d
    if(-not ((Test-Path $dir) -and (Get-ChildItem $dir -Recurse -File -Filter $t -ErrorAction SilentlyContinue | Select-Object -First 1))){ $miss += $d }
  }
  if(-not $miss){ ScPass "AI engine $((Get-Content $build -TotalCount 1).Trim()) is on the drive for all 8 platforms" }
  else { ScFail "AI engine program missing in engine\: $($miss -join ' ') (re-run the installer)" }
} else { ScFail 'AI engine was not downloaded (see the [1/8] lines above)' }
# 2. The engine starts on this computer: the x64 program the .bat launchers use.
if($env:OS -eq 'Windows_NT'){
  $exe = Join-Path $e 'x64\llama-cli.exe'
  if(Test-Path $exe){
    # Clear the exit code first: when Windows blocks the program (Smart App Control or another
    # app-control policy), PowerShell throws and leaves the OLD exit code, which passed as 0 (#124).
    $global:LASTEXITCODE = $null; $runErr = ''
    try { $out = @(& $exe --version 2>&1 | ForEach-Object { "$_" }) } catch { $out = @(); $runErr = (("$($_.Exception.Message)" -split "`r?`n")[0] -replace 'At [A-Za-z]:\\.*$','').Trim() }
    $rc = $global:LASTEXITCODE
    if($rc -eq 0){
      $v = ($out | Where-Object { $_ -match 'version:' } | Select-Object -First 1)
      ScPass "AI engine starts on this computer (x64): $v"
    } elseif($null -eq $rc){
      ScFail "AI engine does not start on this computer (x64): Windows did not let llama-cli.exe run. $runErr"
      Log '        Smart App Control or another app-control policy may block it: see Windows Security > App & browser control. The drive itself is fine.'
      $scBlocked = $true
    } else {
      ScFail "AI engine does not start on this computer (x64): exit code $rc"
      if($rc -eq -1073741515){ Log '        A DLL is missing (0xC0000135). If a file is missing from engine\x64, re-run the installer. Otherwise install the Microsoft Visual C++ Redistributable (x64) and run the AI again.' }
    }
  } elseif(Test-Path $build) { Log '  (engine start test skipped: no engine\x64\llama-cli.exe, see the FAIL above)' }
} else { ScWarn 'engine start test skipped: not Windows (run get-offline-library.sh to test a Mac/Linux engine)' }
# 3. Every ZIM has the ZIM magic number and its full size. The header says where the
#    file's closing 16-byte MD5 starts, so a cut-off download is caught. (A file of the
#    right size with damaged insides is not: that needs a full read.)
$zims = @(Get-ChildItem $Root -Recurse -File -Filter *.zim -ErrorAction SilentlyContinue)
$zbad = @()
foreach($z in $zims){
  $ok = $false
  try{
    $fs = [System.IO.File]::OpenRead($z.FullName)
    try{ $b = New-Object byte[] 80; $n = $fs.Read($b,0,80); $len = $fs.Length } finally { $fs.Close() }
    $ok = ($n -eq 80) -and $b[0] -eq 0x5A -and $b[1] -eq 0x49 -and $b[2] -eq 0x4D -and $b[3] -eq 4 -and
          (([decimal][System.BitConverter]::ToUInt64($b,72)) + 16) -eq [decimal]$len
  } catch { $ok = $false }
  if(-not $ok){ $zbad += (Rel2 $z.FullName) }
}
if(-not $zims){ ScWarn 'no Kiwix archives (.zim) found' }
elseif(-not $zbad){ ScPass "$($zims.Count) Kiwix archives (.zim): header and size OK" }
else { ScFail ("Kiwix archive(s) not a ZIM or not complete - delete each one and re-run the installer:`n        " + ($zbad -join "`n        ")) }
# 4. Every PDF starts with %PDF.
$pdfs = @(Get-ChildItem $Root -Recurse -File -Filter *.pdf -ErrorAction SilentlyContinue)
$pbad = @()
foreach($f in $pdfs){
  $head = ''
  try{ $fs = [System.IO.File]::OpenRead($f.FullName); try{ $b = New-Object byte[] 4; $n = $fs.Read($b,0,4); $head = [System.Text.Encoding]::ASCII.GetString($b,0,$n) } finally { $fs.Close() } } catch { $head = '' }
  if($head -ne '%PDF'){ $pbad += (Rel2 $f.FullName) }
}
if(-not $pdfs){ ScWarn 'no PDF manuals found' }
elseif(-not $pbad){ ScPass "$($pdfs.Count) PDF files: all start with %PDF" }
else { ScFail ("file(s) named .pdf that are not PDFs - delete each one and re-run the installer:`n        " + ($pbad -join "`n        ")) }
# 4b. The Emergency Childbirth page is whole and has its pictures (skipped if its source was down, #298).
$ecDir = Join-Path $Root 'Medical\Emergency-Childbirth'
$ecHtml = Join-Path $ecDir 'Emergency Childbirth (US Civil Defense).html'
if((-not $Only) -or (Test-Path -LiteralPath $ecHtml)){
  $ecMiss = ''
  if(-not (Html-Ok $ecHtml)){ $ecMiss = ' the page' }
  else { foreach($im in @(Html-Imgs $ecHtml)){ $p = Join-Path $ecDir "images\$im"; if(-not ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 0)){ $ecMiss += " images/$im" } } }
  $ecMsg = "Emergency Childbirth guide not complete - missing:$ecMiss - re-run the installer later (its source may be down)"
  if(-not $ecMiss){ ScPass 'Emergency Childbirth guide: page and pictures are on the drive' }
  elseif(-not $Only){ ScFail $ecMsg }
  else { ScWarn $ecMsg }
}
# 5. Every AI model (.gguf) has the size and SHA-256 that Hugging Face publishes, so a cut-off
#    download is caught (#71). The hash is the one just written to CHECKSUMS-SHA256.txt: no extra read.
$sums = @{}; foreach($l in $arr){ $sums[$l.Substring(66)] = $l.Substring(0,64) }
$gn = 0; $gbad = @(); $gwarn = @()
foreach($u in $GgufUrls){
  $n = Split-Path $u -Leaf; $p = Join-Path $Root "AI-Offline\models\$n"
  if(-not (Test-Path -LiteralPath $p -PathType Leaf)){ continue }
  $gn++
  if(Test-Path -LiteralPath "$p.aria2"){ $gbad += "AI-Offline/models/$n (download not finished)"; continue }
  $hd = @(curl.exe -sI --max-time 30 $u 2>$null)
  $want = ($hd | Where-Object { $_ -match '^x-linked-size:\s*(\d+)' } | Select-Object -First 1) -replace '[^\d]',''
  $wsha = ''; foreach($h in $hd){ if($h -match '^x-linked-etag:\s*"?([0-9a-f]{64})'){ $wsha = $Matches[1]; break } }
  $len = (Get-Item -LiteralPath $p).Length
  if(-not $want){ $gwarn += $n }
  elseif([int64]$want -ne $len){ $gbad += "AI-Offline/models/$n ($len of $want bytes)" }
  elseif($wsha -and $sums["./AI-Offline/models/$n"] -ne $wsha){ $gbad += "AI-Offline/models/$n (SHA-256 does not match Hugging Face)" }
}
if(-not $gn){ ScWarn 'no AI models (.gguf) found' }
elseif($gbad){ ScFail ("AI model(s) not complete or damaged - delete each one and re-run the installer:`n        " + ($gbad -join "`n        ")) }
elseif($gwarn){ ScWarn ("could not reach Hugging Face to check these AI models (not verified): " + ($gwarn -join ' ')) }
else { ScPass "$gn AI models (.gguf): size and SHA-256 match Hugging Face" }

# 6. Desktop map viewers (OffRoad and OsmAndMapCreator + portable Java runtime)
$mvd = Join-Path $Root 'OsmAnd\MapViewer-Desktop'
if(-not $SkipMaps){
  $bat = Join-Path $mvd 'app\OsmAndMapCreator.bat'
  $offJar = Join-Path $mvd 'offroad\OffRoad.jar'
  $offBat = Join-Path $mvd 'VIEW-MAPS-OFFLINE.bat'
  $jre = Join-Path $mvd 'jre\bin\java.exe'
  if((Test-Path $bat) -and (Test-Path $offJar) -and (Test-Path $offBat) -and (Test-Path $jre)){
    ScPass 'desktop map viewers (OffRoad + OsmAndMapCreator + Java runtime) ready'
  } else {
    $mvMiss = @()
    if(-not (Test-Path $bat)){ $mvMiss += 'app\OsmAndMapCreator.bat' }
    if(-not (Test-Path $offBat)){ $mvMiss += 'VIEW-MAPS-OFFLINE.bat' }
    if(-not (Test-Path $jre)){ $mvMiss += 'jre\bin\java.exe' }
    if($mvMiss){
      ScFail ("desktop map viewers not complete - missing: " + ($mvMiss -join ', ') + ' - delete OsmAnd\MapViewer-Desktop\OsmAndMapCreator.zip (or the Java archive) and re-run the installer')
    } elseif(-not (Test-Path $offJar)) {
      ScWarn 'optional OffRoad viewer was not downloaded - delete OsmAnd\MapViewer-Desktop\OffRoad.zip and re-run the installer to retry'
    }
  }
} elseif(Test-Path $mvd) {
  if($Only){
    ScWarn 'desktop map viewer not part of this run'
  } else {
    ScWarn 'desktop map viewer skipped (-SkipMaps)'
  }
}
# 7. Browser maps: viewer libraries, style and fonts, and at least one map (#256). A damaged
#    base-assets.tar.gz of the right size is kept by re-runs, so name it.
$mb = Join-Path $Root 'Maps-Browser'
if(Test-Path $mb){
  $bmMiss = ''
  foreach($x in 'viewer\lib\maplibre-gl.js','viewer\lib\maplibre-gl.css','viewer\lib\pmtiles.js','assets\nomad-base-styles.json'){
    if(-not (Test-Path -LiteralPath (Join-Path $mb $x) -PathType Leaf)){ $bmMiss += " $x" }
  }
  if(-not (Get-ChildItem -LiteralPath (Join-Path $mb 'pmtiles') -Filter '*.pmtiles' -File -ErrorAction SilentlyContinue | Select-Object -First 1)){ $bmMiss += ' pmtiles\*.pmtiles' }
  $bmMsg = ''
  if($bmMiss -like '*assets\*'){ $bmMsg = "browser maps not complete - missing:$bmMiss - delete Maps-Browser\base-assets.tar.gz and re-run the installer with browser maps" }
  elseif($bmMiss){ $bmMsg = "browser maps not complete - missing:$bmMiss - re-run the installer with browser maps" }
  if(-not $bmMsg){ ScPass 'browser maps (viewer, style and fonts, maps) ready' }
  elseif(((-not $SkipMaps) -or $BmOnly) -and $BrowserMaps){ ScFail $bmMsg }
  else { ScWarn $bmMsg }
}

if($Guided){ Write-Host ''; Write-Host "  The same install as one command: $GuidedCmd" }
if($scFail -eq 0){
  Log '=== DONE. Open README.html (full index) or START-HERE.html ==='
  Write-Host ''
  Write-Host "  Finished. Your offline library is in: $Root" -ForegroundColor Green
  Write-Host "  Open README.html for a full index, or START-HERE.html to begin." -ForegroundColor Green
} else {
  Log "=== FINISHED WITH PROBLEMS: $scFail self-check(s) failed - see the FAIL lines above ==="
  Write-Host ''
  Write-Host "  Your offline library is in: $Root" -ForegroundColor Yellow
  Write-Host "  Fix the FAIL line(s) above before you rely on it." -ForegroundColor Yellow
  if($scBlocked){
    Write-Host '  Windows blocked the AI program (Smart App Control or another app-control policy).' -ForegroundColor Yellow
    Write-Host '  Re-running the installer will not change that: see Windows Security > App & browser control.' -ForegroundColor Yellow
    Write-Host '  The manuals, maps and archives on the drive do not need the AI and work as they are.' -ForegroundColor Yellow
  }
  exit 4   # finished, but a self-check failed: install.bat / install.sh / install.command say so (#271)
}
