// 文件：sc130gs_regmap.vh
// 功能：SC130GS 运行时寄存器定义；上电表以 sw/sc130gs_init.csv 为准。

`ifndef SC130GS_REGMAP_VH
`define SC130GS_REGMAP_VH

// 触发控制位 7 使能触发，位 0 选择从模式；Trigger0 高电平决定曝光时间。
`define SC_REG_TRIG_CTRL    16'h3234
`define SC_TRIG_MODE_MASTER 8'h00
`define SC_TRIG_MODE_SLAVE  8'h81

// 曝光由 0x3E01、0x3E02 拼接，增益编码取决于 0x3E03。
`define SC_REG_EXPO_H       16'h3E01
`define SC_REG_EXPO_L       16'h3E02
// 位 1 和位 0 分别控制手动增益和手动曝光。
`define SC_REG_AEC_CTRL     16'h3E03
`define SC_REG_AGAIN_H      16'h3E08
`define SC_REG_AGAIN_L      16'h3E09

`define SC_CHIP_ID_EXPECTED 16'h0130

`endif
