// 文件：uart_tx.v
// 功能：发送 8N1 串口数据；空闲时接收单拍 send 请求，先发最低位。

`timescale 1ns / 1ps
`default_nettype none

module uart_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] data,
    input  wire       send,
    output reg        busy,
    output reg        tx
);

    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;

    reg [15:0] div_cnt;
    reg [3:0]  bit_idx;
    reg [9:0]  shifter;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_cnt <= 16'd0;
            bit_idx <= 4'd0;
            shifter <= 10'h3FF;
            busy    <= 1'b0;
            tx      <= 1'b1;
        end else if (!busy) begin
            tx <= 1'b1;
            if (send) begin
                shifter <= {1'b1, data, 1'b0};
                bit_idx <= 4'd0;
                div_cnt <= 16'd0;
                busy    <= 1'b1;
                // 起始位拉低。
                tx      <= 1'b0;
            end
        end else begin
            if (div_cnt == CLKS_PER_BIT - 1) begin
                div_cnt <= 16'd0;
                if (bit_idx == 4'd9) begin
                    busy <= 1'b0;
                    tx   <= 1'b1;
                end else begin
                    bit_idx <= bit_idx + 4'd1;
                    tx      <= shifter[bit_idx + 4'd1];
                end
            end else begin
                div_cnt <= div_cnt + 16'd1;
            end
        end
    end

endmodule

`default_nettype wire
