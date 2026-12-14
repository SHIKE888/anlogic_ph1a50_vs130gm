// 文件：hdmi_ser10.v
// 功能：每个像素装入十位码字，在五倍像素时钟的双沿依次发送。

`timescale 1ns / 1ps
`default_nettype none

module hdmi_ser10 (
    input  wire clk_pix,
    input  wire clk_pix5,
    input  wire rst_n,
    input  wire [9:0] din,
    output wire ser_p
);

`ifndef SIMULATION
    // 硬件使用 PH1P 的 DDRX5 串化原语。
    reg [9:0] data;
    always @(posedge clk_pix) data <= din;
    PH1P_LOGIC_HR_OSERDES #(.ODDRMODE("DDRX5")) u_oserdes (
        .sclk(clk_pix5), .pclk(clk_pix), .rst(~rst_n),
        .idata(data), .odata(ser_p)
    );
`else
    // 行为模型在每个时钟边沿推进一位，索引回绕时装入下一码字。
    reg [9:0] sh;
    reg [9:0] sh_q;
    reg [3:0] bi;
    reg       ser_q;

    initial begin
        sh    = 10'd0;
        sh_q  = 10'd0;
        bi    = 4'd0;
        ser_q = 1'b0;
    end

    always @(posedge clk_pix) begin
        sh <= din;
    end

    always @(clk_pix5) begin
        ser_q <= sh_q[bi];
        bi    <= (bi == 4'd9) ? 4'd0 : bi + 4'd1;
        if (bi == 4'd9) begin
            sh_q <= sh;
        end
    end

    assign ser_p = ser_q;
`endif

endmodule

`default_nettype wire
