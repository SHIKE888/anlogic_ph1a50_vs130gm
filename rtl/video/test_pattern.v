// 文件：test_pattern.v
// 功能：由像素坐标生成内部彩条，可在相机未连接时验证显示链路。

`timescale 1ns / 1ps
`default_nettype none

module test_pattern #(
    parameter integer H_ACTIVE = 1024
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [11:0] x,
    input  wire [11:0] y,
    input  wire        de,
    input  wire        frame_start,
    output reg  [23:0] rgb
);

    localparam integer WIDTH = H_ACTIVE / 8;
    wire [2:0] bar = x < WIDTH ? 0 : x < 2*WIDTH ? 1 :
                     x < 3*WIDTH ? 2 : x < 4*WIDTH ? 3 :
                     x < 5*WIDTH ? 4 : x < 6*WIDTH ? 5 : x < 7*WIDTH ? 6 : 7;
    reg [11:0] marker;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) marker <= 0;
        else if (frame_start) marker <= marker >= H_ACTIVE-16 ? 0 : marker+16;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rgb <= 24'h000000;
        end else if (!de) begin
            rgb <= 24'h000000;
        end else if (y < 32 && x >= marker && x < marker + 16) begin
            rgb <= 24'hFFFFFF;
        end else begin
            case (bar)
                3'd0:    rgb <= 24'hFFFFFF;
                3'd1:    rgb <= 24'hFFFF00;
                3'd2:    rgb <= 24'h00FFFF;
                3'd3:    rgb <= 24'h00FF00;
                3'd4:    rgb <= 24'hFF00FF;
                3'd5:    rgb <= 24'hFF0000;
                3'd6:    rgb <= 24'h0000FF;
                default: rgb <= 24'h000000;
            endcase
        end
    end

endmodule

`default_nettype wire
