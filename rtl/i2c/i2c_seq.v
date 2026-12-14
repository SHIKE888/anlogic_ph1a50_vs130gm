// 文件：i2c_seq.v
// 功能：顺序执行上电或运行时寄存器表，记录回读数据及未应答和超时次数。

`timescale 1ns / 1ps
`default_nettype none

module i2c_seq #(
    parameter integer CLK_HZ     = 50_000_000,
    parameter integer SCL_HZ     = 400_000,
    parameter integer TIMEOUT_MS = 20,
    parameter integer DELAY_DIV  = 1
) (
    input  wire        clk,
    input  wire        rst_n,

    // ROM 从高到低为末项标志、读标志、延时毫秒数、写数据、寄存器地址。
    input  wire        start,
    output reg         busy,
    output reg         done,
    output reg  [15:0] rom_index,
    input  wire [33:0] rom_entry,

    // rd_data 保存最近一次回读结果。
    output reg  [7:0]  rd_data,
    output reg         rd_valid,
    output reg  [15:0] err_cnt,

    input  wire        sda_i,
    output wire        scl_o,
    output wire        sda_o,
    output wire        scl_oe,
    output wire        sda_oe
);

    // SC130GS 默认七位地址。
    localparam [6:0] DEV_ADDR = 7'h30;

    wire [15:0] entry_addr  = rom_entry[15:0];
    wire [7:0]  entry_data  = rom_entry[23:16];
    wire [7:0]  entry_delay = rom_entry[31:24];
    wire        entry_rd    = rom_entry[32];
    wire        entry_last  = rom_entry[33];

    wire m_start, m_busy, m_done, m_nack, m_timeout;
    wire [7:0] m_rd_data;
    reg        launch;

    assign m_start = launch;

    i2c_master #(
        .CLK_HZ     (CLK_HZ),
        .SCL_HZ     (SCL_HZ),
        .TIMEOUT_MS (TIMEOUT_MS)
    ) u_master (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (m_start),
        .dev_addr (DEV_ADDR),
        .reg_addr (entry_addr),
        .wr_data  (entry_data),
        .rd_req   (entry_rd),
        .rd_data  (m_rd_data),
        .busy     (m_busy),
        .done     (m_done),
        .nack     (m_nack),
        .timeout  (m_timeout),
        .sda_i    (sda_i),
        .scl_o    (scl_o),
        .sda_o    (sda_o),
        .scl_oe   (scl_oe),
        .sda_oe   (sda_oe)
    );

    // 仿真时可用 DELAY_DIV 缩短等待，不改变访问顺序。
    localparam integer CYCLES_PER_MS = (CLK_HZ / 1000) / DELAY_DIV;
    reg [31:0] delay_cnt;

    localparam [2:0] S_IDLE  = 3'd0,
                     S_ISSUE = 3'd1,
                     S_WAIT  = 3'd2,
                     S_DELAY = 3'd3,
                     S_NEXT  = 3'd4,
                     S_DONE  = 3'd5;

    reg [2:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            busy      <= 1'b0;
            done      <= 1'b0;
            rom_index <= 16'd0;
            rd_data   <= 8'h00;
            rd_valid  <= 1'b0;
            err_cnt   <= 16'd0;
            launch    <= 1'b0;
            delay_cnt <= 32'd0;
        end else begin
            done     <= 1'b0;
            rd_valid <= 1'b0;
            launch   <= 1'b0;

            case (state)
            S_IDLE: begin
                busy <= 1'b0;
                if (start) begin
                    busy      <= 1'b1;
                    rom_index <= 16'd0;
                    err_cnt   <= 16'd0;
                    state     <= S_ISSUE;
                end
            end
            // 每条记录都会发起一次访问；延时字段在访问完成后生效。
            S_ISSUE: begin
                launch <= 1'b1;
                state  <= S_WAIT;
            end
            S_WAIT: begin
                if (m_done) begin
                    if (entry_rd) begin
                        rd_data  <= m_rd_data;
                        rd_valid <= 1'b1;
                    end
                    if (m_nack || m_timeout) begin
                        err_cnt <= err_cnt + 16'd1;
                    end
                    delay_cnt <= (entry_delay == 8'd0) ? 32'd0
                                                      : entry_delay * CYCLES_PER_MS;
                    state     <= (entry_delay == 8'd0) ? S_NEXT : S_DELAY;
                end
            end
            S_DELAY: begin
                if (delay_cnt <= 32'd1) begin
                    state <= S_NEXT;
                end else begin
                    delay_cnt <= delay_cnt - 32'd1;
                end
            end
            S_NEXT: begin
                if (entry_last) begin
                    state <= S_DONE;
                end else begin
                    rom_index <= rom_index + 16'd1;
                    state     <= S_ISSUE;
                end
            end
            S_DONE: begin
                busy  <= 1'b0;
                done  <= 1'b1;
                state <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
