# SHYqwq 26.12.01
# Run ModelSim PE 10.4c behavioral simulations for 012_bighw_midi.
# Usage: powershell -ExecutionPolicy Bypass -File scripts/run_sim.ps1 -Tb all
#        -Tb  all | clk_gen | debounce | mode_sel | seg7_scan | baud_gen | uart_tx | uart_rx |
#            fifo | uart_loopback | file_ram | smf_loader | tick_ms | prescan_f0 | prescan_f1 |
#            sample | wave_gen | env_ar | pwm_dac | voice_alloc | synth_engine | top
#
# ModelSim PE 10.4c occasionally dies at elaboration ("Kernel lost connection to
# front end process"). That is a simulator front-end fault, not a design fault,
# so each testbench is retried up to 3 times from a clean work library.
param(
    [string]$Tb = "all",
    [string]$ModelSimBin = "D:\Programs\CSTools\Modelsim\win32pe"
)

$ErrorActionPreference = "Stop"
$root     = Split-Path -Parent $PSScriptRoot

# ModelSim 10.4c 会把临时目录落在 %TEMP%\VSOUTxxxx，某些安全策略下删不掉就整个前端崩
# （error deleting ... permission denied + Kernel lost connection）。把 TEMP/TMP 指到工程内可行目录，
# 崩溃频率从"每次"降到"偶发"，剩下的靠下面的 3 次重试。
$simTmp = Join-Path $root "build\tmp"
if (-not (Test-Path -LiteralPath $simTmp)) { New-Item -ItemType Directory -Force -Path $simTmp | Out-Null }
$env:TEMP = $simTmp
$env:TMP  = $simTmp
$srcRoot  = Join-Path $root "012_bighw_midi.srcs"
$mainDir  = Join-Path $srcRoot "sources_1/main"
$basicDir = Join-Path $srcRoot "sources_1/basic"
$funcDir  = Join-Path $srcRoot "sources_1/func"
$simDir   = Join-Path $srcRoot "sim_1"

$order = @("clk_gen", "debounce", "mode_sel", "seg7_scan",
           "baud_gen", "uart_tx", "uart_rx", "fifo", "uart_loopback",
           "file_ram", "smf_loader", "tick_ms", "prescan_f0", "prescan_f1", "sample",
           "wave_gen", "env_ar", "pwm_dac", "voice_alloc", "synth_engine", "top")
$map = @{
    clk_gen   = "Clk_gen_tb"
    debounce  = "Debounce_tb"
    mode_sel  = "Mode_sel_tb"
    seg7_scan = "Seg7_scan_tb"
    baud_gen  = "Baud_gen_tb"
    uart_tx   = "Uart_tx_tb"
    uart_rx   = "Uart_rx_tb"
    fifo      = "Fifo_8_16_tb"
    uart_loopback = "Uart_loopback_tb"
    file_ram  = "File_ram_tb"
    smf_loader = "Smf_loader_tb"
    tick_ms   = "Tick_ms_tb"
    prescan_f0 = "Smf_prescan_f0_tb"
    prescan_f1 = "Smf_prescan_f1_tb"
    sample    = "Smf_sample_tb"
    wave_gen  = "Wave_gen_tb"
    env_ar    = "Env_ar_tb"
    pwm_dac   = "Pwm_dac_tb"
    voice_alloc = "Voice_alloc_tb"
    synth_engine = "Synth_engine_tb"
    top       = "MIDI_top_tb"
}
if ($Tb -eq "all") { $list = $order }
elseif ($map.ContainsKey($Tb)) { $list = @($Tb) }
else {
    throw ("Unknown testbench: {0} (all/clk_gen/debounce/mode_sel/seg7_scan/baud_gen/uart_tx/" +
           "uart_rx/fifo/uart_loopback/file_ram/smf_loader/tick_ms/prescan_f0/prescan_f1/sample/" +
           "wave_gen/env_ar/pwm_dac/voice_alloc/synth_engine/top)" -f $Tb)
}

$vlib = Join-Path $ModelSimBin "vlib.exe"
$vlog = Join-Path $ModelSimBin "vlog.exe"
$vsim = Join-Path $ModelSimBin "vsim.exe"
foreach ($exe in @($vlib, $vlog, $vsim)) {
    if (-not (Test-Path -LiteralPath $exe)) { throw "ModelSim executable not found: $exe" }
}

$rtlFiles = @()
$rtlFiles += @(Get-ChildItem -LiteralPath $mainDir  -Filter *.v | ForEach-Object { $_.FullName })
$rtlFiles += @(Get-ChildItem -LiteralPath $basicDir -Filter *.v | ForEach-Object { $_.FullName })
$rtlFiles += @(Get-ChildItem -LiteralPath $funcDir  -Filter *.v | ForEach-Object { $_.FullName })
if ($rtlFiles.Count -eq 0) { throw "No RTL files found" }

$enc = [System.Text.Encoding]::GetEncoding(936)
$failed = 0
$summary = @()

foreach ($key in $list) {
    $tbName = $map[$key]
    $tbFile = Join-Path $simDir ($tbName + ".v")
    if (-not (Test-Path -LiteralPath $tbFile)) { throw "Testbench not found: $tbFile" }
    $work = Join-Path $root ("build/modelsim_" + $key)
    Write-Host ("==== ModelSim: {0} ====" -f $tbName)

    $passed = $false
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $work | Out-Null
        if ($attempt -gt 1) { Write-Host ("   retry {0}: ModelSim front end failed to start" -f ($attempt - 1)) }

        Push-Location $work
        try {
            cmd /c ('"{0}" work > vlib.log 2>&1' -f $vlib) | Out-Null
            if ($LASTEXITCODE -ne 0) { throw ("vlib failed, see " + (Join-Path $work "vlib.log")) }

            $files = @($rtlFiles) + @($tbFile)
            $fileArgs = ($files | ForEach-Object { '"' + $_ + '"' }) -join " "
            cmd /c ('"{0}" -work work {1} > vlog.log 2>&1' -f $vlog, $fileArgs) | Out-Null
            $vlogOut = [System.IO.File]::ReadAllLines((Join-Path $work "vlog.log"), $enc)
            $vlogOut | Where-Object { $_ -match "Errors:" } | Select-Object -Last 1 | ForEach-Object { Write-Host $_ }
            if ($LASTEXITCODE -ne 0) { throw ("vlog failed, see " + (Join-Path $work "vlog.log")) }

            Set-Content -LiteralPath (Join-Path $work "run.do") -Value @("run -all", "quit -f") -Encoding Ascii
            cmd /c ('"{0}" -c -quiet work.{1} -do run.do > vsim.log 2>&1' -f $vsim, $tbName) | Out-Null
        } finally {
            Pop-Location
        }

        $out = [System.IO.File]::ReadAllLines((Join-Path $work "vsim.log"), $enc)
        $crashed = ($out | Where-Object { $_ -match "Kernel lost connection|Trouble with Simulation Kernel" })
        if ($crashed) { continue }

        $out | Where-Object { $_ -match "TEST PASSED|TEST FAILED|FAIL:|\*\* Error" } | ForEach-Object { Write-Host $_ }
        if ($out | Where-Object { $_ -match "TEST PASSED" }) { $passed = $true }
        break
    }

    if ($passed) { $summary += ("{0}: PASS" -f $tbName) }
    else { $failed++; $summary += ("{0}: FAIL" -f $tbName) }
}

Write-Host ""
Write-Host "==== summary ===="
$summary | ForEach-Object { Write-Host $_ }
if ($failed -ne 0) { Write-Host ("{0} testbench(es) failed" -f $failed); exit 1 }
Write-Host "All ModelSim testbenches passed"
exit 0
