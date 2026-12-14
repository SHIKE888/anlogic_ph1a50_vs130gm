// 文件：trigger_gen.v
// 功能：选择触发源，限制相邻触发间隔并生成指定曝光宽度的 Trigger0 脉冲。

`timescale 1ns / 1ps
`default_nettype none

module trigger_gen #(
    parameter integer CLK_HZ          = 50_000_000,
    parameter integer EXPO_NS         = 1_000_000,
    parameter integer MIN_PERIOD_NS   = 34_000_000,
    parameter integer TIMER_PERIOD_NS = 33_333_333
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [1:0]  source,
    input  wire        ext_pulse,
    input  wire        sync_pulse,
    input  wire        enable,

    output reg         trig_out,
    output reg         trig_ack,
    output reg  [15:0] trig_count,
    output reg         busy
);

    // 将纳秒参数换算为时钟周期，避免使用 64 位运算。
    localparam integer EXPO_CYC  = ((CLK_HZ / 1000) * (EXPO_NS / 1000)) / 1000 + 1;
    localparam integer MIN_CYC   = ((CLK_HZ / 1000) * (MIN_PERIOD_NS / 1000)) / 1000;
    localparam integer TIMER_CYC = ((CLK_HZ / 1000) * (TIMER_PERIOD_NS / 1000)) / 1000;

    reg [31:0] timer_cnt;
    reg        timer_tick;
    reg [31:0] width_cnt;
    reg [31:0] cool_cnt;
    reg        cooling;

    wire request = (source == 2'b00) ? ext_pulse  :
                   (source == 2'b01) ? timer_tick : sync_pulse;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            timer_cnt  <= 32'd0;
            timer_tick <= 1'b0;
            width_cnt  <= 32'd0;
            cool_cnt   <= 32'd0;
            cooling    <= 1'b0;
            trig_out   <= 1'b0;
            trig_ack   <= 1'b0;
            trig_count <= 16'd0;
            busy       <= 1'b0;
        end else begin
            timer_tick <= 1'b0;
            trig_ack   <= 1'b0;

            // 定时模式才运行周期计数器。
            if (source == 2'b01) begin
                if (timer_cnt >= TIMER_CYC) begin
                    timer_cnt  <= 32'd0;
                    timer_tick <= 1'b1;
                end else begin
                    timer_cnt <= timer_cnt + 32'd1;
                end
            end else begin
                timer_cnt <= 32'd0;
            end

            // 冷却计数结束前不接受下一次请求。
            if (cooling) begin
                if (cool_cnt >= MIN_CYC) begin
                    cooling <= 1'b0;
                end else begin
                    cool_cnt <= cool_cnt + 32'd1;
                end
            end

            // 高电平持续时间决定从模式曝光长度。
            if (trig_out) begin
                if (width_cnt >= EXPO_CYC) begin
                    trig_out  <= 1'b0;
                    busy      <= 1'b0;
                    width_cnt <= 32'd0;
                end else begin
                    width_cnt <= width_cnt + 32'd1;
                end
            end else if (enable && request && !cooling) begin
                trig_out   <= 1'b1;
                trig_ack   <= 1'b1;
                busy       <= 1'b1;
                width_cnt  <= 32'd0;
                cool_cnt   <= 32'd0;
                cooling    <= 1'b1;
                trig_count <= trig_count + 16'd1;
            end
        end
    end

endmodule

`default_nettype wire
