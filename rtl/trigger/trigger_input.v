// 文件：trigger_input.v
// 功能：异步触发输入经两级同步和消抖后，输出稳定电平和单周期脉冲。

`timescale 1ns / 1ps
`default_nettype none

module trigger_input #(
    parameter integer DEBOUNCE_CYCLES     = 100,
    parameter integer MIN_INTERVAL_CYCLES = 1000
) (
    input  wire clk,
    input  wire rst_n,
    input  wire trig_i,
    output reg  trig_pulse,
    output reg  trig_level
);

    (* ASYNC_REG = "TRUE" *) reg [1:0] sync_q;
    reg        raw_q;
    reg [15:0] deb_cnt;
    reg [15:0] hold_cnt;
    reg        hold;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sync_q     <= 2'b00;
            raw_q      <= 1'b0;
            deb_cnt    <= 16'd0;
            hold_cnt   <= 16'd0;
            hold       <= 1'b0;
            trig_level <= 1'b0;
            trig_pulse <= 1'b0;
        end else begin
            sync_q     <= {sync_q[0], trig_i};
            trig_pulse <= 1'b0;

            // 输入连续稳定达到阈值才更新消抖结果。
            if (sync_q[1] != raw_q) begin
                if (deb_cnt >= DEBOUNCE_CYCLES) begin
                    raw_q   <= sync_q[1];
                    deb_cnt <= 16'd0;
                end else begin
                    deb_cnt <= deb_cnt + 16'd1;
                end
            end else begin
                deb_cnt <= 16'd0;
            end

            // 保持期间屏蔽重复上升沿。
            if (hold) begin
                if (hold_cnt >= MIN_INTERVAL_CYCLES) begin
                    hold <= 1'b0;
                end else begin
                    hold_cnt <= hold_cnt + 16'd1;
                end
            end

            if (raw_q && !trig_level) begin
                trig_level <= 1'b1;
                if (!hold) begin
                    trig_pulse <= 1'b1;
                    hold       <= 1'b1;
                    hold_cnt   <= 16'd0;
                end
            end else if (!raw_q) begin
                trig_level <= 1'b0;
            end
        end
    end

endmodule

`default_nettype wire
