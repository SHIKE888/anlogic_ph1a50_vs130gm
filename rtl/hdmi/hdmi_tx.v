// 文件：hdmi_tx.v
// 功能：将 RGB 与消隐期同步信号编码成三路 TMDS 数据，并输出差分时钟。

`timescale 1ns / 1ps
`default_nettype none

module hdmi_tx (
    input  wire        clk_pix,
    input  wire        clk_pix5,
    input  wire        rst_n,

    input  wire [7:0]  r,
    input  wire [7:0]  g,
    input  wire [7:0]  b,
    input  wire        de,
    input  wire        hsync,
    input  wire        vsync,

    output wire [2:0]  tx_p,
    output wire        clk_p
);

    wire [9:0] enc_b, enc_g, enc_r;

    tmds_encoder u_enc_b (
        .clk  (clk_pix),
        .rst_n(rst_n),
        .din  (b),
        .ctrl ({vsync, hsync}),
        .de   (de),
        .dout (enc_b)
    );

    tmds_encoder u_enc_g (
        .clk  (clk_pix),
        .rst_n(rst_n),
        .din  (g),
        .ctrl (2'b00),
        .de   (de),
        .dout (enc_g)
    );

    tmds_encoder u_enc_r (
        .clk  (clk_pix),
        .rst_n(rst_n),
        .din  (r),
        .ctrl (2'b00),
        .de   (de),
        .dout (enc_r)
    );

    hdmi_ser10 u_ser_b (
        .clk_pix  (clk_pix),
        .clk_pix5 (clk_pix5),
        .rst_n    (rst_n),
        .din      (enc_b),
        .ser_p    (tx_p[0])
    );

    hdmi_ser10 u_ser_g (
        .clk_pix  (clk_pix),
        .clk_pix5 (clk_pix5),
        .rst_n    (rst_n),
        .din      (enc_g),
        .ser_p    (tx_p[1])
    );

    hdmi_ser10 u_ser_r (
        .clk_pix  (clk_pix),
        .clk_pix5 (clk_pix5),
        .rst_n    (rst_n),
        .din      (enc_r),
        .ser_p    (tx_p[2])
    );

    // 时钟对与数据对使用相同串化器，每像素发送五个 1 和五个 0。
    localparam [9:0] TMDS_CLK_CODE = 10'b1111100000;

    hdmi_ser10 u_ser_clk (
        .clk_pix  (clk_pix),
        .clk_pix5 (clk_pix5),
        .rst_n    (rst_n),
        .din      (TMDS_CLK_CODE),
        .ser_p    (clk_p)
    );

endmodule

`default_nettype wire
