# ================================================================
#  BUILD.PS1  -  Assembles Toolkit.ps1 from chunk files
#  Usage: .\Build.ps1
#         .\Build.ps1 -Run    (builds then immediately launches)
# ================================================================
param([switch]$Run)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$OutFile   = Join-Path $ScriptDir "Toolkit.ps1"

# Chunks in order - just drop a new Toolkit_chunkN.ps1 to replace that section
$ChunkFiles = 1..6 | ForEach-Object { Join-Path $ScriptDir "Toolkit_chunk$_.ps1" }

# Verify all chunks exist before doing anything
$missing = $ChunkFiles | Where-Object { -not (Test-Path $_) }
if ($missing) {
    Write-Host "ERROR: Missing chunk files:" -ForegroundColor Red
    $missing | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    exit 1
}

# Strip chunk header/footer comment lines and concatenate
$lines = [System.Collections.Generic.List[string]]::new()

foreach ($file in $ChunkFiles) {
    $chunkLines = Get-Content $file
    foreach ($line in $chunkLines) {
        # Skip the chunk boundary marker lines we added
        if ($line -match '^# [=]{10,}' -or
            $line -match '^# CHUNK \d+ of \d+' -or
            $line -match '^# END CHUNK \d+ of \d+') {
            continue
        }
        $lines.Add($line)
    }
}

# Write output
$lines | Set-Content $OutFile -Encoding UTF8

$lineCount = (Get-Content $OutFile).Count
Write-Host "Built: $OutFile  ($lineCount lines)" -ForegroundColor Green
Write-Host "Chunks used:" -ForegroundColor Cyan
foreach ($file in $ChunkFiles) {
    $n = (Get-Content $file).Count
    Write-Host "  $(Split-Path -Leaf $file)  ($n lines)" -ForegroundColor Gray
}

if ($Run) {
    Write-Host "`nLaunching Toolkit..." -ForegroundColor Yellow
    & powershell.exe -ExecutionPolicy Bypass -File $OutFile
}