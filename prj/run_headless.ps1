# 调用安路 TD 默认流程，默认执行至生成位流；仅综合可传入 -EndStep opt_gate。
param(
    [string]$TdRoot  = 'F:/Anlogic/TD_Release_2026.1_SP2.200.067',
    [string]$RunDir  = (Join-Path $PSScriptRoot '..\vs130gs_Runs\syn_1'),
    [ValidateSet('read_design', 'opt_rtl', 'opt_gate', 'opt_place', 'opt_route', 'bitgen')]
    [string]$StartStep = 'read_design',
    [ValidateSet('read_design', 'opt_rtl', 'opt_gate', 'opt_place', 'opt_route', 'bitgen')]
    [string]$EndStep = 'bitgen'
)

$ErrorActionPreference = 'Stop'

$tdExe  = Join-Path $TdRoot 'bin\td_commands_prompt.exe'
$flow   = Join-Path $TdRoot 'scripts\DefaultFlow.tcl'
foreach ($p in @($tdExe, $flow)) {
    if (-not (Test-Path $p)) { throw "not found: $p" }
}

$RunDir = [System.IO.Path]::GetFullPath($RunDir)
New-Item -ItemType Directory -Force -Path $RunDir | Out-Null

# 使用原生 .al 保留 IP 注册信息，运行副本的根路径取自本机实际工程目录。
# TD 从运行目录解析 al_ip，用目录联接复用厂商 IP，不复制或移动原文件。
$projRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$project = [IO.File]::ReadAllText((Join-Path $projRoot 'vs130gs.al'))
$rootPath = [Security.SecurityElement]::Escape($projRoot.Replace('\', '/'))
$project = $project -replace '(<Project [^>]*Path=")[^"]*', ('${1}' + $rootPath.Replace('$', '$$'))
[IO.File]::WriteAllText((Join-Path $RunDir 'vs130gs.al'), $project)

$link = Join-Path $RunDir 'al_ip'
if (Test-Path $link) {
    $item = Get-Item $link -Force
    if (-not ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        throw "$link exists and is not a link - remove it and re-run"
    }
} else {
    New-Item -ItemType Junction -Path $link -Target (Join-Path $projRoot 'al_ip') | Out-Null
}
# DDR 的管脚、布局和时钟约束由 IP 模型提供；以下 Tcl 配置保持 ASCII 编码。

$settings = @"
set ADCList {"../../constraints/ph1p50_vs130gs.adc"}
set SDCList {"../../constraints/ph1p50_vs130gs.sdc"}
set IpADCList {MIS_DDRF6F1D0P0_1 al_ip/MIS_DDRF6F1D0P0_1/src/adc/MIS_DDRF6F1D0P0_1.adc}
set IpSDCList {MIS_DDRF6F1D0P0_1 al_ip/MIS_DDRF6F1D0P0_1/src/sdc/MIS_DDRF6F1D0P0_1.sdc}
set area_option -packarea
set device_name ph1_50p.db
set package_name PH1P50SBG484
set prj_name {vs130gs}
set alRun {syn_1}
set run_type syn
set speed 3
set start_step  $StartStep
set end_step    $EndStep
set top_model_name {vs130gs_top}
set arr_filter false
set arr_pwns 0
set arr_cong 0
set arr_rwns 0
set drHoldFix off
set cwcList {}
set bkaADCList {}
"@
Set-Content -Path (Join-Path $RunDir 'settings.cfg') -Value $settings -Encoding ASCII

$started = Get-Date
Push-Location $RunDir
try {
    # TD 命令行会吞掉反斜杠，统一使用正斜杠。
    & $tdExe ($flow -replace '\\', '/') | Out-Null
} finally {
    Pop-Location
}

$bitPath = Join-Path $RunDir 'vs130gs.bit'

$log = Get-ChildItem (Join-Path $RunDir 'td_*.log') | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not $log) { throw 'no TD log was produced' }

$errors = Select-String -Path $log.FullName -Pattern ' (ERROR|CRITICAL-WARNING|CRITICAL): ' |
          ForEach-Object { $_.Line.Trim() }
if ($errors) {
    Write-Host "--- errors / critical warnings ---"
    $errors | ForEach-Object { Write-Host $_ }
}

foreach ($f in @('flow.status', 'place_flow.status', 'route_flow.status')) {
    $p = Join-Path $RunDir $f
    if (Test-Path $p) {
        Write-Host "--- $f (last stage reached) ---"
        Select-String -Path $p -Pattern 'WNS|NUM_FEPS' | ForEach-Object { Write-Host $_.Line.Trim() }
    }
}

# 旧日志和位流可能来自之前的成功构建，检查时间戳后才能接受本次输出。
if ($log.LastWriteTime -lt $started -or ($errors -match ' (ERROR|CRITICAL): ')) {
    throw "TD flow failed; see $($log.FullName)"
}
if ($EndStep -ne 'bitgen') { return }
if (-not (Test-Path $bitPath)) {
    throw "no bitstream produced - the flow failed before bitgen (see $($log.FullName))"
}
$bitTime = (Get-Item $bitPath).LastWriteTime
if ($bitTime -lt $started) {
    throw "bitstream is stale ($bitTime) - the flow did not reach bitgen (see $($log.FullName))"
}
Write-Host "bitstream: $bitPath ($((Get-Item $bitPath).Length) bytes, $bitTime)"

# 下载脚本按时间戳核对位流。
$bitTime.ToString('o') | Set-Content -NoNewline (Join-Path (Split-Path $bitPath) '.bitstream.stamp')

