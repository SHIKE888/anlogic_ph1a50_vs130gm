// 文件：csi_rx_hs_data_phy.v
// 功能：对单路高速输入执行延迟和双沿采样，输出并行数据。
// 来源：米联客 mipi_csi_lpfree 适配版，保留原模块的隐式网络设置。

`timescale 1 ps / 1 ps

`default_nettype wire

module csi_rx_hs_data_phy #(
    parameter DEVICE = "PH2"
)(
    input  wire               I_rxclk,
    input  wire               I_rxclk_div_x2,
    input  wire               I_rxclk_div_x4,
    input  wire               I_reset_n,
    input  wire               I_hs_data_p,
    input  wire [5:0]         I_delay_value,
    input  wire 	          I_delay_vaild,
    output wire [7:0]         O_rx_data,
    output wire 		      O_delay_data_val
	);

    wire        w_hs_data_dalay;
    wire        w_delay_data_val;

   assign     O_delay_data_val = w_delay_data_val;

generate if (DEVICE == "PH1P") begin : gen_ph1p

    wire [3:0] w_rx_data_iddr_p;
    reg  [3:0] r_rx_data_iddr_p;
    reg  [7:0] r_rx_data_byte_p;

    // 本板使用 PH1P。六位延迟码低端补两位零，每档对应四个原语步进。
    PH1P_LOGIC_DYNAMIC_HR_IDELAY #(
      .CAS_MODE ( "NONE"    ),
      .DEVICE   ( "PH1P50"  )
    ) u_idelay_p (
      .i         ( I_hs_data_p            ),
      .dly       ( {I_delay_value, 2'b00} ),
      .o         ( w_hs_data_dalay        ),
      .cas_i     ( 1'b0               ),
      .cas_rtn_i ( 1'b0               ),
      .cas_o     (                    ),
      .cas_rtn_o (                    )
    );

    PH1P_LOGIC_IDDRx2 #(
      .ASYNCRST ( "ENABLE" )
    ) u_iddrx2_p (
      .q3   ( w_rx_data_iddr_p[3] ),
      .q2   ( w_rx_data_iddr_p[2] ),
      .q1   ( w_rx_data_iddr_p[1] ),
      .q0   ( w_rx_data_iddr_p[0] ),
      .pclk ( I_rxclk_div_x2      ),
      .sclk ( I_rxclk_div_x4      ),
      .d    ( w_hs_data_dalay     ),
      .rst  ( ~I_reset_n          )
    );

    // 将相邻两组四位采样拼成一个字节，较早采样的四位放在低位。
    always @(posedge I_rxclk_div_x2)
        r_rx_data_iddr_p <= w_rx_data_iddr_p;

    always @(posedge I_rxclk)
        r_rx_data_byte_p <= {w_rx_data_iddr_p, r_rx_data_iddr_p};

    assign O_rx_data        = r_rx_data_byte_p;
    assign w_delay_data_val = 1'b1;

end
else if (DEVICE == "PH1A") begin : gen_ph1a

    wire [3:0] w_rx_data_iddr;
    reg  [3:0] r_rx_data_iddr;
    reg  [7:0] r_rx_data_byte;

    PH1_LOGIC_DYNAMIC_IDELAY #(
      .WIDTH ( 5 )
    ) u_idelay (
      .i        ( I_hs_data_p           ),
      // PH1A 的延迟使能为电平有效，不能只在装载档位时拉高一拍。
      .indly_en ( 1'b1                  ),
      .in_dly   ( I_delay_value[4:0]    ),
      .o        ( w_hs_data_dalay       )
    );

    PH1_LOGIC_IDDRx2 #(
      .ASYNCRST ( "ENABLE" )
    ) u_iddrx2 (
      .q3   ( w_rx_data_iddr[3] ),
      .q2   ( w_rx_data_iddr[2] ),
      .q1   ( w_rx_data_iddr[1] ),
      .q0   ( w_rx_data_iddr[0] ),
      .pclk ( I_rxclk_div_x2   ),
      .sclk ( I_rxclk_div_x4   ),
      .d    ( w_hs_data_dalay   ),
      .rst  ( ~I_reset_n        )
    );

    // 将相邻两组四位采样拼成一个字节，较早采样的四位放在低位。
    always @(posedge I_rxclk_div_x2)
        r_rx_data_iddr <= w_rx_data_iddr;

    always @(posedge I_rxclk)
        r_rx_data_byte <= {w_rx_data_iddr, r_rx_data_iddr};

    assign O_rx_data       = r_rx_data_byte;
    assign w_delay_data_val = 1'b1;

end
else begin : gen_ph2

    PH2_LOGIC_HP_ISERDES #(
      .MODE         ( "DDR18"    ),
      .DLY_MODE     ( "ENABLE"  )
    ) u_PH2_LOGIC_HP_ISERDES (
      .pclk         ( I_rxclk           ),
      .sclk         ( I_rxclk_div_x4    ),
      .rst_n        ( I_reset_n         ),
      .idata        ( I_hs_data_p       ),
      .odata_vld    ( w_delay_data_val  ),
      .odata        ( O_rx_data         ),
      .dl_en_n      ( ~I_delay_vaild    ),
      .dl_type      ( 2'b10             ),
      .dl_code      ( I_delay_value     )
    );

end endgenerate

endmodule
