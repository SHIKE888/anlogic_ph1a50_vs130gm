# 通过共享模式读取 UVC 视频，不改采集格式，不中断其他应用。
param([string]$Output='sim/work/live.png', [ValidateRange(1,10000)][int]$Frames=24)
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
# 将带返回值与无返回值的 WinRT 异步操作分别转换为可等待的任务。
function Wait-WinRT($Operation, [Type]$ResultType) {
    $name = if ($ResultType) { 'IAsyncOperation`1' } else { 'IAsyncAction' }
    $method = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq $name
    }
    if ($ResultType) {
        return $method.MakeGenericMethod($ResultType).Invoke($null,@($Operation)).GetAwaiter().GetResult()
    }
    $method.Invoke($null,@($Operation)).GetAwaiter().GetResult() | Out-Null
}
$di = [Windows.Devices.Enumeration.DeviceInformation,Windows.Devices.Enumeration,ContentType=WindowsRuntime]
$devices = Wait-WinRT ($di::FindAllAsync([Windows.Devices.Enumeration.DeviceClass]::VideoCapture)) ([Windows.Devices.Enumeration.DeviceInformationCollection])
$item = $devices | Where-Object { $_.Name -in 'USB3.0 UHD','USB2.0 HD' } | Select-Object -First 1
if (!$item) { throw 'No supported HDMI capture card found' }
$cap = [Windows.Media.Capture.MediaCapture,Windows.Media.Capture,ContentType=WindowsRuntime]::new()
$cfg = [Windows.Media.Capture.MediaCaptureInitializationSettings,Windows.Media.Capture,ContentType=WindowsRuntime]::new()
$cfg.MemoryPreference = 'Cpu'
$cfg.VideoDeviceId = $item.Id
$cfg.StreamingCaptureMode = 'Video'
$cfg.SharingMode = 'SharedReadOnly'
$reader = $null
try {
    Wait-WinRT ($cap.InitializeAsync($cfg))
    $src = $cap.FrameSources | ForEach-Object Value | Select-Object -First 1
    $reader = Wait-WinRT ($cap.CreateFrameReaderAsync($src,'ARGB32')) ([Windows.Media.Capture.Frames.MediaFrameReader,Windows.Media.Capture,ContentType=WindowsRuntime])
    $status = Wait-WinRT ($reader.StartAsync()) ([Windows.Media.Capture.Frames.MediaFrameReaderStartStatus])
    if ($status -ne 'Success') { throw "UVC reader: $status" }
    Start-Sleep -Seconds 2
    $means = @()
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path)) | Out-Null
    for ($i=0; $i -lt $Frames; $i++) {
        Start-Sleep -Milliseconds 73
        $fr = $reader.TryAcquireLatestFrame()
        if (!$fr) { throw 'No shared frame available' }
        try {
            $bmp = $fr.VideoMediaFrame.SoftwareBitmap
            $w = $bmp.PixelWidth; $h = $bmp.PixelHeight
            $buf = [Windows.Storage.Streams.Buffer,Windows.Storage.Streams,ContentType=WindowsRuntime]::new($w*$h*4)
            $bmp.CopyToBuffer($buf)
            $bytes = [System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions]::ToArray($buf)
            # 每隔 16 行、16 列抽取绿色分量估计灰度均值，仅保存最后一帧。
            $sum = 0; $n = 0
            for ($y=4; $y -lt $h; $y+=16) {
                for ($x=4; $x -lt $w; $x+=16) {
                    $sum += $bytes[4*($w*$y+$x)+1]; $n++
                }
            }
            $means += [math]::Round($sum/$n,2)
            if ($i -eq $Frames-1) {
                $fmt = [Drawing.Imaging.PixelFormat]::Format32bppRgb
                $image = [Drawing.Bitmap]::new($w,$h,$fmt)
                try {
                    $data = $image.LockBits([Drawing.Rectangle]::new(0,0,$w,$h),'WriteOnly',$fmt)
                    try { [Runtime.InteropServices.Marshal]::Copy($bytes,0,$data.Scan0,$bytes.Length) }
                    finally { $image.UnlockBits($data) }
                    $image.Save($path,[Drawing.Imaging.ImageFormat]::Png)
                } finally { $image.Dispose() }
            }
        } finally { $fr.Dispose() }
    }
    "USB $w x $h, sampled monochrome DN, last frame saved to $path"
    $means | Measure-Object -Minimum -Maximum -Average | Format-List Count,Minimum,Average,Maximum
} finally {
    try {
        if ($reader) {
            try { if ($status -eq 'Success') { Wait-WinRT ($reader.StopAsync()) } }
            finally { $reader.Dispose() }
        }
    } finally { $cap.Dispose() }
}
