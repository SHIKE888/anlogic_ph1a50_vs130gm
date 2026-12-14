// 文件：vs130gs_top.v
// 功能：SC130GS 四通道 RAW10 接收、DDR3 三缓冲和 SXGA 视频输出。

`timescale 1ns / 1ps
`default_nettype none

module vs130gs_top #(
    // 内部彩条用于隔离 HDMI 故障；DDR_DIAG 则用合成输入检查帧缓存通路。
    parameter INTERNAL_BARS=0,
    parameter DDR_DIAG=0,
    parameter SXGA75=1,
    parameter AUTO_AE=1,
    parameter STABLE_PREVIEW=1,
    parameter FLICKER_COMP=1,
    parameter ISP_ENABLE=1,
    // 黑电平按 8 位灰度计量，需用遮光帧标定；黑白模组关闭 Bayer 插值。
    parameter [7:0] BLACK_LEVEL=3,
    parameter BAYER_ENABLE=0,
    parameter [1:0] BAYER_RED=2'b11,
    parameter integer H_ACTIVE=1280, V_ACTIVE=1024,
    parameter integer H_FRONT=SXGA75 ? 16 : 48, H_SYNC=SXGA75 ? 144 : 112, H_BACK=248,
    parameter integer V_FRONT=1, V_SYNC=3, V_BACK=38,

    parameter integer CLK_SYS_HZ = 50_000_000,
    parameter integer I2C_SCL_HZ = 400_000,
    parameter integer DELAY_DIV  = 1,

    // 手动模式的曝光与精细增益初值。
    parameter [15:0] EXPO_DEFAULT = 16'h1A00,
    parameter [7:0]  GAIN_DEFAULT = 8'h20,
    parameter        EXT_TRIG_INVERT = 1'b1,
    parameter integer EXPO_NS = 1_000_000,
    // 从模式由 Trigger0 触发读出，未触发时可能没有高速时钟；默认自由运行。
    parameter        TRIGGER_SLAVE = 1'b0,
    // 触发源：00 为 KEY1，01 为定时器，10 为显示行起始信号。
    parameter [1:0]  TRIG_SOURCE = 2'b01
) (
    input  wire              clk_50m,
    input  wire              por_n,

    // 转接板 37 脚低电平运行，33 脚连接 Trigger0。
    output wire              cam_pdn_n,
    output wire              cam_trig,
    // I²C 通过双向引脚连接，仅在输出使能撤销时释放总线。
    inout  wire              cam_scl,
    inout  wire              cam_sda,
    // 仅声明差分对的 P 端，由 TD 根据封装推导 N 端。
    input  wire              mipi_clk_p,
    input  wire [3:0]        mipi_d_p,

    // DDR3L 的单比特总线保留 [0:0]，与 IP 自带的管脚约束一致。
    output wire [0:0]        ddr_ck_p,
    output wire [0:0]        ddr_ck_n,
    output wire [0:0]        ddr_reset_n,
    output wire [0:0]        ddr_cke,
    output wire [0:0]        ddr_odt,
    output wire [0:0]        ddr_cs_n,
    output wire [0:0]        ddr_ras_n,
    output wire [0:0]        ddr_cas_n,
    output wire [0:0]        ddr_we_n,
    output wire [2:0]        ddr_ba,
    output wire [13:0]       ddr_addr,
    inout  wire [1:0]        ddr_dqs_p,
    inout  wire [1:0]        ddr_dqs_n,
    inout  wire [15:0]       ddr_dq,
    inout  wire [1:0]        ddr_dm,

    input  wire              ext_trig_i,

    output wire [3:0]        hdmi_p,

    output wire              led4,

    // LED1～3 与 74HC595 共用引脚，启动后清空数码管。
    output wire              dp_sdi,
    output wire              dp_lchclk,
    output wire              dp_sftclk,

    // 调试串口通过板载 FT2232 的 B 通道输出。
    output wire              uart_tx_pin,

    input  wire              key3
);

    wire rst_in = por_n & key3;

    // 系统域和显示域分别同步释放复位。
    wire clk_pix, clk_pix5, pll_locked;

    pll_video #(.SXGA75(SXGA75)) u_pll_video (
        .clk_in  (clk_50m),
        .rst_n   (rst_in),
        .clk_pix (clk_pix),
        .clk_pix5(clk_pix5),
        .locked  (pll_locked)
    );

    wire rst_pix_n, rst_sys_n;

    reset_sync u_rst_pix (
        .clk   (clk_pix),
        .arst_n(rst_in & pll_locked),
        .rst_n (rst_pix_n)
    );

    reset_sync u_rst_sys (
        .clk   (clk_50m),
        .arst_n(rst_in),
        .rst_n (rst_sys_n)
    );

    // 相机上电、寄存器配置与曝光控制。
    reg  [15:0] boot_cnt;
    reg         start;

    reg [15:0] exposure;
    reg [7:0]  gain;

    initial begin
        boot_cnt = 16'd0;
        start    = 1'b0;
        exposure = EXPO_DEFAULT;
        gain     = GAIN_DEFAULT;
    end

    // 上电等待约 1 ms 后保持启动信号有效，初始化表由控制器执行一次。
    wire boot_done = (boot_cnt == CLK_SYS_HZ / 1000);

    always @(posedge clk_50m or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            boot_cnt <= 16'd0;
            start    <= 1'b0;
        end else if (!boot_done) begin
            boot_cnt <= boot_cnt + 16'd1;
        end else begin
            start <= 1'b1;
        end
    end

    wire        cam_pdn_n_w;
    wire        sensor_ready, sensor_id_ok;
    wire [15:0] sensor_dbg_id;
    wire [31:0] sensor_dbg_rb;
    wire        scl_o, sda_o, scl_oe, sda_oe;

    wire [39:0] sensor_ae;
    sc130gs_ctrl #(
        .AUTO_AE   (AUTO_AE),
        .CLK_HZ    (CLK_SYS_HZ),
        .SCL_HZ    (I2C_SCL_HZ),
        .DELAY_DIV (DELAY_DIV)
    ) u_sensor (
        .clk          (clk_50m),
        .rst_n        (rst_sys_n),
        .start        (start),
        .exposure     (exposure),
        .gain         (gain),
        .trigger_mode (TRIGGER_SLAVE),
        .cfg_apply    (1'b0),
        .cam_pdn_n    (cam_pdn_n_w),
        .busy         (),
        .ready        (sensor_ready),
        .id_ok        (sensor_id_ok),
        .err_cnt      (),
        .dbg_id       (sensor_dbg_id),
        .dbg_rb       (sensor_dbg_rb),
        .dbg_ae       (sensor_ae),
        .sda_i        (cam_sda),
        .scl_o        (scl_o),
        .sda_o        (sda_o),
        .scl_oe       (scl_oe),
        .sda_oe       (sda_oe)
    );

    assign cam_pdn_n = cam_pdn_n_w;

    assign cam_scl = scl_oe ? scl_o : 1'bz;
    assign cam_sda = sda_oe ? sda_o : 1'bz;

    // 将 KEY1 输入同步、消抖，再由触发器生成曝光脉冲。
    wire ext_pulse, disp_line_pulse;
    wire ext_signal = EXT_TRIG_INVERT ? ~ext_trig_i : ext_trig_i;

    trigger_input u_trig_in (
        .clk        (clk_50m),
        .rst_n      (rst_sys_n),
        .trig_i     (ext_signal),
        .trig_pulse (ext_pulse),
        .trig_level ()
    );

    trigger_gen #(
        .CLK_HZ  (CLK_SYS_HZ),
        .EXPO_NS (EXPO_NS)
    ) u_trig_gen (
        .clk        (clk_50m),
        .rst_n      (rst_sys_n),
        .source     (TRIG_SOURCE),
        .ext_pulse  (ext_pulse),
        .sync_pulse (disp_line_pulse),
        .enable     (sensor_ready),
        .trig_out   (cam_trig),
        .trig_ack   (),
        .trig_count (),
        .busy       ()
    );

    // SXGA 显示时序：60 Hz 或 75 Hz，行场同步均为正极性。
    wire        vid_hsync, vid_vsync, vid_de;
    wire [11:0] vid_x, vid_y;
    wire        vid_line_start, vid_frame_start;

    video_timing #(
        .H_ACTIVE   (H_ACTIVE),
        .H_FRONT    (H_FRONT),
        .H_SYNC     (H_SYNC),
        .H_BACK     (H_BACK),
        .V_ACTIVE   (V_ACTIVE),
        .V_FRONT    (V_FRONT),
        .V_SYNC     (V_SYNC),
        .V_BACK     (V_BACK),
        .H_SYNC_POL (1),
        .V_SYNC_POL (1)
    ) u_timing (
        .clk_pix     (clk_pix),
        .rst_n       (rst_pix_n),
        .hsync       (vid_hsync),
        .vsync       (vid_vsync),
        .de          (vid_de),
        .x           (vid_x),
        .y           (vid_y),
        .line_start  (vid_line_start),
        .frame_start (vid_frame_start)
    );

    assign disp_line_pulse = vid_line_start;

    wire [23:0] bars;
    test_pattern #(.H_ACTIVE(H_ACTIVE)) u_bars (
        .clk(clk_pix), .rst_n(rst_pix_n), .x(vid_x), .y(vid_y),
        .de(vid_x<H_ACTIVE && vid_y<V_ACTIVE), .frame_start(vid_frame_start), .rgb(bars));
    reg [23:0] bars_q;
    always @(posedge clk_pix) bars_q<=bars;
    wire [7:0] raw;
    reg de_q,hs_q,vs_q;
    always @(posedge clk_pix) begin
        de_q<=vid_de; hs_q<=vid_hsync; vs_q<=vid_vsync;
    end
    // DMA 输出灰度与延迟后的同步信号对应同一像素。
    wire [7:0] pixel_gain;
    localparam LIVE=!DDR_DIAG && !INTERNAL_BARS;
    localparam COMP=FLICKER_COMP && AUTO_AE && LIVE;
    localparam USE_ISP=ISP_ENABLE && LIVE;
    wire [7:0] preview;
    wire [2:0] preview_sync;
    black_gain #(.BLACK(USE_ISP ? BLACK_LEVEL : 8'd0)) u_black_gain (
        .clk(clk_pix), .raw(raw), .gain(COMP ? pixel_gain : 8'd64),
        .timing({de_q,hs_q,vs_q}), .pix(preview), .sync_out(preview_sync));
    wire [23:0] out_rgb;
    wire [2:0] out_sync;
    generate
        if (USE_ISP && BAYER_ENABLE) begin : g_cfa
            // 坐标比 de_q 早两拍，黑电平和增益处理再占两拍。
            reg [23:0] xy1,xy2,xy3,xy4;
            always @(posedge clk_pix) begin
                xy1<={vid_x,vid_y}; xy2<=xy1; xy3<=xy2; xy4<=xy3;
            end
            bayer_rgb #(.WIDTH(H_ACTIVE),.HEIGHT(V_ACTIVE),.RED(BAYER_RED)) u_cfa (
                .clk(clk_pix), .x(xy4[23:12]), .y(xy4[11:0]), .raw(preview),
                .timing(preview_sync), .sync(out_sync), .rgb(out_rgb));
        end else if (USE_ISP) begin : g_mono
            wire [7:0] gray;
            mono_isp #(.H_TOTAL(H_ACTIVE+H_FRONT+H_SYNC+H_BACK)) u_isp (
                .clk(clk_pix), .rst_n(rst_pix_n), .pix(preview), .timing(preview_sync),
                .gray(gray), .sync_out(out_sync));
            assign out_rgb={3{gray}};
        end else begin : g_bypass
            assign out_rgb=INTERNAL_BARS ? bars_q : COMP ? {3{preview}} : {3{raw}};
            assign out_sync=COMP ? preview_sync : {de_q,hs_q,vs_q};
        end
    endgenerate

    // 统计实际显示扫描帧数，不以相机帧数代替。
    reg [15:0] scans;
    reg [31:0] scan_hold, scan_sys;
    reg [2:0] scan_sync;
    reg scan_toggle;
    always @(posedge clk_pix or negedge rst_pix_n) begin
        if (!rst_pix_n) begin scans<=0; scan_hold<=0; scan_toggle<=0; end
        else if (vid_frame_start) begin
            scans<=scans+1'b1;
            scan_hold<={16'd0,scans};
            scan_toggle<=~scan_toggle;
        end
    end
    always @(posedge clk_50m or negedge rst_sys_n) begin
        if (!rst_sys_n) begin scan_sync<=0; scan_sys<=0; end
        else begin
            scan_sync<={scan_sync[1:0],scan_toggle};
            if (scan_sync[2]!=scan_sync[1]) scan_sys<=scan_hold;
        end
    end
    wire [2:0] hdmi_tx_p;
    wire       hdmi_clk_p;

    hdmi_tx u_hdmi (
        .clk_pix  (clk_pix),
        .clk_pix5 (clk_pix5),
        .rst_n    (rst_pix_n),
        .r        (out_rgb[23:16]),
        .g        (out_rgb[15:8]),
        .b        (out_rgb[7:0]),
        .de       (out_sync[2]),
        .hsync    (out_sync[1]),
        .vsync    (out_sync[0]),
        .tx_p     (hdmi_tx_p),
        .clk_p    (hdmi_clk_p)
    );

    // 输出顺序为时钟、红、绿、蓝。
    assign hdmi_p = {hdmi_clk_p, hdmi_tx_p[2], hdmi_tx_p[1], hdmi_tx_p[0]};

    // 每通道 990 Mb/s，恢复的 123.75 MHz 字节时钟每拍接收四字节。
    wire        lane_clk, lane_rst_n;
    wire [19:0] lane_ck_khz;
    wire        lane_clk_alive;
    wire [15:0] lane_sweep;
    wire [3:0]  lane_act;
    wire [3:0]  lane_byte_act;
    wire        pkt_wait_sync, pkt_done;
    wire [31:0] lane_bytes;
    wire [3:0]  lane_bytes_vld;

    wire [15:0] dr_now;
    reg [7:0] complete_gray;
    reg [9:0] dma_gray;
    mipi_front #(
        .DELAY_CODE(6'd1), .SWEEP(0), .CLK_REF_HZ (CLK_SYS_HZ)
    ) u_front (
        .clk_ref       (clk_50m),
        .rst_n         (rst_sys_n),
        .mipi_clk_p    (mipi_clk_p),
        .mipi_d_p      (mipi_d_p),
        .wait_for_sync (pkt_wait_sync),
        .packet_done   (pkt_done),
        .complete_gray (complete_gray),
        .byte_clk      (lane_clk),
        .byte_rst_n    (lane_rst_n),
        .lane_bytes    (lane_bytes),
        .lane_bytes_vld(lane_bytes_vld),
        .ck_khz        (lane_ck_khz),
        .clk_alive     (lane_clk_alive),
        .sweep_stat    (lane_sweep),
        .lane_act      (lane_act),
        .byte_act      (lane_byte_act)
    );

    wire [15:0] pkt_wc, counts, debug, drop_gray;
    reg [15:0] dg1,dg2;
    always @(posedge clk_50m) begin dg1<=drop_gray; dg2<=dg1; end
    wire [15:0] dropped;
    genvar di;
    generate for(di=0;di<16;di=di+1) begin: decode_drop
        assign dropped[di]=^dg2[15:di];
    end endgenerate
    wire fs;

    // 先消除通道间偏斜，通道 0 位于 [7:0]；包头之后每五字节还原四个 RAW10 像素。
    wire [31:0] wa_word, ph_word;
    wire [39:0] px_data;
    wire        wa_valid, ph_valid, ph_pkt_start, px_valid;

    csi_rx_word_align #(
        .MIPI_LAN (4)
    ) u_word_align (
        .I_word_clock      (lane_clk),
        .I_reset_n         (lane_rst_n),
        .I_enable          (1'b1),
        .I_packet_done     (pkt_done),
        .I_wait_for_sync   (pkt_wait_sync),
        .O_packet_done_out (),
        .I_word_in         (lane_bytes),
        .I_valid_in        (lane_bytes_vld),
        .O_word_out        (wa_word),
        .O_valid_out       (wa_valid)
    );

    csi_rx_packet_handler #(
        .MIPI_LAN (4),
        .VC_ID    (0)
    ) u_packet (
        .I_clock        (lane_clk),
        .I_reset_n      (lane_rst_n),
        .I_enable       (1'b1),
        .I_data         (wa_word),
        .I_data_valid   (wa_valid),
        .O_packet_done  (pkt_done),
        .O_sync_wait    (pkt_wait_sync),
        .O_payload_out  (ph_word),
        .O_payload_valid(ph_valid),
        .O_vsync_out    (fs),
        .O_in_frame     (),
        .O_in_line      (),
        .O_pkt_start    (ph_pkt_start),
        .O_dbg_len      (pkt_wc),
        .O_dbg_state    (),
        .O_dbg_acc      ()
    );

    csi_rx_10bit_unpack u_unpack (
        .I_clock     (lane_clk),
        .I_reset_n   (lane_rst_n),
        .I_enable    (1'b1),
        .I_line_in   (ph_pkt_start),
        .I_data_in   (ph_word),
        .I_din_valid (ph_valid),
        .O_data_out  (px_data),
        .O_dout_valid(px_valid)
    );

    wire [9:0] px0 = px_data[9:0];
    wire [9:0] px1 = px_data[19:10];
    wire [9:0] px2 = px_data[29:20];
    wire [9:0] px3 = px_data[39:30];

    // 完整写帧计数以格雷码跨域，状态标志单独采样。
    reg [19:0] ck_s, ck_s2;
    reg [15:0] wn_s, wn_s2;
    reg [15:0] gr_s, gr_s2;
    reg [15:0] wc_s, wc_s2;
    reg [7:0]  hn_s, hn_s2;
    reg [7:0]  lv_s, lv_s2;
    reg [7:0]  ss_s, ss_s2;
    reg [15:0] dp_s, dp_s2;
    reg [15:0] dr_s, dr_s2;
    wire [9:0] dma_count;
    genvar bi;
    generate for(bi=0;bi<10;bi=bi+1) begin: decode_dma
        assign dma_count[bi]=^dr_s2[9:bi];
    end endgenerate

    // SS 从高到低为时钟活动、初始化完成、编号匹配、PDN 电平和四路引脚活动位。
    wire [7:0] ss_now = {lane_clk_alive, sensor_ready, sensor_id_ok, cam_pdn_n_w,
                        lane_act};

    // DR 高六位为 PHY 就绪、已有帧、显示使能、AXI 错误、上溢、下溢；低十位为完整帧计数。
    always @(posedge clk_50m or negedge rst_sys_n) begin
        if (!rst_sys_n) begin
            ck_s <= 20'd0; wn_s <= 16'd0; gr_s <= 16'd0;
            wc_s <= 16'd0; hn_s <= 8'd0;  lv_s <= 8'd0; ss_s <= 8'd0;
            ck_s2 <= 20'd0; wn_s2 <= 16'd0; gr_s2 <= 16'd0;
            wc_s2 <= 16'd0; hn_s2 <= 8'd0;  lv_s2 <= 8'd0; ss_s2 <= 8'd0;
            dp_s <= 16'd0;  dp_s2 <= 16'd0; dr_s <= 16'd0; dr_s2 <= 16'd0;
        end else begin
            ck_s <= lane_ck_khz;  wn_s <= counts; gr_s <= sensor_dbg_id;
            wc_s <= pkt_wc;       hn_s <= debug[7:0];    lv_s <= {lane_bytes_vld, lane_byte_act};
            ss_s <= ss_now;       dp_s <= lane_sweep;    dr_s <= {dr_now[15:10],dma_gray};
            ck_s2 <= ck_s;        wn_s2 <= wn_s;         gr_s2 <= gr_s;
            wc_s2 <= wc_s;        hn_s2 <= hn_s;         lv_s2 <= lv_s;
            ss_s2 <= ss_s;        dp_s2 <= dp_s;         dr_s2 <= dr_s;
        end
    end

    // 任一通道完成字节对齐时，LED4 引脚拉低。
    assign led4 = ~(|lv_s2[7:4]);

    status_line #(
        .CLK_HZ (CLK_SYS_HZ)
    ) u_status (
        .clk        (clk_50m),
        .rst_n      (rst_sys_n),
        .ck_khz     (ck_s2),
        .wc         (wc_s2),
        .lane_stat  (lv_s2),
        .status     (ss_s2),
        .dp         (dp_s2),
        .frame_lines   (wn_s2),
        .dma_state     (hn_s2),
        .sensor_id     (gr_s2),
        .hd         (sensor_dbg_rb),
        .ae         (sensor_ae), .vf({dropped,scan_sys[15:0]}),
        .dr         ({dr_s2[15:10],dma_count}),
        .tx         (uart_tx_pin),
        .busy_o     ()
    );

    // TD 通过 al_ip 下的 XML 导入 DDR3L 控制器、初始化 ROM 和 PHY 约束，不再单独添加源码。
    // 不发起 APB 访问，刷新由控制器管理。
    wire ddr_axi_clk, ddr_phy_rdy, ddr_axi_rst_n;

    // AXI 与 DMA 共享 dhi_clk，复位也在此域释放。
    always @(posedge ddr_axi_clk) dma_gray<=dr_now[9:0]^(dr_now[9:0]>>1);
    always @(posedge ddr_axi_clk) complete_gray<=dr_now[7:0]^(dr_now[7:0]>>1);
    wire ddr_start=rst_sys_n && boot_done;
    reset_sync u_rst_ddr (
        .clk   (ddr_axi_clk),
        .arst_n(ddr_start),
        .rst_n (ddr_axi_rst_n)
    );

    wire [3:0]   axi_awid;
    wire [27:0]  axi_awaddr;
    wire [7:0]   axi_awlen;
    wire [2:0]   axi_awsize;
    wire [1:0]   axi_awburst;
    wire         axi_awvalid, axi_awready;
    wire [127:0] axi_wdata;
    wire [15:0]  axi_wstrb;
    wire         axi_wlast, axi_wvalid, axi_wready;
    wire [3:0]   axi_bid;
    wire [1:0]   axi_bresp;
    wire         axi_bvalid, axi_bready;
    wire [3:0]   axi_arid;
    wire [27:0]  axi_araddr;
    wire [7:0]   axi_arlen;
    wire [2:0]   axi_arsize;
    wire [1:0]   axi_arburst;
    wire         axi_arvalid, axi_arready;
    wire [3:0]   axi_rid;
    wire [127:0] axi_rdata;
    wire [1:0]   axi_rresp;
    wire         axi_rlast, axi_rvalid, axi_rready;

    // DDR 诊断源每行 500 拍、每帧 1056 行，经过实际打包、跨域和 AXI 通路。
    reg [8:0] tx;
    reg [10:0] ty;
    reg [11:0] tf;
    always @(posedge lane_clk or negedge lane_rst_n) begin
        if(!lane_rst_n) begin tx<=0; ty<=0; tf<=0; end
        else if(tx==499) begin
            tx<=0;
            if(ty==1055) begin ty<=0; if(!(&tf)) tf<=tf+1'b1; end
            else ty<=ty+1'b1;
        end else tx<=tx+1'b1;
    end
    wire diag = DDR_DIAG && !(&tf);
    wire [7:0] ramp = {tx[7:2],2'b00} ^ {8{ty[7]}};
    wire [7:0] pattern = ty<64 ? tf[7:0] : ramp;
    video_dma #(.STABLE_PREVIEW(STABLE_PREVIEW && AUTO_AE && !DDR_DIAG)) u_dma (
        .cam(lane_clk), .crst(lane_rst_n), .fs(diag ? (ty==0 && tx==0) : fs),
        .line(diag ? (ty<1024 && tx==1) : (ph_pkt_start && wa_word[5:0]==6'h2b && wa_word[23:8]==1600)),
        .valid(diag ? (ty<1024 && tx>=4 && tx<324) : px_valid),
        .samples(diag ? {4{pattern}} : {px3[9:2],px2[9:2],px1[9:2],px0[9:2]}),
        .pix(clk_pix), .prst(rst_pix_n), .x(vid_x), .y(vid_y), .raw(raw),
        .clk      (ddr_axi_clk),
        .rst_n    (ddr_axi_rst_n),
        .phy_rdy  (ddr_phy_rdy),
        .drop_gray(drop_gray), .pixel_gain(pixel_gain), .debug    (debug),
        .awid     (axi_awid),
        .awaddr   (axi_awaddr),
        .awlen    (axi_awlen),
        .awsize   (axi_awsize),
        .awburst  (axi_awburst),
        .awvalid  (axi_awvalid),
        .awready  (axi_awready),
        .wdata    (axi_wdata),
        .wstrb    (axi_wstrb),
        .wlast    (axi_wlast),
        .wvalid   (axi_wvalid),
        .wready   (axi_wready),
        .bid      (axi_bid),
        .bresp    (axi_bresp),
        .bvalid   (axi_bvalid),
        .bready   (axi_bready),
        .arid     (axi_arid),
        .araddr   (axi_araddr),
        .arlen    (axi_arlen),
        .arsize   (axi_arsize),
        .arburst  (axi_arburst),
        .arvalid  (axi_arvalid),
        .arready  (axi_arready),
        .rid      (axi_rid),
        .rdata    (axi_rdata),
        .rresp    (axi_rresp),
        .rlast    (axi_rlast),
        .rvalid   (axi_rvalid),
        .rready   (axi_rready),
        .stats(dr_now), .counts(counts)
    );

    MIS_DDRF6F1D0P0_1 u_ddr (
        .ref_clk        (clk_50m),
        .sys_rst_n      (ddr_start),
        .apb_pclk       (),
        .apb_prst_n     (1'b1),
        .apb_pready     (),
        .apb_psel       (1'b0),
        .apb_penable    (1'b0),
        .apb_pwrite     (1'b0),
        .apb_paddr      (16'd0),
        .apb_pwdata     (32'd0),
        .apb_prdata     (),
        .dhi_clk        (ddr_axi_clk),
        .cfg_clk        (),
        .cfg_rst_n      (),
        .ddrphy_rst_n   (),
        .ddrphy_rdy     (ddr_phy_rdy),
        .axi_aclk       (ddr_axi_clk),
        .axi_aresetn    (ddr_axi_rst_n),
        .axi_awid       (axi_awid),
        .axi_awaddr     (axi_awaddr),
        .axi_awlen      (axi_awlen),
        .axi_awsize     (axi_awsize),
        .axi_awburst    (axi_awburst),
        .axi_awvalid    (axi_awvalid),
        .axi_awready    (axi_awready),
        .axi_wdata      (axi_wdata),
        .axi_wstrb      (axi_wstrb),
        .axi_wlast      (axi_wlast),
        .axi_wvalid     (axi_wvalid),
        .axi_wready     (axi_wready),
        .axi_bid        (axi_bid),
        .axi_bresp      (axi_bresp),
        .axi_bvalid     (axi_bvalid),
        .axi_bready     (axi_bready),
        .axi_arid       (axi_arid),
        .axi_araddr     (axi_araddr),
        .axi_arlen      (axi_arlen),
        .axi_arsize     (axi_arsize),
        .axi_arburst    (axi_arburst),
        .axi_arvalid    (axi_arvalid),
        .axi_arready    (axi_arready),
        .axi_rid        (axi_rid),
        .axi_rdata      (axi_rdata),
        .axi_rresp      (axi_rresp),
        .axi_rlast      (axi_rlast),
        .axi_rvalid     (axi_rvalid),
        .axi_rready     (axi_rready),
        .usr_ref_type   (2'd0),
        .usr_ref_req    (1'b0),
        .usr_ref_ack    (),
        .ecc_err_sig    (),
        .ecc_err_mul    (),
        .ctl_ram_rst_n  (),
        .ctl_ram_cke    (),
        .ddr_ck_p       (ddr_ck_p),
        .ddr_ck_n       (ddr_ck_n),
        .ddr_reset_n    (ddr_reset_n),
        .ddr_cke        (ddr_cke),
        .ddr_odt        (ddr_odt),
        .ddr_cs_n       (ddr_cs_n),
        .ddr_ras_n      (ddr_ras_n),
        .ddr_cas_n      (ddr_cas_n),
        .ddr_we_n       (ddr_we_n),
        .ddr_ba         (ddr_ba),
        .ddr_addr       (ddr_addr),
        .ddr_dqs_p      (ddr_dqs_p),
        .ddr_dqs_n      (ddr_dqs_n),
        .ddr_dq         (ddr_dq),
        .ddr_dm         (ddr_dm)
    );

    // 上电时清空数码管，随后保持移位时钟静止。
    seg_blank #(
        .CLK_HZ (CLK_SYS_HZ),
        .SCK_HZ (1_000_000)
    ) u_seg_blank (
        .clk    (clk_50m),
        .rst_n  (rst_sys_n),
        .sdi    (dp_sdi),
        .sftclk (dp_sftclk),
        .lchclk (dp_lchclk)
    );

endmodule

`default_nettype wire
