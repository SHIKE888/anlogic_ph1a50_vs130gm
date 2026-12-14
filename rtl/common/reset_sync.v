// 文件：reset_sync.v
// 功能：异步断言复位，在目标时钟域逐级同步释放。

`timescale 1ns / 1ps
`default_nettype none

module reset_sync #(
    parameter integer STAGES = 3
) (
    input  wire clk,
    input  wire arst_n,
    output wire rst_n
);

    reg [STAGES-1:0] sync_q;

    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            sync_q <= {STAGES{1'b0}};
        end else begin
            sync_q <= {sync_q[STAGES-2:0], 1'b1};
        end
    end

    assign rst_n = sync_q[STAGES-1];

endmodule

`default_nettype wire
