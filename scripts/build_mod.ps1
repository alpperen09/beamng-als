param(
  [string]$ModName = "universal_antilag_als",
  [string]$BeamNGModsDir = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$modSrc = Join-Path $root "mod"
$distDir = Join-Path $root "dist"
if (-not (Test-Path $distDir)) { New-Item -ItemType Directory -Path $distDir | Out-Null }

# Auto-detect BeamNG.drive user folder mods directory if not provided
if ([string]::IsNullOrWhiteSpace($BeamNGModsDir)) {
  $iniPath = Join-Path $env:LOCALAPPDATA "BeamNG\BeamNG.drive.ini"
  if (Test-Path $iniPath) {
    $iniLine = Get-Content $iniPath | Where-Object { $_ -match '^\s*userFolder\s*=' } | Select-Object -First 1
    if ($iniLine -and $iniLine -match '^\s*userFolder\s*=\s*(.+)$') {
      $userFolder = $matches[1].Trim()
      if ($userFolder) {
        $BeamNGModsDir = Join-Path $userFolder "current\mods"
      }
    }
  }
  if ([string]::IsNullOrWhiteSpace($BeamNGModsDir)) {
    $BeamNGModsDir = Join-Path $env:LOCALAPPDATA "BeamNG.drive\current\mods"
  }
}

$zipName = "$ModName.zip"
$distZip = Join-Path $distDir $zipName
$gameZip = Join-Path $BeamNGModsDir $zipName

if (Test-Path $distZip) { Remove-Item $distZip -Force }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::Open($distZip, [System.IO.Compression.ZipArchiveMode]::Create)

try {
  $files = Get-ChildItem -Path $modSrc -Recurse -File
  foreach ($f in $files) {
    $relPath = $f.FullName.Substring($modSrc.Length + 1).Replace('\', '/')
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
      $zip,
      $f.FullName,
      $relPath,
      [System.IO.Compression.CompressionLevel]::Optimal
    ) | Out-Null
  }
} finally {
  $zip.Dispose()
}

if (-not [string]::IsNullOrWhiteSpace($BeamNGModsDir) -and (Test-Path $BeamNGModsDir)) {
  Copy-Item -Path $distZip -Destination $gameZip -Force
  Write-Output "Deployed to BeamNG mods folder: $gameZip"
} else {
  Write-Output "BeamNG mods folder not auto-detected. Copy $distZip into your BeamNG user folder's mods directory."
}

Write-Output "Built package: $distZip ($((Get-Item $distZip).Length) bytes)"
