// 文件：seg_blank.v
// 功能：上电时移入 16 个零并锁存一次，随后引脚保持高电平以熄灭共用的 LED。

`timescale 1ns / 1ps
`default_nettype none

module seg_blank #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer SCK_HZ = 1_000_000
) (
    input  wire clk,
    input  wire rst_n,

    output reg  sdi,
    output reg  sftclk,
    output reg  lchclk
);

    localparam integer HALF = CLK_HZ / SCK_HZ / 2;
    localparam integer BITS = 16;

    localparam [1:0] S_SHIFT = 2'd0,
                     S_LATCH = 2'd1,
                     S_IDLE  = 2'd2;

    reg [1:0]  state;
    reg [15:0] div;
    reg [4:0]  bits;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state  <= S_SHIFT;
            div    <= 16'd0;
            bits   <= BITS[4:0];
            sdi    <= 1'b0;
            sftclk <= 1'b0;
            lchclk <= 1'b0;
        end else begin
            case (state)
                S_SHIFT: begin
                    if (div == HALF - 1) begin
                        div <= 16'd0;
                        if (!sftclk) begin
                            sftclk <= 1'b1;
                        end else begin
                            sftclk <= 1'b0;
                            if (bits == 5'd1) state <= S_LATCH;
                            else              bits  <= bits - 5'd1;
                        end
                    end else begin
                        div <= div + 16'd1;
                    end
                end

                S_LATCH: begin
                    if (div == HALF - 1) begin
                        div <= 16'd0;
                        if (!lchclk) lchclk <= 1'b1;
                        else         state  <= S_IDLE;
                    end else begin
                        div <= div + 16'd1;
                    end
                end

                default: begin
                    sdi    <= 1'b1;
                    sftclk <= 1'b1;
                    lchclk <= 1'b1;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
