# SHYqwq 26.12.04
# Run a Vivado 2016.2 batch script with a residue-process check before AND after.
#
# 背景：Vivado 2016.2 关闭或崩溃后经常留下 vivado.exe / srcscanner.exe / wbtcv.exe 等进程，
# 它们不退出、继续空转吃 CPU；下一次批处理启动时又会卡在同一个地方。这个脚本把
# "跑之前先杀一遍、跑完再杀一遍" 固化成一条命令，清理结果写进 build\vivado_guard.log。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File scripts\vivado_run.ps1 -Script scripts\run_synth.tcl
#   powershell -ExecutionPolicy Bypass -File scripts\vivado_run.ps1 -Script scripts\run_impl.tcl -TimeoutMinutes 45
#   powershell -ExecutionPolicy Bypass -File scripts\vivado_run.ps1 -Script scripts\build_project.tcl -Tag t003_build
#   powershell -ExecutionPolicy Bypass -File scripts\vivado_run.ps1 -List      # 只看残余，不跑 Vivado
#
# 输出：build\<Tag>.out / build\<Tag>.err（Tag 默认取脚本名），退出码 = vivado.bat 的退出码；
#       若 vivado 成功但跑完仍有杀不掉的残余，返回 86。
param(
    [string]$Script,
    [string]$Tag,
    [string]$Vivado = "D:\Programs\Xilinx\Vivado\2016.2\bin\vivado.bat",
    [int]$TimeoutMinutes = 0,
    [string[]]$TclArgs = @(),
    [string[]]$ResidueNames = @("vivado", "srcscanner", "wbtcv", "xelab", "xsim", "xvlog", "xvhdl", "xsc"),
    [int]$GraceSeconds = 5,
    [switch]$List
)

$ErrorActionPreference = "Stop"

$root     = Split-Path -Parent $PSScriptRoot
$buildDir = Join-Path $root "build"
if (-not (Test-Path -LiteralPath $buildDir)) {
    New-Item -ItemType Directory -Path $buildDir | Out-Null
}
$guardLog = Join-Path $buildDir "vivado_guard.log"

function Write-Guard {
    param([string]$Message)
    $line = "{0} {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Write-Host "[guard] $Message"
    Add-Content -LiteralPath $guardLog -Value $line -Encoding UTF8
}

function Get-Residue {
    # Win32_Process gives ThreadCount / WorkingSetSize even when Get-Process cannot
    # read CPU time (exited-but-not-reaped processes).
    $names = $ResidueNames | ForEach-Object { $_.ToLowerInvariant() }
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -and ($names -contains ([System.IO.Path]::GetFileNameWithoutExtension($_.Name).ToLowerInvariant()))
    } | ForEach-Object {
        $cpu = $null
        try {
            $p = Get-Process -Id $_.ProcessId -ErrorAction Stop
            if ($null -ne $p.CPU) { $cpu = [math]::Round($p.CPU, 1) }
        } catch { }
        [pscustomobject]@{
            Id       = [int]$_.ProcessId
            Name     = $_.Name
            CpuSec   = $cpu
            WsKB     = if ($_.WorkingSetSize) { [math]::Round($_.WorkingSetSize / 1KB, 0) } else { 0 }
            Threads  = [int]$_.ThreadCount
            Started  = $_.CreationDate
            Zombie   = ([int]$_.ThreadCount -eq 0)
        }
    }
}

function Format-Residue {
    param($Items)
    $Items | ForEach-Object {
        $cpu = if ($null -eq $_.CpuSec) { "n/a" } else { "$($_.CpuSec)s" }
        "PID $($_.Id) $($_.Name) threads=$($_.Threads) ws=$($_.WsKB)KB cpu=$cpu start=$($_.Started)"
    }
}

function Stop-Residue {
    param($Items)
    $failed = @()
    foreach ($item in $Items) {
        if ($item.Zombie) {
            # Exited but the process object is still held by its creator: there is no
            # thread to burn CPU and no handle we can close from here.
            Write-Guard "保留 PID $($item.Id) $($item.Name)：线程数 0 的僵尸对象，无法结束，也不占 CPU"
            continue
        }
        $ok = $false
        try {
            Stop-Process -Id $item.Id -Force -ErrorAction Stop
            $ok = $true
        } catch {
            Write-Guard "Stop-Process PID $($item.Id) 失败：$($_.Exception.Message)"
        }
        if (-not $ok) {
            & taskkill.exe /PID $item.Id /F /T 2>$null | Out-Null
            $ok = ($LASTEXITCODE -eq 0)
            if (-not $ok) { Write-Guard "taskkill PID $($item.Id) 也失败（退出码 $LASTEXITCODE）" }
        }
        if ($ok) { Write-Guard "已结束 PID $($item.Id) $($item.Name)" }
        else { $failed += $item }
    }
    return $failed
}

function Wait-ResidueGone {
    param([int]$Seconds)
    $deadline = (Get-Date).AddSeconds($Seconds)
    do {
        # 僵尸对象没有线程、不会自己消失，等着也没用；只等真正还在跑的进程。
        $left = @(Get-Residue | Where-Object { -not $_.Zombie })
        if ($left.Count -eq 0) { return @() }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)
    return @(Get-Residue | Where-Object { -not $_.Zombie })
}

function Invoke-ResidueSweep {
    param([string]$Stage)
    $found = @(Get-Residue)
    if ($found.Count -eq 0) {
        Write-Guard "$Stage 检查：无残余进程"
        return @()
    }
    Write-Guard "$Stage 检查：发现 $($found.Count) 个残余进程"
    foreach ($line in (Format-Residue $found)) { Write-Guard "  $line" }
    $null = Stop-Residue $found
    $null = Wait-ResidueGone $GraceSeconds
    $left = @(Get-Residue)
    if ($left.Count -eq 0) {
        Write-Guard "$Stage 清理完成：全部结束"
        return @()
    }
    $realLeft = @($left | Where-Object { -not $_.Zombie })
    if ($realLeft.Count -gt 0) {
        foreach ($line in (Format-Residue $realLeft)) { Write-Guard "$Stage 仍残留：$line" }
    } else {
        Write-Guard "$Stage 清理完成：只剩无法结束的僵尸对象"
    }
    return $left
}

if ($List) {
    $found = @(Get-Residue)
    if ($found.Count -eq 0) { Write-Host "无残余 Vivado 进程"; exit 0 }
    Format-Residue $found | ForEach-Object { Write-Host $_ }
    exit 1
}

if (-not $Script) { throw "缺少 -Script <tcl 脚本>" }
if (-not (Test-Path -LiteralPath $Vivado)) { throw "找不到 Vivado：$Vivado" }
$scriptFull = (Resolve-Path -LiteralPath $Script).Path
if ([System.IO.Path]::GetExtension($scriptFull) -ne ".tcl") { throw "Script 必须是 .tcl：$scriptFull" }

if (-not $Tag) { $Tag = [System.IO.Path]::GetFileNameWithoutExtension($scriptFull) }
$outFile = Join-Path $buildDir ($Tag + ".out")
$errFile = Join-Path $buildDir ($Tag + ".err")

Write-Guard "===== 开始：$Tag ====="
Write-Guard "脚本：$scriptFull"

# 1) 跑之前：清场
$preLeft = @(Invoke-ResidueSweep -Stage "运行前")
$fatal = @($preLeft | Where-Object { -not $_.Zombie })
if ($fatal.Count -gt 0) {
    Write-Guard "运行前清理失败，终止：$(($fatal | ForEach-Object { "$($_.Id)/$($_.Name)" }) -join ', ')"
    exit 85
}

# 2) 跑 Vivado
$argList = @("-mode", "batch", "-nojournal", "-nolog", "-source", $scriptFull)
if ($TclArgs.Count -gt 0) { $argList += "-tclargs"; $argList += $TclArgs }
Write-Guard "启动：$Vivado $($argList -join ' ')"
$started = Get-Date
$proc = Start-Process -FilePath $Vivado -ArgumentList $argList -PassThru -NoNewWindow `
    -RedirectStandardOutput $outFile -RedirectStandardError $errFile
$timedOut = $false
if ($TimeoutMinutes -gt 0) {
    if (-not $proc.WaitForExit($TimeoutMinutes * 60000)) {
        $timedOut = $true
        Write-Guard "超过 $TimeoutMinutes 分钟未结束，强制结束进程树"
        & taskkill.exe /PID $proc.Id /F /T 2>$null | Out-Null
        Start-Sleep -Seconds 2
    }
} else {
    $proc.WaitForExit()
}
$elapsed = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
$code = if ($proc.HasExited) { $proc.ExitCode } else { $null }

# 3) 跑完：再清一遍（挂起或崩溃留下的子进程在这里被收掉）
$postLeft = @(Invoke-ResidueSweep -Stage "运行后")
$postFatal = @($postLeft | Where-Object { -not $_.Zombie })

Write-Guard "结束：$Tag，用时 ${elapsed}s，vivado 退出码 $code，输出 $outFile"
Write-Guard "===== 结束：$Tag ====="

if ($timedOut) { exit 124 }
if ($null -ne $code -and $code -ne 0) { exit $code }
if ($postFatal.Count -gt 0) {
    Write-Guard "vivado 成功但仍有残余进程未结束，返回 86"
    exit 86
}
exit 0
