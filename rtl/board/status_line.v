// 文件：status_line.v
// 功能：定时锁存链路状态，按固定字段顺序发送十六进制串口报告。

`timescale 1ns / 1ps
`default_nettype none

module status_line #(
    parameter integer CLK_HZ      = 50_000_000,
    parameter integer BAUD        = 115200,
    parameter integer INTERVAL_MS = 200
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [19:0] ck_khz,
    input  wire [15:0] wc,
    input  wire [7:0]  lane_stat,
    input  wire [7:0]  status,
    input  wire [15:0] dp,
    // WN 为帧号和行数，HN 为 DMA 状态低字节，LV 为传感器编号。
    input  wire [15:0] frame_lines,
    input  wire [7:0]  dma_state,
    input  wire [15:0] sensor_id,
    input  wire [31:0] hd,
    input  wire [39:0] ae,
    input  wire [31:0] vf,
    input  wire [15:0] dr,

    output wire        tx,
    output wire        busy_o
);

    localparam integer LEN      = 106;
    localparam integer TICK_MAX = CLK_HZ / 1000 * INTERVAL_MS;

    function [7:0] hex1;
        input [3:0] v;
        begin
            hex1 = (v < 4'd10) ? (8'h30 + {4'd0, v}) : (8'h37 + {4'd0, v});
        end
    endfunction

    // 整行共用一次快照，防止同一数值的不同半字节来自不同采样时刻。
    reg [19:0] snap_ck_khz;
    reg [15:0] snap_wc;
    reg [7:0] snap_lane_stat;
    reg [7:0] snap_status;
    reg [15:0] snap_dp;
    reg [15:0] snap_frame_lines;
    reg [7:0] snap_dma_state;
    reg [15:0] snap_sensor_id;
    reg [31:0] snap_hd;
    reg [39:0] snap_ae;
    reg [31:0] snap_vf;
    reg [15:0] snap_dr;

    function [7:0] mbyte;
        input [7:0] i;
        begin
            case (i)
                8'd0 : mbyte = 8'h43;
                8'd1 : mbyte = 8'h4B;
                8'd2 : mbyte = 8'h3D;
                8'd3 : mbyte = hex1(snap_ck_khz[19:16]);
                8'd4 : mbyte = hex1(snap_ck_khz[15:12]);
                8'd5 : mbyte = hex1(snap_ck_khz[11:8]);
                8'd6 : mbyte = hex1(snap_ck_khz[7:4]);
                8'd7 : mbyte = hex1(snap_ck_khz[3:0]);
                8'd8 : mbyte = 8'h20;
                8'd9 : mbyte = 8'h57;
                8'd10: mbyte = 8'h43;
                8'd11: mbyte = 8'h3D;
                8'd12: mbyte = hex1(snap_wc[15:12]);
                8'd13: mbyte = hex1(snap_wc[11:8]);
                8'd14: mbyte = hex1(snap_wc[7:4]);
                8'd15: mbyte = hex1(snap_wc[3:0]);
                8'd16: mbyte = 8'h20;
                8'd17: mbyte = 8'h4C;
                8'd18: mbyte = 8'h53;
                8'd19: mbyte = 8'h3D;
                8'd20: mbyte = hex1(snap_lane_stat[7:4]);
                8'd21: mbyte = hex1(snap_lane_stat[3:0]);
                8'd22: mbyte = 8'h20;
                8'd23: mbyte = 8'h57;
                8'd24: mbyte = 8'h4E;
                8'd25: mbyte = 8'h3D;
                8'd26: mbyte = hex1(snap_frame_lines[15:12]);
                8'd27: mbyte = hex1(snap_frame_lines[11:8]);
                8'd28: mbyte = hex1(snap_frame_lines[7:4]);
                8'd29: mbyte = hex1(snap_frame_lines[3:0]);
                8'd30: mbyte = 8'h20;
                8'd31: mbyte = 8'h48;
                8'd32: mbyte = 8'h4E;
                8'd33: mbyte = 8'h3D;
                8'd34: mbyte = hex1(snap_dma_state[7:4]);
                8'd35: mbyte = hex1(snap_dma_state[3:0]);
                8'd36: mbyte = 8'h20;
                8'd37: mbyte = 8'h4C;
                8'd38: mbyte = 8'h56;
                8'd39: mbyte = 8'h3D;
                8'd40: mbyte = hex1(snap_sensor_id[15:12]);
                8'd41: mbyte = hex1(snap_sensor_id[11:8]);
                8'd42: mbyte = hex1(snap_sensor_id[7:4]);
                8'd43: mbyte = hex1(snap_sensor_id[3:0]);
                8'd44: mbyte = 8'h20;
                8'd45: mbyte = 8'h53;
                8'd46: mbyte = 8'h53;
                8'd47: mbyte = 8'h3D;
                8'd48: mbyte = hex1(snap_status[7:4]);
                8'd49: mbyte = hex1(snap_status[3:0]);
                8'd50: mbyte = 8'h20;
                8'd51: mbyte = 8'h44;
                8'd52: mbyte = 8'h50;
                8'd53: mbyte = 8'h3D;
                8'd54: mbyte = hex1(snap_dp[15:12]);
                8'd55: mbyte = hex1(snap_dp[11:8]);
                8'd56: mbyte = hex1(snap_dp[7:4]);
                8'd57: mbyte = hex1(snap_dp[3:0]);
                8'd58: mbyte = 8'h20;
                8'd59: mbyte = 8'h48;
                8'd60: mbyte = 8'h44;
                8'd61: mbyte = 8'h3D;
                8'd62: mbyte = hex1(snap_hd[31:28]);
                8'd63: mbyte = hex1(snap_hd[27:24]);
                8'd64: mbyte = hex1(snap_hd[23:20]);
                8'd65: mbyte = hex1(snap_hd[19:16]);
                8'd66: mbyte = hex1(snap_hd[15:12]);
                8'd67: mbyte = hex1(snap_hd[11:8]);
                8'd68: mbyte = hex1(snap_hd[7:4]);
                8'd69: mbyte = hex1(snap_hd[3:0]);
                8'd70: mbyte = " ";
                8'd71: mbyte = "A";
                8'd72: mbyte = "E";
                8'd73: mbyte = "=";
                8'd74: mbyte = hex1(snap_ae[39:36]);
                8'd75: mbyte = hex1(snap_ae[35:32]);
                8'd76: mbyte = hex1(snap_ae[31:28]);
                8'd77: mbyte = hex1(snap_ae[27:24]);
                8'd78: mbyte = hex1(snap_ae[23:20]);
                8'd79: mbyte = hex1(snap_ae[19:16]);
                8'd80: mbyte = hex1(snap_ae[15:12]);
                8'd81: mbyte = hex1(snap_ae[11:8]);
                8'd82: mbyte = hex1(snap_ae[7:4]);
                8'd83: mbyte = hex1(snap_ae[3:0]);
                8'd84: mbyte = " ";
                8'd85: mbyte = "V";
                8'd86: mbyte = "F";
                8'd87: mbyte = "=";
                8'd88: mbyte = hex1(snap_vf[31:28]);
                8'd89: mbyte = hex1(snap_vf[27:24]);
                8'd90: mbyte = hex1(snap_vf[23:20]);
                8'd91: mbyte = hex1(snap_vf[19:16]);
                8'd92: mbyte = hex1(snap_vf[15:12]);
                8'd93: mbyte = hex1(snap_vf[11:8]);
                8'd94: mbyte = hex1(snap_vf[7:4]);
                8'd95: mbyte = hex1(snap_vf[3:0]);
                8'd96: mbyte = 8'h20;
                8'd97: mbyte = 8'h44;
                8'd98: mbyte = 8'h52;
                8'd99: mbyte = 8'h3D;
                8'd100: mbyte = hex1(snap_dr[15:12]);
                8'd101: mbyte = hex1(snap_dr[11:8]);
                8'd102: mbyte = hex1(snap_dr[7:4]);
                8'd103: mbyte = hex1(snap_dr[3:0]);
                8'd104: mbyte = 8'h0D;
                8'd105: mbyte = 8'h0A;
            endcase
        end
    endfunction

    reg [7:0]  idx;
    reg        sending;
    reg        send;
    reg        pending;
    reg [23:0] tick;
    wire       uart_busy;

    assign busy_o = sending | uart_busy;

    uart_tx #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) u_uart (
        .clk   (clk),
        .rst_n (rst_n),
        .data  (mbyte(idx)),
        .send  (send),
        .busy  (uart_busy),
        .tx    (tx)
    );

    always @(posedge clk) begin
        if(!sending) begin
            snap_ck_khz<=ck_khz;
            snap_wc<=wc;
            snap_lane_stat<=lane_stat;
            snap_status<=status;
            snap_dp<=dp;
            snap_frame_lines<=frame_lines;
            snap_dma_state<=dma_state;
            snap_sensor_id<=sensor_id;
            snap_hd<=hd;
            snap_dr<=dr; snap_ae<=ae; snap_vf<=vf;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            idx     <= 8'd0;
            sending <= 1'b0;
            send    <= 1'b0;
            pending <= 1'b0;
            tick    <= 24'd0;
        end else begin
            send <= 1'b0;

            if (!sending) begin
                if (tick == TICK_MAX - 1) begin
                    tick    <= 24'd0;
                    sending <= 1'b1;
                    idx     <= 8'd0;
                    send    <= 1'b1;
                    pending <= 1'b1;
                end else begin
                    tick <= tick + 24'd1;
                end
            end else if (pending) begin
                // 发送请求后需等忙信号拉高再推进索引，否则会跳过字符。
                if (uart_busy)
                    pending <= 1'b0;
            end else if (!uart_busy) begin
                if (idx == LEN - 1) begin
                    sending <= 1'b0;
                    tick    <= 24'd0;
                end else begin
                    idx     <= idx + 8'd1;
                    send    <= 1'b1;
                    pending <= 1'b1;
                end
            end
        end
    end

endmodule

`default_nettype wire
