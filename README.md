# VS130GM 黑白相机：四通道 MIPI CSI-2 采集与 HDMI 显示

更新日期：2026 年 12 月 15 日

**已上板验证：** SC130GS 黑白传感器可以实时输出 1280×1024 图像。FPGA 将完整帧写入 DDR3，实测约 **240.8 帧/秒**；HDMI 独立扫描，实测约 **75.0 Hz**。采集帧率和显示刷新率不同，并非每个采集帧都送往显示器。

**尚未固化：** 本次只通过 JTAG 加载过 SRAM，未写入板载 SPI Flash。当前源码包含尚未通过仿真的 ISP 改动，**不是板上已验证的版本**。断电后不能保证启动到本项目。

| 版本 | 仓库路径 | 状态 |
|---|---|---|
| 黑白实时预览基线 | `firmware/mono75_verified.bit` | 已上板，含传感器自动曝光、自动增益和预览亮度补偿，不含新增空间滤波 |
| 新增 ISP 开发版 | `firmware/isp_latest.bit` | 清理后重新构建，黑白流水线仿真未通过，未上板，**请勿烧录** |

开发版 SHA-256：`F56BDEF76BCEAFD04D2FE2EF73ACDFA3C7E5023D6B04C3FB3B66C4E9CE8A9437`。TD 报告建立裕量 +0.259 ns、保持裕量 +0.020 ns，静态时序分析覆盖率 98.21%。仍有 `PHY-5060`（时钟与数据混合扇出）和 `RTCLK-5079`（时钟使用局部布线）警告。时序裕量为正不代表 ISP 功能正确。

## 工程目录

- `vs130gs.al`：TD 工程入口。`rtl/` 包含 [顶层模块](rtl/vs130gs_top.v) 和各级数据通路，`al_ip/` 存放厂商 IP，`constraints/` 存放引脚和时序约束。
- `sw/`：传感器初始化表与生成脚本，生成的[寄存器配置说明](docs/04_sensor_config.md)与硬件 ROM 同步更新。
- `sim/`：仿真模型、测试平台和回归脚本。`prj/`：TD 构建和下载脚本。
- `tools/`：串口状态解析与 HDMI 抓图。`firmware/`：已验证的预览位流和最新开发位流。

## 硬件连接

- 开发板：米联客 MLK-F9P-CA05，安路 `PH1P50SBG484`，速度等级 3，系统时钟 50 MHz（H4）。
- 相机：VS-SC130GS-M 黑白全局快门模组，板载 27 MHz 晶振，不需要 FPGA 提供 XCLK。
- 连接顺序：相机 24 针排线 → 自制等长 24 转 40 针转接板 → FEP-VID006-MIPI 子卡 → 开发板。断电接线，确认排线方向，**BANK13 的 ADJ 跳线设为 1.8 V**。
- I²C 默认 7 位地址 `0x30`，时钟 400 kHz。转接板第 37 脚为电源管理信号（低电平运行），第 33 脚为 Trigger0。默认 `TRIGGER_SLAVE=0`，传感器自由运行，无需外部触发。
- HDMI 输出接显示器或 USB 视频采集卡。串口和 JTAG 共用一条 USB 线，本机串口为 `COM36`，115200、8N1。换电脑时请确认端口号。

引脚以 [ADC 约束](constraints/ph1p50_vs130gs.adc) 为准，时序见 [SDC 约束](constraints/ph1p50_vs130gs.sdc)。厂商资料目录列在 `参考文件路径.txt`，仅供查阅。

## 已验证的数据通路

```text
SC130GS → 四通道 CSI-2 → 字节与通道对齐 → RAW10 解包（每拍 4 像素）
        → 每像素保留高 8 位 → DDR3 三缓冲 → 完整帧选择与亮度补偿
        → 灰度复制到 R/G/B → TMDS 编码与串行输出 → HDMI
```

- 每通道 990 Mb/s，恢复字节时钟约 123.75 MHz。RAW10 每行 1600 字节，分辨率 1280×1024。
- [视频 DMA](rtl/ddr/video_dma.v) 每帧搬运 640 页，每页 2048 字节。DDR 保存的是未做预览处理的 **8 位灰度**，不是完整 10 位原始数据。未写完整的帧不参与显示。
- `AUTO_AE=1`：传感器自动曝光和自动增益，初始化后 `0x3E03=0x00`。寄存器以 [初始化表](sw/sc130gs_init.csv) 为准。
- `STABLE_PREVIEW=1`：在显示周期内优先选取采样亮度接近 72/255 的完整帧，代价是最多约一个显示周期的额外延迟。
- `FLICKER_COMP=1`：根据同一帧中间 512 页的亮度采样，将预览增益限制在 0.75～2.5 倍。室内灯光频闪仍可能引起亮度波动；补偿也可能放大噪声、使高光饱和。

### HDMI 显示模式

在 [顶层模块](rtl/vs130gs_top.v) 设置 `SXGA75`。两种模式均为 1280×1024、水平和垂直同步正极性。未实现 EDID 自动协商，75 Hz 是本机已验证的模式，不代表所有显示器的最高刷新率。

| `SXGA75` | 像素时钟 | 水平：有效 + 前肩 + 同步 + 后肩 | 垂直：有效 + 前肩 + 同步 + 后肩 | 刷新率 |
|---|---:|---|---|---:|
| `1`（默认） | 135 MHz | 1280 + 16 + 144 + 248 | 1024 + 1 + 3 + 38 | 约 75 Hz |
| `0` | 108 MHz | 1280 + 48 + 112 + 248 | 1024 + 1 + 3 + 38 | 约 60 Hz |

采集卡在电脑端报告的 1920×1080 是转换后的 USB 视频格式，并非 FPGA 的 HDMI 时序。查看抓图时按 5:4 比例显示，避免画面横向拉伸。

## 新增 ISP 流水线（开发中）

新增处理位于 DDR 读出之后，不改变存入 DDR 的数据。以下是当前源码的设计目标，尚未完成上板验证。

1. **黑电平校正**：先对灰度值减去 `BLACK_LEVEL`，负值截为 0，再应用预览增益并限制到 255。默认 `3` 是 8 位域的暂定值，未经遮光标定。传感器自身也有黑电平和行噪声补偿，不能把寄存器值直接当作 8 位偏置重复扣除。
2. **黑白分支**（默认 `BAYER_ENABLE=0`）：利用两行缓存取得上下左右邻域，抑制孤立异常点、平坦区降噪、轻度锐化，最后通过指数 0.70 的伽马查找表提亮暗部。
3. **可选去马赛克分支**（`BAYER_ENABLE=1`）：仅用于有 Bayer 滤色阵列的彩色模组，按 `BAYER_RED` 指定的红色像素相位做双线性插值。当前黑白模组不需要去马赛克。该分支只通过了合成图案仿真，未用彩色相机实测。

`ISP_ENABLE=0` 可旁路新增 ISP，原有预览补偿仍单独受 `FLICKER_COMP` 控制。要查看最新完整帧的原始 8 位灰度，同时关闭 `ISP_ENABLE`、`FLICKER_COMP` 和 `STABLE_PREVIEW`。内部彩条和 DDR 诊断模式不经过新增 ISP。

### 下一步：先修复仿真，再上板与固化

清理后回归 11 项，10 项通过，唯一失败项为 `tb_mono_isp`。

- `tb_mono_isp` 首次失败在测试图第二行首像素（光栅索引 24，仿真时间 586 ns），输出 245，参考值 97。先核对行缓存换行、邻域有效位、像素与同步延迟及测试平台参考值。运行仿真后查看日志：`sim/work/tb_mono_isp.log`。
- 校正后运行全部回归，重新综合、布局布线，检查时序和关键警告。先用 SRAM 验证实景、暗场、画面边界和串口统计，再确定黑电平参数。
- 上述检查通过后再写入 SPI Flash，执行独立校验、从 Flash 重载并复测，最后断电再上电确认。仅识别到 FPGA 或生成位流都不能证明固化成功。

## 在本机复现

工具：安路 TD `Release_2026.1_SP2`、ModelSim 10.6e、Python 3.10 或更新版本、Windows PowerShell。可用 TD 打开根目录 `vs130gs.al`，顶层为 `vs130gs_top`。以下命令均从工程根目录执行。安装目录不同时，TD 脚本可传 `-TdRoot`，仿真脚本可传 `-ModelSimBin`。串口工具依赖 `pyserial`，可用 `python -m pip install pyserial` 安装。

### 恢复已经验证的 SRAM 预览

已验证位流归档在 `firmware/`，没有构建时间戳，下载脚本会提示 `no build stamp`。确认 SHA-256 与下方一致后再加载，**不要用当前默认构建产物代替此备份**。

```powershell
$bit = 'firmware/mono75_verified.bit'
Get-FileHash $bit -Algorithm SHA256
# 2E7B3BDF2B24CC4E83BB2AE3B41639F6A3BA7F19710D6A82C59AD2BF96378E96
powershell -nop -ep bypass -file prj/flash.ps1 -Mode jtag -Bit $bit
```

### 检查寄存器表、仿真与构建

```powershell
python sw/gen_init_rom.py --check
powershell -nop -ep bypass -file sim/scripts/run_msim.ps1 tb_mono_isp
powershell -nop -ep bypass -file sim/scripts/run_msim.ps1
# 全部仿真通过后再构建
powershell -nop -ep bypass -file prj/run_headless.ps1
Select-String 'SWNS:|HWNS:|coverage' vs130gs_Runs/syn_1/final_timing.rpt
```

修改 `sw/sc130gs_init.csv` 后用 `python sw/gen_init_rom.py` 重新生成 ROM 和配置文档。构建脚本默认输出 `vs130gs_Runs/syn_1/vs130gs.bit`，不会自动写入开发板或覆盖归档。运行目录中的 `al_ip` 是指向工程源 IP 的 NTFS 目录联接，清理时不要沿联接递归删除源文件。

### 串口与 HDMI 抓图

```powershell
python tools/uart_status.py --port COM36 --seconds 60
powershell -nop -ep bypass -file tools/shared_hdmi.ps1 -Frames 48 -Output sim/work/live.png
```

| 串口字段 | 正常参考值或含义 |
|---|---|
| `CK` | 字节时钟约 123750 kHz |
| `HD` | `0A7000D2`，依次回读 `3031/3018/5040/3035`，其中 `5040=00` 表示实景 |
| `WC` / `LV` / `SS` | `0640`（每行 1600 字节）/ `0130` / `EF` |
| `DR` | 通常为 `E000`～`E3FF`，低 10 位为完整写帧计数，循环回绕 |
| `VF` | 高 16 位为检测到的不完整采集帧计数，低 16 位为显示扫描帧计数 |
| `DP` / `AE` | `DP` 低 6 位为输入延迟档位；`AE` 为曝光及增益相关寄存器顺序回读值 |

## 已验证基线的实测记录

以下数据仅对应 `firmware/mono75_verified.bit`，输入延迟档位为 1，不适用于新增 ISP 版本。

- 89.735 秒内记录到 21,608 次完整写帧、6,733 次显示扫描，分别约为 **240.798 帧/秒** 和 **75.032 Hz**。
- 430 条串口报告未见 DMA 错误标志、异常行长或行数，但累计检测到 **7 个不完整输入帧**，约占 0.032%。主动选择显示帧与输入缺帧是两件事。尚未检查有效载荷 CRC，不能认定链路零误码或零丢帧。
- TD 建立时间裕量 +0.932 ns，保持时间裕量 +0.021 ns，静态时序分析覆盖率 97.92%。仍有 `PHY-5060`、`RTCLK-5079` 时钟布线警告。
