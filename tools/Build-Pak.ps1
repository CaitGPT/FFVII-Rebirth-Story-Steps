# Build the shared Story Steps pak (cleaned Chapter step rows) from build\pak\spec.json.
#   python tools\build_pak_spec.py --export <vanilla Resident CSV folder>
#   tools\Build-Pak.ps1 [-Mode Build|Install|Uninstall|Status]
# Needs the vanilla Chapter.uasset export, DataBuilder and UnrealReZen (outside this repo; paths below are parameters).
# The output goes to build\pak\Package (ignored by Git). Game files never enter the repository.
param(
  [ValidateSet('Build', 'Install', 'Uninstall', 'Status')][string]$Mode = 'Build',
  [string]$GameRoot = 'D:\Epic Games\FinalFantasyVIIRebirth',
  [string]$VanillaExports = 'D:\FF7RebirthModding\GameExports\vanilla-epic-1.005-2026-11-13\Exports',
  [string]$DataBuilder = 'D:\FF7RebirthModding\Mods\ChapterSelectPlus\Probe\DataBuilderBin\DataBuilder.dll',
  [string]$UnrealReZen = 'D:\FF7RebirthModding\Tools\UnrealReZen\UnrealReZen.exe'
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Name = 'StoryStepsCore_P'
$Work = Join-Path $Root 'build\pak'
$Paks = Join-Path $GameRoot 'End\Content\Paks'
$ModsDir = Join-Path $Paks '~mods'
$Base = Join-Path $Work 'Base'; $Staging = Join-Path $Work 'Staging'; $Package = Join-Path $Work 'Package'
$Rel = 'End\Content\DataObject\Resident\Chapter.uasset'
function Get-Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
function Triplet([string]$d) { '.pak', '.ucas', '.utoc' | ForEach-Object { Join-Path $d ($Name + $_) } }

switch ($Mode) {
  'Build' {
    $spec = Join-Path $Work 'spec.json'
    if (-not (Test-Path $spec)) { throw "Run tools\build_pak_spec.py first ($spec missing)" }
    foreach ($d in $Base, $Staging, $Package) { if (Test-Path $d) { Remove-Item $d -Recurse -Force }; New-Item -ItemType Directory $d -Force | Out-Null }
    New-Item -ItemType Directory (Split-Path (Join-Path $Base $Rel)) -Force | Out-Null
    Copy-Item (Join-Path $VanillaExports $Rel) (Join-Path $Base $Rel)
    & dotnet $DataBuilder build $spec $Base $Staging; if ($LASTEXITCODE) { throw "DataBuilder $LASTEXITCODE" }
    & dotnet $DataBuilder compare (Join-Path $Base $Rel) (Join-Path $Staging $Rel) | Select-Object -Last 1
    Push-Location (Split-Path $UnrealReZen)
    try {
      & $UnrealReZen --content-path $Staging --compression-format Zlib --engine-version GAME_UE4_26 --game-dir $Paks --output-path (Join-Path $Package "$Name.utoc") | Out-Null
      if ($LASTEXITCODE) { throw "UnrealReZen $LASTEXITCODE" }
    } finally { Pop-Location }
    # The Epic 1.005 container header, as in our other table paks.
    $fs = [IO.File]::OpenRead((Join-Path $Paks 'pakchunk4optional-WindowsNoEditor.ucas')); $hdr = New-Object byte[] 10; [void]$fs.Read($hdr, 0, 10); $fs.Dispose()
    if ([BitConverter]::ToString($hdr) -ne '8C-06-00-97-7A-88-97-78-D3-00') { throw "Unexpected container header $([BitConverter]::ToString($hdr))" }
    $s = [IO.File]::Open((Join-Path $Package "$Name.ucas"), 'Open', 'Write', 'None'); try { $s.Write($hdr, 0, 10) } finally { $s.Dispose() }
    Triplet $Package | ForEach-Object { "{0} {1} {2}" -f (Split-Path $_ -Leaf), (Get-Item $_).Length, (Get-Sha $_) } | Tee-Object (Join-Path $Package 'manifest.txt')
  }
  'Install' {
    if (Get-Process ff7rebirth_ -ErrorAction SilentlyContinue) { throw 'Close the game first.' }
    Triplet $Package | ForEach-Object { Copy-Item $_ $ModsDir -Force }
    Triplet $ModsDir | ForEach-Object { "{0} {1}" -f (Split-Path $_ -Leaf), (Get-Sha $_) }
  }
  'Uninstall' {
    if (Get-Process ff7rebirth_ -ErrorAction SilentlyContinue) { throw 'Close the game first.' }
    Triplet $ModsDir | Where-Object { Test-Path $_ } | Remove-Item
    Triplet $ModsDir | ForEach-Object { "{0} present={1}" -f (Split-Path $_ -Leaf), (Test-Path $_) }
  }
  'Status' { Triplet $ModsDir | ForEach-Object { "{0} present={1}" -f (Split-Path $_ -Leaf), (Test-Path $_) } }
}
