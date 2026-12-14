# 通过安路 USB-JTAG 下载位流。默认 jtag 仅加载 SRAM，断电丢失。
# program_spi 写入非易失存储器，verify_spi 校验，refresh 从 Flash 重载。
# 板载 FT2232 通过 hwserver 连接 TD，连接失败时尝试 allink。
param(
    [string]$TdRoot = 'F:/Anlogic/TD_Release_2026.1_SP2.200.067',
    [string]$Bit    = (Join-Path $PSScriptRoot '..\vs130gs_Runs\syn_1\vs130gs.bit'),
    [ValidateSet('jtag', 'program_spi', 'verify_spi', 'refresh')]
    [string]$Mode   = 'jtag',
    [int]$Spd       = 3
)

$ErrorActionPreference = 'Stop'

# 传给 TD 的路径统一使用正斜杠，避免被命令行解释为转义。
$TdRootFwd = $TdRoot -replace '\\', '/'
$hwserver  = Join-Path $TdRoot 'bin\hwserver.exe'
$tdcli     = "$TdRootFwd/bin/td_commands_prompt.exe"
if (-not (Test-Path $hwserver)) { throw "not found: $hwserver" }
if (-not (Test-Path $tdcli))    { throw "not found: $tdcli" }

$Bit = [System.IO.Path]::GetFullPath($Bit)
if (-not (Test-Path $Bit)) {
    throw "no bitstream: $Bit (run prj/run_headless.ps1 first)"
}

# 检查构建时间戳。归档位流没有时间戳，需事先手动核对 SHA-256。
$stamp = Join-Path (Split-Path $Bit) '.bitstream.stamp'
if (Test-Path $stamp) {
    $stamped = (Get-Content $stamp -Raw).Trim()
    $current = (Get-Item $Bit).LastWriteTime.ToString('o')
    if ($stamped -ne $current) {
        throw "the bitstream on disk is not from the last successful build ($current vs stamp $stamped); rebuild with prj/run_headless.ps1"
    }
} else {
    Write-Warning "no build stamp next to $Bit; flashing may use an old bitstream"
}

# 释放旧 hwserver 占用的 FTDI 接口。
Get-Process hwserver -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force }
Start-Sleep -Seconds 2

# 启动调试服务，避免调试输出填满重定向管道而阻塞。
$hwLog = Join-Path $env:TEMP 'hwserver_flash.err'
Remove-Item $hwLog -ErrorAction SilentlyContinue
Start-Process -FilePath $hwserver -ArgumentList '-r' -WindowStyle Hidden
Start-Sleep -Seconds 4

$listening = $false
for ($i = 0; $i -lt 10; $i++) {
    if (Get-NetTCPConnection -LocalPort 5555 -State Listen -ErrorAction SilentlyContinue) {
        $listening = $true; break
    }
    Start-Sleep -Milliseconds 500
}

if (-not $listening) {
    Get-Process hwserver -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force }
    throw @'
hwserver did not come up on port 5555.
If the log shows "usb bulk write failed" or "unable to claim usb device",
the USB-JTAG cable is stuck: unplug it, wait 3 seconds, plug it back in and
run this script again. (The first hwserver start after a cold plug reads the
IDCODE fine; rapid start/stop cycles can wedge the FT2232 MPSSE engine.)
'@
}

Write-Host '--- hwserver ready (remote bitbang on 5555) ---'

# 生成连接与下载用 Tcl 脚本。
$tcl = Join-Path $env:TEMP 'flash_vs130gs.tcl'
$BitFwd = $Bit -replace '\\', '/'
$tclBody = @"
import_device ph1_50p.db -package PH1P50SBG484 -speed 3
set ok 0
foreach h {127.0.0.1:5555 localhost:5555 5555} {
    if {[catch {connect_cable -host_name `$h} m]} {
        puts "ATTACH (`$h) failed"
    } else {
        puts "ATTACH (`$h) ok"
        set ok 1
        break
    }
}
if {!`$ok} {
    if {[catch {connect_cable -allink} m]} {
        puts "ALLINK failed: `$m"
        exit 1
    }
    puts "ATTACH allink ok"
}
if {[catch {download -bit {$BitFwd} -mode $Mode -spd $Spd} m]} {
    puts "DOWNLOAD failed: `$m"
    exit 1
}
puts "DOWNLOAD ok"
exit 0
"@
Set-Content -Path $tcl -Value $tclBody -Encoding ASCII

Push-Location (Split-Path $Bit)
try {
    # 保留管道，使 TD 将编程结果写入日志。
    $tclArg = $tcl -replace '\\', '/'
    Write-Host "--- td_commands_prompt.exe $tclArg ---"
    & $tdcli $tclArg 2>&1 | Out-Host
} finally {
    Pop-Location
}

Get-Process hwserver -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force }

$log = Get-ChildItem (Split-Path $Bit) -Filter 'td_*.log' |
       Sort-Object LastWriteTime | Select-Object -Last 1
if ($log) {
    Write-Host "--- TD log: $($log.Name) ---"
    Select-String -Path $log.FullName -Pattern 'ATTACH|DOWNLOAD|PRG-|ERROR' |
        ForEach-Object { Write-Host $_.Line.Trim() }
}

# TD 的退出码不能单独证明下载成功，还需核对日志。
$logText = if ($log) { Get-Content $log.FullName -Raw } else { '' }
$ranDownload = $logText -match 'start command "download'
$validated   = $logText -match 'Chip validation success'

if (-not ($ranDownload -and $validated)) {
    throw "flash FAILED (download_ran=$ranDownload device_validated=$validated)"
}

Write-Host "flash OK: $Bit ($Mode)"
