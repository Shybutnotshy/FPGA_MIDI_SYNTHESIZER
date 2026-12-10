# SHYqwq 26.12.01
# Capture a VCD window from a ModelSim PE 10.4c batch run (for report figures).
# Usage: powershell -ExecutionPolicy Bypass -File scripts/capture_wave.ps1
#          -Tb Clk_gen_tb -Signals "/Clk_gen_tb/I_Clk,/Clk_gen_tb/O_MclkEn" -Run 2500 -Out build/wave/clk.vcd
param(
    [Parameter(Mandatory = $true)][string]$Tb,
    [Parameter(Mandatory = $true)][string]$Signals,
    [Parameter(Mandatory = $true)][string]$Run,
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$ModelSimBin = "D:\Programs\CSTools\Modelsim\win32pe"
)

$ErrorActionPreference = "Stop"
$root     = Split-Path -Parent $PSScriptRoot
$srcRoot  = Join-Path $root "012_bighw_midi.srcs"
$mainDir  = Join-Path $srcRoot "sources_1/main"
$basicDir = Join-Path $srcRoot "sources_1/basic"
$funcDir  = Join-Path $srcRoot "sources_1/func"
$simDir   = Join-Path $srcRoot "sim_1"

$vlib = Join-Path $ModelSimBin "vlib.exe"
$vlog = Join-Path $ModelSimBin "vlog.exe"
$vsim = Join-Path $ModelSimBin "vsim.exe"

$work = Join-Path $root ("build/wave_" + $Tb)
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $work | Out-Null

$rtl = @()
$rtl += @(Get-ChildItem -LiteralPath $mainDir  -Filter *.v | ForEach-Object { $_.FullName })
$rtl += @(Get-ChildItem -LiteralPath $basicDir -Filter *.v | ForEach-Object { $_.FullName })
$rtl += @(Get-ChildItem -LiteralPath $funcDir  -Filter *.v | ForEach-Object { $_.FullName })
$tbFile = Join-Path $simDir ($Tb + ".v")
if (-not (Test-Path -LiteralPath $tbFile)) { throw "Testbench not found: $tbFile" }

$outPath = [System.IO.Path]::GetFullPath((Join-Path $root $Out))
New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($outPath)) | Out-Null
if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }

Push-Location $work
try {
    cmd /c ('"{0}" work > vlib.log 2>&1' -f $vlib)
    if ($LASTEXITCODE -ne 0) { throw "vlib failed" }

    $files = @($rtl) + @($tbFile)
    $fileArgs = ($files | ForEach-Object { '"' + $_ + '"' }) -join " "
    cmd /c ('"{0}" -work work {1} > vlog.log 2>&1' -f $vlog, $fileArgs)
    if ($LASTEXITCODE -ne 0) {
        Get-Content (Join-Path $work "vlog.log") -Encoding Default | Select-Object -Last 20
        throw "vlog failed"
    }

    $doLines = @("vcd file {$outPath}")
    foreach ($s in ($Signals -split ",")) {
        if ($s.Trim() -ne "") { $doLines += ("vcd add {0}" -f $s.Trim()) }
    }
    $doLines += ("run {0}ns" -f $Run)
    $doLines += "vcd flush"
    $doLines += "vcd close"
    $doLines += "quit -f"
    Set-Content -LiteralPath (Join-Path $work "wave.do") -Value $doLines -Encoding Ascii

    # ModelSim PE 10.4c 偶发前端崩溃（Kernel lost connection），与设计无关，重试即可
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        if ($attempt -gt 1) { Write-Host ("   retry {0}: ModelSim front end failed" -f ($attempt - 1)) }
        if (Test-Path -LiteralPath $outPath) { Remove-Item -LiteralPath $outPath -Force }
        cmd /c ('"{0}" -c -quiet work.{1} -do wave.do > vsim.log 2>&1' -f $vsim, $Tb)
        if (Test-Path -LiteralPath $outPath) { break }
    }
} finally {
    Pop-Location
}

if (-not (Test-Path -LiteralPath $outPath)) {
    Get-Content (Join-Path $work "vsim.log") -Encoding Default | Select-Object -Last 20
    throw "No VCD produced: $outPath"
}
Write-Host ("VCD: {0} ({1:N0} bytes)" -f $outPath, (Get-Item -LiteralPath $outPath).Length)
