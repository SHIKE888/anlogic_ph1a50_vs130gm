// 文件：mipi_front.v
// 功能：封装米联客接收 PHY，输出逐通道字节、有效位和链路诊断信息。

`timescale 1ns / 1ps
`default_nettype none

module mipi_front #(
    parameter integer LANES       = 4,
    parameter         DEVICE      = "PH1P",
    parameter [5:0]   DELAY_CODE  = 6'd5,
    parameter integer SWEEP       = 1,
    parameter integer CLK_REF_HZ  = 50_000_000
) (
    input  wire        clk_ref,
    input  wire        rst_n,

    input  wire        mipi_clk_p,
    input  wire [3:0]  mipi_d_p,

    // 包处理器反馈搜索与结束信号，驱动各通道重新寻找同步字。
    input  wire        wait_for_sync,
    input  wire        packet_done,
    input wire [7:0] complete_gray,

    output wire        byte_clk,
    output wire        byte_rst_n,
    // 通道 0 位于最低字节，四路有效位与通道编号一一对应。
    output wire [31:0] lane_bytes,
    output wire [3:0]  lane_bytes_vld,
    output wire [3:0]  byte_act,

    output wire [19:0] ck_khz,
    output wire        clk_alive,
    output wire [3:0]  lane_act,
    // 从高到低为扫描完成、保留、500 ms 内完成帧数和当前延迟档位。
    output wire [15:0] sweep_stat
);

    wire [3:0]  lane_byte_vld;
    wire [31:0] lane_byte;
    wire        phy_rst_n;

    // 关闭扫描时固定使用 DELAY_CODE；开启时以完整帧数为评分依据。
    reg [7:0] cg1,cg2;
    reg [7:0] count;
    integer k;
    always @(posedge clk_ref) begin
        cg1<=complete_gray; cg2<=cg1;
        for(k=0;k<8;k=k+1) count[k]<=^(cg2>>k);
    end
    reg [24:0] timer;
    reg [5:0] code,best;
    reg [7:0] initial_count,score,best_score;
    reg done;
    wire [5:0] tap_sel=!SWEEP ? DELAY_CODE : done ? best : code;
    assign sweep_stat={done || SWEEP==0,1'b0,score,tap_sel};
    // 每档先稳定 50 ms，再统计 500 ms；扫描档位为 0～31。
    always @(posedge clk_ref or negedge rst_n) begin
        if(!rst_n) begin
            timer<=0; code<=0; best<=14; done<=0; score<=0; best_score<=0; initial_count<=0;
        end else if(phy_rst_n) begin
            timer<=timer+1'b1;
            if(timer==CLK_REF_HZ/20) initial_count<=count;
            if(timer==CLK_REF_HZ*11/20) begin
                timer<=0; score<=count-initial_count;
                if(!done && SWEEP!=0) begin
                    if((count-initial_count)>best_score) begin
                        best<=code; best_score<=count-initial_count;
                    end
                    if(code==31) done<=1;
                    else code<=code+1'b1;
                end
            end
        end
    end

    csi_rx_phy #(
        .MIPI_LAN (LANES),
        .DEVICE   (DEVICE)
    ) u_phy (
        .I_debug_button    (1'b1),
        .I_ref_clock       (clk_ref),
        .I_clk_hs_rx_p     (mipi_clk_p),
        .I_reset_n         (rst_n),
        .I_hs_data_p       (mipi_d_p),
        .I_enable          (1'b1),
        .I_wait_for_sync   (wait_for_sync),
        .I_packet_done     (packet_done),
        .O_hs_div_clk      (byte_clk),
        .O_hs_clk_x2       (),
        .O_reset_out       (phy_rst_n),
        .O_rx_byte_data_align_vaild (lane_byte_vld),
        .O_rx_byte_data_align      (lane_byte),
        .O_delay_value     (),
        .O_auto_delay_done (),
        .O_dbg_delay       (),
        .O_dbg_best_len    (),
        .I_force_delay_en  (1'b1),
        .I_force_delay_val (tap_sel)
    );

    assign clk_alive = phy_rst_n;
    assign lane_bytes     = lane_byte;
    assign lane_bytes_vld = lane_byte_vld;

    // 记录各路采样字节是否曾发生变化，与同步字是否匹配无关。
    reg [31:0] lb_q;
    reg  [3:0] lb_act;
    always @(posedge byte_clk or negedge byte_rst_n) begin
        if (!byte_rst_n) begin
            lb_q   <= 32'd0;
            lb_act <= 4'd0;
        end else begin
            lb_q <= lane_byte;
            lb_act[0] <= lb_act[0] | (lane_byte[7:0]   != lb_q[7:0]);
            lb_act[1] <= lb_act[1] | (lane_byte[15:8]  != lb_q[15:8]);
            lb_act[2] <= lb_act[2] | (lane_byte[23:16] != lb_q[23:16]);
            lb_act[3] <= lb_act[3] | (lane_byte[31:24] != lb_q[31:24]);
        end
    end
    assign byte_act = lb_act;

    // 用参考时钟采样引脚活动，仅用于判断信号是否变化，不能还原高速数据。
    reg [3:0] dq, dact;
    always @(posedge clk_ref or negedge rst_n) begin
        if (!rst_n) begin
            dq   <= 4'd0;
            dact <= 4'd0;
        end else begin
            dq   <= mipi_d_p;
            dact <= dact | (dq ^ mipi_d_p);
        end
    end
    assign lane_act = dact;

    // 在恢复时钟域计数，在参考域读取结果。
    reset_sync u_byte_rst (
        .clk   (byte_clk),
        .arst_n(phy_rst_n),
        .rst_n (byte_rst_n)
    );

    // 参考域产生高、低各 0.5 ms 的测量窗口。
    localparam integer WIN_HALF = CLK_REF_HZ / 2000;

    reg [16:0] win_div;
    reg        win_en;

    always @(posedge clk_ref or negedge rst_n) begin
        if (!rst_n) begin
            win_div <= 17'd0;
            win_en  <= 1'b0;
        end else if (win_div == WIN_HALF - 1) begin
            win_div <= 17'd0;
            win_en  <= ~win_en;
        end else begin
            win_div <= win_div + 17'd1;
        end
    end

    reg  [2:0]  we_sync;
    reg         we_d;
    reg  [15:0] ck_cnt;
    reg  [15:0] ck_lat;

    // we_sync[2] 是最早采样值，窗口结束时应检测旧值为高、新值为低。
    always @(posedge byte_clk or negedge byte_rst_n) begin
        if (!byte_rst_n) begin
            we_sync <= 3'b000;
            we_d    <= 1'b0;
            ck_cnt  <= 16'd0;
            ck_lat  <= 16'd0;
        end else begin
            we_sync <= {we_sync[1:0], win_en};
            we_d    <= we_sync[2];

            if (we_sync[2]) begin
                ck_cnt <= ck_cnt + 16'd1;
            end else begin
                // 窗口关闭时锁存计数，避免参考域直接读取运行中的计数器。
                if (we_d)
                    ck_lat <= ck_cnt;
                ck_cnt <= 16'd0;
            end
        end
    end

    // 将锁存的结果同步到参考时钟域。
    reg [15:0] ck_s1, ck_s2;

    always @(posedge clk_ref or negedge rst_n) begin
        if (!rst_n) begin
            ck_s1 <= 16'd0;
            ck_s2 <= 16'd0;
        end else begin
            ck_s1 <= ck_lat;
            ck_s2 <= ck_s1;
        end
    end

    // 0.5 ms 内的计数乘二即为 kHz，123750 超过 16 位范围。
    assign ck_khz = {ck_s2, 1'b0};

endmodule

`default_nettype wire
