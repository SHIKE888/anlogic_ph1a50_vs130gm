# 安路 PH1P50：系统、视频、DDR 与 MIPI 接收时钟约束。

# 板载 H4 晶振，50 MHz。
create_clock -name clk_50m -period 20.000 -waveform {0.000 10.000} [get_ports {clk_50m}]

# MIPI 单通道 990 Mb/s，双沿时钟 495 MHz，二分频 247.5 MHz，字节时钟 123.75 MHz。
create_clock -name mipi_hs -period 2.020 -waveform {0.000 1.010} [get_ports {mipi_clk_p}]

# 推导 PLL 和分频时钟；像素与串化时钟分别为 108/540 MHz 或 135/675 MHz。
derive_clocks

# 组间异步，各组内的相关时钟仍检查时序。
set_clock_groups -asynchronous \
    -group [get_clocks {clk_50m}] \
    -group [get_clocks {u_pll_video/u_pll/u_PH1P_PHY_PLL.clkc[0] u_pll_video/u_pll/u_PH1P_PHY_PLL.clkc[1]}] \
    -group [get_clocks {u_ddr/usr_clk}] \
    -group [get_clocks {mipi_hs u_front/u_phy/u_csi_rx_clk_gen/U_io_clk_div_0.clkout u_front/u_phy/u_csi_rx_clk_gen/U_io_clk_div_0.clkdivout u_front/u_phy/u_csi_rx_clk_gen/U_io_clk_div_1.clkdivout}]

# 按键、复位及板外低速控制信号。
set_false_path -from [get_ports {por_n}]
set_false_path -from [get_ports {ext_trig_i}]
set_false_path -from [get_ports {cam_sda}]
set_false_path -from [get_ports {cam_scl}]
set_false_path -to   [get_ports {cam_sda}]
set_false_path -to   [get_ports {cam_scl}]
set_false_path -to   [get_ports {cam_trig}]
set_false_path -to   [get_ports {cam_pdn_n}]
set_false_path -to   [get_ports {led4}]
set_false_path -to   [get_ports {dp_sdi}]
set_false_path -to   [get_ports {dp_lchclk}]
set_false_path -to   [get_ports {dp_sftclk}]
set_false_path -from [get_ports {key3}]

# 数据引脚经输入延迟和双沿采样原语接收，此例外不代表已经验证采样裕量。
set_false_path -from [get_ports {mipi_d_p[*]}]
