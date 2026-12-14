# ModelSim 批量回归：默认运行全部用例；-List 列出用例，也可直接传入测试名。
param(
    [string[]] $Test = @(),
    [switch]   $List,
    [switch]   $Wave,
    [string]   $ModelSimBin = "E:\Program Files\modeltech64_10.6e\win64"
)

$ErrorActionPreference = "Stop"

$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$work = Join-Path $root "sim\work"

$allTests = @(
    "tb_i2c_master",
    "tb_sensor_ctrl",
    "tb_sensor_auto",
    "tb_hdmi",
    "tb_bayer_rgb",
    "tb_mono_isp",
    "tb_video_dma",
    "tb_video_dma60",
    "tb_video_dma75",
    "tb_video_dma_drop",
    "tb_trigger"
)

if ($List) {
    $allTests | ForEach-Object { Write-Output $_ }
    return
}

if ($Test.Count -eq 0) { $Test = $allTests }

if (Test-Path $ModelSimBin) { $env:Path = "$ModelSimBin;$env:Path" }

New-Item -ItemType Directory -Force -Path $work | Out-Null
Push-Location $work

if (Test-Path work) { Remove-Item work -Recurse -Force }
vlib work | Out-Null

$incdirs = @(
    (Join-Path $root "rtl\mipi"),
    (Join-Path $root "rtl\sensor"),
    (Join-Path $root "rtl\generated"),
    (Join-Path $root "sim\models")
) | ForEach-Object { "+incdir+$_" }

$sources = @()
# 仿真使用行为模型，不编译仅供综合使用的 PLL 厂商封装。
$sources += Get-ChildItem (Join-Path $root "rtl") -Recurse -Filter *.v |
            Where-Object { $_.FullName -notmatch "\\ip\\vendor\\" } |
            ForEach-Object FullName
$sources += Get-ChildItem (Join-Path $root "sim\models") -Recurse -Filter *.v | ForEach-Object FullName
$sources += Get-ChildItem (Join-Path $root "sim\tb")     -Recurse -Filter *.v | ForEach-Object FullName

$sources += Join-Path $root "sim\tb\tb_video_dma.sv"
$sources += Join-Path $root "sim\tb\tb_bayer_rgb.sv"
$vlogArgs = @("-sv", "+define+SIMULATION") + $incdirs + $sources
$log = & vlog @vlogArgs 2>&1
$log | Out-File -Encoding utf8 compile.log

if ($LASTEXITCODE -ne 0) {
    $log | Select-Object -Last 40 | ForEach-Object { Write-Output $_ }
    Pop-Location
    throw "compilation failed"
}

$failed = @()
foreach ($t in $Test) {
    Write-Output "---- $t ----"

    $do = if ($Wave) { "run -all" } else { "run -all; quit -f" }
    $out = & vsim -c -do $do "work.$t" 2>&1
    $out | Out-File -Encoding utf8 "$t.log"
    $out | Where-Object { $_ -match "RESULT:|FAIL|Error|Fatal|TIMEOUT" } | ForEach-Object {
        Write-Output ("  " + $_)
    }

    # DMA 各配置复用同一测试主体；退出码为零但没有通过标记也算失败。
    $name = if ($t -like 'tb_video_dma*') { 'tb_video_dma' } else { $t }
    if ($LASTEXITCODE -ne 0 -or !($out -match "RESULT: $name PASSED") -or
        ($out -match 'RESULT:.*FAILED|TIMEOUT|Fatal|FAILURES|\*\* Error:')) {
        $failed += $t
    }
}

Pop-Location

if ($failed.Count -gt 0) {
    Write-Output ""
    Write-Output ("FAILED: " + ($failed -join ", "))
    exit 1
}

Write-Output ""
Write-Output "All requested tests passed."
