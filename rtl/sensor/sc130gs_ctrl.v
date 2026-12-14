// 文件：sc130gs_ctrl.v
// 功能：管理传感器上电、初始化、运行参数和自动曝光增益回读。

`timescale 1ns / 1ps
`default_nettype none

`include "sc130gs_regmap.vh"

module sc130gs_ctrl #(
    parameter AUTO_AE = 0,
    parameter integer CLK_HZ      = 50_000_000,
    parameter integer SCL_HZ      = 400_000,
    parameter integer DELAY_DIV   = 1,
    parameter [15:0]  EXPECTED_ID = `SC_CHIP_ID_EXPECTED
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        start,
    input  wire [15:0] exposure,
    input  wire [7:0]  gain,
    input  wire        trigger_mode,
    input  wire        cfg_apply,

    // 转接板 37 脚低电平运行，高电平关断。
    output reg         cam_pdn_n,
    output reg         busy,
    output reg         ready,
    output reg         id_ok,
    output wire [15:0] err_cnt,
    output wire [15:0] dbg_id,
    output reg  [39:0] dbg_ae,
    output reg  [31:0] dbg_rb,

    input  wire        sda_i,
    output wire        scl_o,
    output wire        sda_o,
    output wire        scl_oe,
    output wire        sda_oe
);

    localparam integer CYCLES_PER_MS = (CLK_HZ / 1000) / DELAY_DIV;
    localparam integer PWRUP_MS      = 10;
    localparam integer BOOT_MS       = 20;

    // 上电表和运行时表复用同一个 I²C 时序器。
    localparam [1:0] ROM_INIT = 2'd0,
                     ROM_CFG  = 2'd1, ROM_POLL = 2'd2;
    reg [31:0] poll_count;
    reg [39:0] ae_shift;

    reg  [1:0]  rom_sel;
    wire [15:0] seq_index;
    wire [33:0] init_entry;
    reg  [33:0] cfg_entry;
    wire [33:0] rom_entry = (rom_sel == ROM_INIT) ? init_entry : cfg_entry;

    wire        seq_busy, seq_done, seq_rd_valid;
    wire [7:0]  seq_rd_data;
    reg         seq_start;

    // 自动模式下区分初始设置与后续轮询，避免覆盖传感器自行调整的值。
    always @(*) begin
        if (rom_sel == ROM_POLL) begin
            case (seq_index)
                0: cfg_entry = {2'b01,16'd0,`SC_REG_AEC_CTRL};
                1: cfg_entry = {2'b01,16'd0,`SC_REG_EXPO_H};
                2: cfg_entry = {2'b01,16'd0,`SC_REG_EXPO_L};
                3: cfg_entry = {2'b01,16'd0,`SC_REG_AGAIN_H};
                default: cfg_entry = {2'b11,16'd0,`SC_REG_AGAIN_L};
            endcase
        end else if (AUTO_AE && seq_index == 0)
            cfg_entry = {2'b00,16'd0,`SC_REG_AEC_CTRL};
        else if (AUTO_AE)
            cfg_entry = {2'b10,8'd0,trigger_mode ? `SC_TRIG_MODE_SLAVE : `SC_TRIG_MODE_MASTER,`SC_REG_TRIG_CTRL};
        else case (seq_index)
            16'd0: cfg_entry = {1'b0, 1'b0, 8'd0, exposure[15:8], `SC_REG_EXPO_H};
            16'd1: cfg_entry = {1'b0, 1'b0, 8'd0, exposure[7:0],  `SC_REG_EXPO_L};
            16'd2: cfg_entry = {1'b0, 1'b0, 8'd0, gain,           `SC_REG_AGAIN_L};
            default: cfg_entry = {1'b1, 1'b0, 8'd0,
                                  trigger_mode ? `SC_TRIG_MODE_SLAVE
                                               : `SC_TRIG_MODE_MASTER,
                                  `SC_REG_TRIG_CTRL};
        endcase
    end

    sc130gs_init_rom u_init_rom (
        .index (seq_index),
        .entry (init_entry)
    );

    i2c_seq #(
        .CLK_HZ     (CLK_HZ),
        .SCL_HZ     (SCL_HZ),
        .DELAY_DIV  (DELAY_DIV)
    ) u_seq (
        .clk       (clk),
        .rst_n     (rst_n),
        .start     (seq_start),
        .busy      (seq_busy),
        .done      (seq_done),
        .rom_index (seq_index),
        .rom_entry (rom_entry),
        .rd_data   (seq_rd_data),
        .rd_valid  (seq_rd_valid),
        .err_cnt   (err_cnt),
        .sda_i     (sda_i),
        .scl_o     (scl_o),
        .sda_o     (sda_o),
        .scl_oe    (scl_oe),
        .sda_oe    (sda_oe)
    );

    // 上电时序状态机。
    localparam [2:0] S_IDLE      = 3'd0,
                     S_PWR_WAIT  = 3'd1,
                     S_BOOT_WAIT = 3'd2,
                     S_INIT      = 3'd3,
                     S_RUN       = 3'd4,
                     S_CFG       = 3'd5;

    reg [2:0]  state;
    reg [31:0] ms_cnt;
    reg [15:0] id_shift;
    reg [1:0]  id_reads;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            cam_pdn_n <= 1'b1;
            busy      <= 1'b0;
            ready     <= 1'b0;
            id_ok     <= 1'b0;
            rom_sel   <= ROM_INIT;
            seq_start <= 1'b0;
            ms_cnt    <= 32'd0;
            id_shift  <= 16'h0000;
            id_reads  <= 2'd0;
            dbg_rb    <= 32'h0;
            dbg_ae <= 0; ae_shift <= 0; poll_count <= 0;
        end else begin
            seq_start <= 1'b0;

            // 初始化表前两次读取依次返回芯片编号高、低字节。
            if (seq_rd_valid && (id_reads != 2'd2)) begin
                id_shift <= {id_shift[7:0], seq_rd_data};
                id_reads <= id_reads + 2'd1;
            end

            // 后续诊断读值依次移入，最近一次读取位于最低字节。
            if (seq_rd_valid && rom_sel == ROM_POLL)
                ae_shift <= {ae_shift[31:0],seq_rd_data};
            else if (seq_rd_valid && (id_reads == 2'd2))
                dbg_rb <= {dbg_rb[23:0], seq_rd_data};

            case (state)
            S_IDLE: begin
                busy      <= 1'b0;
                ready     <= 1'b0;
                cam_pdn_n <= 1'b1;
                id_reads  <= 2'd0;
                if (start) begin
                    busy   <= 1'b1;
                    ms_cnt <= 32'd0;
                    state  <= S_PWR_WAIT;
                end
            end
            S_PWR_WAIT: begin
                if (ms_cnt >= PWRUP_MS * CYCLES_PER_MS) begin
                    cam_pdn_n <= 1'b0;
                    ms_cnt    <= 32'd0;
                    state     <= S_BOOT_WAIT;
                end else begin
                    ms_cnt <= ms_cnt + 32'd1;
                end
            end
            S_BOOT_WAIT: begin
                if (ms_cnt >= BOOT_MS * CYCLES_PER_MS) begin
                    rom_sel   <= ROM_INIT;
                    seq_start <= 1'b1;
                    state     <= S_INIT;
                end else begin
                    ms_cnt <= ms_cnt + 32'd1;
                end
            end
            S_INIT: begin
                if (seq_done) begin
                    id_ok <= (id_reads == 2'd2) && (id_shift == EXPECTED_ID);
                    rom_sel   <= ROM_CFG;
                    seq_start <= 1'b1;
                    state     <= S_CFG;
                end
            end
            S_CFG: begin
                if (seq_done) begin
                    if (rom_sel == ROM_POLL) dbg_ae <= ae_shift;
                    poll_count <= 0;
                    busy  <= 1'b0;
                    ready <= 1'b1;
                    state <= S_RUN;
                end
            end
            S_RUN: begin
                ready <= 1'b1;
                if (AUTO_AE && !cfg_apply && poll_count >= CLK_HZ/10) begin
                    rom_sel <= ROM_POLL;
                    seq_start <= 1'b1;
                    busy <= 1'b1;
                    state <= S_CFG;
                end else if (AUTO_AE && !cfg_apply) begin
                    poll_count <= poll_count + 1'b1;
                end else if (cfg_apply) begin
                    rom_sel   <= ROM_CFG;
                    seq_start <= 1'b1;
                    busy      <= 1'b1;
                    state     <= S_CFG;
                end
            end
            default: state <= S_IDLE;
            endcase
        end
    end

    assign dbg_id = id_shift;

endmodule

`default_nettype wire
