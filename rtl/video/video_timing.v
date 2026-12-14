// 文件：video_timing.v
// 功能：根据有效区、前肩、同步宽度和后肩产生光栅坐标与行场时序。

`timescale 1ns / 1ps
`default_nettype none

module video_timing #(
    parameter integer H_ACTIVE = 1280,
    parameter integer H_FRONT  = 48,
    parameter integer H_SYNC   = 112,
    parameter integer H_BACK   = 248,
    parameter integer V_ACTIVE = 1024,
    parameter integer V_FRONT  = 1,
    parameter integer V_SYNC   = 3,
    parameter integer V_BACK   = 29,
    // 同步极性：0 低有效，1 高有效。
    parameter integer H_SYNC_POL = 0,
    parameter integer V_SYNC_POL = 0
) (
    input  wire        clk_pix,
    input  wire        rst_n,
    output reg         hsync,
    output reg         vsync,
    output reg         de,
    output reg  [11:0] x,
    output reg  [11:0] y,
    output reg         line_start,
    output reg         frame_start
);

    localparam integer H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;
    localparam integer V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;

    localparam HS_INV = (H_SYNC_POL == 0) ? 1'b1 : 1'b0;
    localparam VS_INV = (V_SYNC_POL == 0) ? 1'b1 : 1'b0;

    reg [11:0] h_cnt;
    reg [11:0] v_cnt;

    wire h_active = (h_cnt < H_ACTIVE);
    wire v_active = (v_cnt < V_ACTIVE);
    wire hs_raw   = (h_cnt >= H_ACTIVE + H_FRONT) &&
                    (h_cnt <  H_ACTIVE + H_FRONT + H_SYNC);
    wire vs_raw   = (v_cnt >= V_ACTIVE + V_FRONT) &&
                    (v_cnt <  V_ACTIVE + V_FRONT + V_SYNC);

    reg hs_s1, vs_s1, de_s1;

    always @(posedge clk_pix or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt       <= 12'd0;
            v_cnt       <= 12'd0;
            x           <= 12'd0;
            y           <= 12'd0;
            line_start  <= 1'b0;
            frame_start <= 1'b0;
            hs_s1       <= 1'b0;
            vs_s1       <= 1'b0;
            de_s1       <= 1'b0;
            hsync       <= 1'b0;
            vsync       <= 1'b0;
            de          <= 1'b0;
        end else begin
            // 计数包含消隐区，行末进位，帧末回绕。
            if (h_cnt == H_TOTAL - 1) begin
                h_cnt <= 12'd0;
                v_cnt <= (v_cnt == V_TOTAL - 1) ? 12'd0 : v_cnt + 12'd1;
            end else begin
                h_cnt <= h_cnt + 12'd1;
            end

            x           <= h_cnt;
            y           <= v_cnt;
            line_start  <= (h_cnt == 12'd0);
            frame_start <= (h_cnt == 12'd0) && (v_cnt == 12'd0);

            // 同步输出相对坐标延迟，匹配存储器读延迟。
            hs_s1 <= hs_raw;
            vs_s1 <= vs_raw;
            de_s1 <= h_active && v_active;
            hsync <= hs_s1 ^ HS_INV;
            vsync <= vs_s1 ^ VS_INV;
            de    <= de_s1;
        end
    end

endmodule

`default_nettype wire
