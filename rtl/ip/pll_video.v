// 文件：pll_video.v
// 功能：由 50 MHz 产生同源的像素时钟与五倍频串行时钟。

`timescale 1ns / 1ps
`default_nettype none

module pll_video #(parameter SXGA75=0) (
    input  wire clk_in,
    input  wire rst_n,
    output wire clk_pix,
    output wire clk_pix5,
    output wire locked
);

`ifdef SIMULATION
    // 仿真模型直接生成时钟，并模拟锁定延迟。
    reg clk_pix_r  = 1'b0;
    reg clk_pix5_r = 1'b0;

    always #(SXGA75 ? 3.703704 : 4.62963) clk_pix_r  = ~clk_pix_r;
    always #(SXGA75 ? 0.740741 : 0.925926) clk_pix5_r = ~clk_pix5_r;

    reg locked_r = 1'b0;
    initial begin
        #100 locked_r = 1'b1;
    end

    assign clk_pix  = clk_pix_r;
    assign clk_pix5 = clk_pix5_r;
    assign locked   = locked_r;
`else
    wire clk0_raw;

    // 75 Hz 模式下 VCO 为 50/4×108=1350 MHz，60 Hz 模式为 50/5×108=1080 MHz。
    // 两路分别除以 10 和 2，得到 135/675 MHz 或 108/540 MHz。
    ph1p_phy_pll_wrapper #(
        .FBKCLK              ("VCO_PHASE0"),
        .FBKCLK_INT          ("VCO_PHASE0"),
        .FIN                 ("50.000000000"),
        .REFCLK_DIV          (SXGA75 ? 4 : 5),
        .FBCLK_DIV           (108),
        .CLKC0_ENABLE        ("ENABLE"),
        .CLKC0_DIV           (10),
        .CLKC0_CPHASE        (9),
        .CLKC0_FPHASE        (0),
        .CLKC0_FPHASE_RSTSEL (0),
        .CLKC0_DUTY50        ("ENABLE"),
        .CLKC0_DUTY_INT      (5),
        .CLKC1_ENABLE        ("ENABLE"),
        .CLKC1_DIV           (2),
        .CLKC1_CPHASE        (1),
        .CLKC1_FPHASE        (0),
        .CLKC1_FPHASE_RSTSEL (0),
        .CLKC1_DUTY50        ("ENABLE"),
        .CLKC1_DUTY_INT      (1),
        .PLL_USR_RST         ("ENABLE"),
        .PLL_FEED_TYPE       ("INTERNAL"),
        .PLL_FASTLOOP        ("DISABLE"),
        .LPF_RES             (3),
        .LPF_CAP             (16),
        .ICP_CUR             (0),
        .PHASE_PATH_SEL      (0),
        .DYN_PHASE_PATH_SEL  ("DISABLE"),
        .DYN_FPHASE_EN       ("DISABLE"),
        .PI_OUT_SEL          ("NORMAL"),
        .PI_FRAC_EN          ("DISABLE"),
        .CLKC0_PI_SHIFT_EN   ("DISABLE"),
        .FEEDBK_MODE         ("NOCOMP"),
        .DYN_CPHASE_EN       ("DISABLE")
    ) u_pll (
        .refclk    (clk_in),
        .reset     (~rst_n),
        .refclk_rst(1'b0),
        .fbclk     (1'b0),
        .clk0_en   (1'b1),
        .clk0_out  (clk0_raw),
        .clkb0_out (),
        .clk1_en   (1'b1),
        .clk1_out  (clk_pix5),
        .clkb1_out (),
        .clk2_en   (1'b0), .clk2_out (), .clkb2_out (),
        .clk3_en   (1'b0), .clk3_out (), .clkb3_out (),
        .clk4_en   (1'b0), .clk4_out (), .clkb4_out (),
        .clk5_en   (1'b0), .clk5_out (), .clkb5_out (),
        .clk6_en   (1'b0), .clk6_out (), .clkb6_out (),
        .lock      (locked),
        .pllpd     (1'b0),
        .wakeup    (1'b1),
        .clkc_rst  (2'b00),
        .cps_step  (1'b0),
        .drp_clk   (1'b0),
        .drp_rstn  (1'b1),
        .drp_sel   (1'b0),
        .drp_rd    (1'b0),
        .drp_wr    (1'b0),
        .drp_addr  (8'h00),
        .drp_wdata (8'h00),
        .drp_err   (),
        .drp_rdy   (),
        .drp_rdata (),
        .psclk     (1'b0),
        .psclksel  (3'b000),
        .psstep    (1'b0),
        .psdown    (1'b0),
        .psdone    (),
        .ssc_reset (1'b0)
    );

    PH1P_LOGIC_BUFG u_bufg_pix (
        .i (clk0_raw),
        .o (clk_pix)
    );
`endif

endmodule

`default_nettype wire
