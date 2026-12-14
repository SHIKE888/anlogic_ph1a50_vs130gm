// 文件：hdmi_sink_model.v
// 功能：仿真用 TMDS 接收端，恢复并行码字、同步和像素。

`timescale 1ns / 1ps
`default_nettype none

module hdmi_sink_model (
    input  wire        clk_pix,
    input  wire        clk_pix5,
    input  wire        rst_n,
    input  wire [2:0]  tx_p,
    input  wire        clk_p,

    output reg  [7:0]  r_out,
    output reg  [7:0]  g_out,
    output reg  [7:0]  b_out,
    output reg         de_out,
    output reg         hs_out,
    output reg         vs_out,
    output reg  [11:0] x_out,
    output reg  [11:0] y_out,
    output reg         frame_start,
    output reg  [15:0] frame_cnt,
    output reg  [31:0] pixel_cnt,
    output reg  [31:0] error_cnt
);

    localparam [9:0] CTL00 = 10'b1101010100,
                     CTL01 = 10'b0010101011,
                     CTL10 = 10'b0101010100,
                     CTL11 = 10'b1010101011;

    wire unused_clk = clk_p;

    // 每个像素周期接收十位，先收到的位移到最低位。
    reg [9:0] sr0, sr1, sr2;
    reg [9:0] word0, word1, word2;
    reg [3:0] bitpos;

    always @(clk_pix5 or negedge rst_n) begin
        if (!rst_n) begin
            sr0    <= 10'd0;
            sr1    <= 10'd0;
            sr2    <= 10'd0;
            word0  <= 10'd0;
            word1  <= 10'd0;
            word2  <= 10'd0;
            bitpos <= 4'd0;
        end else begin
            sr0 <= {tx_p[0], sr0[9:1]};
            sr1 <= {tx_p[1], sr1[9:1]};
            sr2 <= {tx_p[2], sr2[9:1]};

            if (bitpos == 4'd9) begin
                word0  <= {tx_p[0], sr0[9:1]};
                word1  <= {tx_p[1], sr1[9:1]};
                word2  <= {tx_p[2], sr2[9:1]};
                bitpos <= 4'd0;
            end else begin
                bitpos <= bitpos + 4'd1;
            end
        end
    end

    // 解码 TMDS 数据。
    function [7:0] tmds_decode;
        input [9:0] w;
        reg   [8:0] qm;
        reg   [7:0] d;
        integer i;
        begin
            qm[8]   = w[8];
            qm[7:0] = w[9] ? ~w[7:0] : w[7:0];
            d[0]    = qm[0];
            for (i = 1; i < 8; i = i + 1) begin
                d[i] = qm[8] ? (qm[i] ^ qm[i-1]) : ~(qm[i] ^ qm[i-1]);
            end
            tmds_decode = d;
        end
    endfunction

    function is_ctl;
        input [9:0] w;
        begin
            is_ctl = (w == CTL00) || (w == CTL01) || (w == CTL10) || (w == CTL11);
        end
    endfunction

    // 收发计数器初相独立，在消隐控制码期间确定循环移位量。
    function [9:0] rot10;
        input [9:0] w;
        input [3:0] r;
        reg   [19:0] d;
        begin
            d    = {w, w};
            rot10 = d >> r;
        end
    endfunction

    reg [3:0] rot;
    reg       rot_locked;

    integer rr;
    reg [3:0] found;
    reg       found_v;

    always @(*) begin
        found_v = 1'b0;
        found   = 4'd0;
        for (rr = 0; rr < 10; rr = rr + 1) begin
            if (!found_v &&
                is_ctl(rot10(word0, rr[3:0])) &&
                is_ctl(rot10(word1, rr[3:0])) &&
                is_ctl(rot10(word2, rr[3:0]))) begin
                found_v = 1'b1;
                found   = rr[3:0];
            end
        end
    end

    always @(posedge clk_pix or negedge rst_n) begin
        if (!rst_n) begin
            rot        <= 4'd0;
            rot_locked <= 1'b0;
        end else if (found_v && !rot_locked) begin
            rot        <= found;
            rot_locked <= 1'b1;
        end
    end

    wire [9:0] w0 = rot10(word0, rot);
    wire [9:0] w1 = rot10(word1, rot);
    wire [9:0] w2 = rot10(word2, rot);

    wire [7:0] dec_r = tmds_decode(w2);
    wire [7:0] dec_g = tmds_decode(w1);
    wire [7:0] dec_b = tmds_decode(w0);

    wire [1:0] ctrl_b = (w0 == CTL00) ? 2'b00 :
                        (w0 == CTL01) ? 2'b01 :
                        (w0 == CTL10) ? 2'b10 :
                        (w0 == CTL11) ? 2'b11 : 2'b00;

    wire de_now = !(is_ctl(w0) && is_ctl(w1) && is_ctl(w2));

    // 根据同步信号重建视频时序。
    reg [11:0] xcnt, ycnt;
    reg        de_q, vs_q;

    always @(posedge clk_pix or negedge rst_n) begin
        if (!rst_n) begin
            r_out       <= 8'd0;
            g_out       <= 8'd0;
            b_out       <= 8'd0;
            de_out      <= 1'b0;
            hs_out      <= 1'b0;
            vs_out      <= 1'b0;
            x_out       <= 12'd0;
            y_out       <= 12'd0;
            frame_start <= 1'b0;
            frame_cnt   <= 16'd0;
            pixel_cnt   <= 32'd0;
            error_cnt   <= 32'd0;
            xcnt        <= 12'd0;
            ycnt        <= 12'd0;
            de_q        <= 1'b0;
            vs_q        <= 1'b0;
        end else begin
            r_out  <= dec_r;
            g_out  <= dec_g;
            b_out  <= dec_b;
            de_out <= de_now;
            hs_out <= ctrl_b[1];
            vs_out <= ctrl_b[0];

            de_q <= de_now;
            vs_q <= ctrl_b[0];

            frame_start <= ctrl_b[0] & ~vs_q;

            if (ctrl_b[0] & ~vs_q) begin
                frame_cnt <= frame_cnt + 16'd1;
                ycnt      <= 12'd0;
                xcnt      <= 12'd0;
            end else if (de_now) begin
                x_out     <= xcnt;
                y_out     <= ycnt;
                xcnt      <= xcnt + 12'd1;
                pixel_cnt <= pixel_cnt + 32'd1;
            end else begin
                xcnt <= 12'd0;
                if (de_q) begin
                    ycnt <= ycnt + 12'd1;
                end
            end
        end
    end

endmodule

`default_nettype wire
