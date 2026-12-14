// 文件：i2c_master.v
// 功能：单次 I²C 寄存器事务：七位设备地址、十六位寄存器地址、八位数据。

`timescale 1ns / 1ps
`default_nettype none

module i2c_master #(
    parameter integer CLK_HZ     = 50_000_000,
    parameter integer SCL_HZ     = 400_000,
    parameter integer TIMEOUT_MS = 20
) (
    input  wire        clk,
    input  wire        rst_n,

    // 空闲时 start 有效一拍；rd_req 为高表示读，done 脉冲标记事务结束。
    input  wire        start,
    input  wire [6:0]  dev_addr,
    input  wire [15:0] reg_addr,
    input  wire [7:0]  wr_data,
    input  wire        rd_req,
    output reg  [7:0]  rd_data,
    output reg         busy,
    output reg         done,
    output reg         nack,
    output reg         timeout,

    // 输出值与使能分离；读取数据和应答期间释放 SDA。
    input  wire        sda_i,
    output reg         scl_o,
    output reg         sda_o,
    output reg         scl_oe,
    output reg         sda_oe
);

    // 每位分四段：低电平更新数据，高电平保持并在第三段末采样，随后拉低时钟。
    localparam integer QCNT_MAX = (CLK_HZ / (SCL_HZ * 4) < 2) ? 2 : CLK_HZ / (SCL_HZ * 4);
    localparam integer TMO_MAX  = (CLK_HZ / 1000) * TIMEOUT_MS;

    reg [15:0] qcnt;
    reg [1:0]  q;
    reg [31:0] tmo_cnt;

    wire q_end   = (qcnt == QCNT_MAX - 1);
    wire q_start = (qcnt == 16'd0);
    wire bit_end = q_end && (q == 2'd3);
    wire smp_end = q_end && (q == 2'd2);

    // 读命令先写寄存器地址，再重复起始并切换读方向。
    localparam [3:0] S_IDLE   = 4'd0,
                     S_START  = 4'd1,
                     S_TX     = 4'd2,
                     S_ACKRX  = 4'd3,
                     S_RX     = 4'd4,
                     S_ACKTX  = 4'd5,
                     S_RSTART = 4'd6,
                     S_STOP   = 4'd7,
                     S_DONE   = 4'd8;

    reg [3:0] state;
    reg [2:0] step;
    reg [2:0] bit_cnt;
    reg [7:0] tx_shift;
    reg [7:0] rx_shift;
    reg       ack_bit;
    reg       running;

    // 跟踪当前字节及位索引。
    reg [7:0] tx_byte;
    always @(*) begin
        case (step)
            3'd0:    tx_byte = {dev_addr, 1'b0};
            3'd1:    tx_byte = reg_addr[15:8];
            3'd2:    tx_byte = reg_addr[7:0];
            3'd3:    tx_byte = rd_req ? {dev_addr, 1'b1} : wr_data;
            default: tx_byte = 8'h00;
        endcase
    end

    // 控制串行时钟电平。
    reg scl_nxt;
    always @(*) begin
        case (state)
            S_IDLE, S_DONE : scl_nxt = 1'b1;
            S_START        : scl_nxt = (q == 2'd0);
            S_STOP         : scl_nxt = (q != 2'd0);
            default        : scl_nxt = (q == 2'd1) || (q == 2'd2);
        endcase
    end

    // 四分之一位计时。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            qcnt <= 16'd0;
            q    <= 2'd0;
        end else if (!running) begin
            qcnt <= 16'd0;
            q    <= 2'd0;
        end else if (q_end) begin
            qcnt <= 16'd0;
            q    <= q + 2'd1;
        end else begin
            qcnt <= qcnt + 16'd1;
        end
    end

    // 事务状态机。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            step     <= 3'd0;
            bit_cnt  <= 3'd0;
            tx_shift <= 8'h00;
            rx_shift <= 8'h00;
            rd_data  <= 8'h00;
            busy     <= 1'b0;
            done     <= 1'b0;
            nack     <= 1'b0;
            timeout  <= 1'b0;
            running  <= 1'b0;
            scl_o    <= 1'b1;
            scl_oe   <= 1'b1;
            sda_o    <= 1'b1;
            sda_oe   <= 1'b0;
            ack_bit  <= 1'b0;
            tmo_cnt  <= 32'd0;
        end else begin
            done    <= 1'b0;
            timeout <= 1'b0;
            scl_o   <= scl_nxt;

            // 看门狗限制单次访问时间。
            if (busy) begin
                if (tmo_cnt >= TMO_MAX) begin
                    tmo_cnt <= 32'd0;
                    timeout <= 1'b1;
                    nack    <= 1'b1;
                    sda_oe  <= 1'b0;
                    state   <= S_STOP;
                end else begin
                    tmo_cnt <= tmo_cnt + 32'd1;
                end
            end else begin
                tmo_cnt <= 32'd0;
            end

            case (state)
            S_IDLE: begin
                running <= 1'b0;
                sda_oe  <= 1'b0;
                sda_o   <= 1'b1;
                if (start && !busy) begin
                    busy    <= 1'b1;
                    running <= 1'b1;
                    step    <= 3'd0;
                    bit_cnt <= 3'd0;
                    nack    <= 1'b0;
                    state   <= S_START;
                end
            end
            S_START: begin
                sda_oe <= 1'b1;
                sda_o  <= 1'b0;
                if (bit_end) begin
                    bit_cnt <= 3'd0;
                    state   <= S_TX;
                end
            end
            S_TX: begin
                sda_oe <= 1'b1;
                if (q == 2'd0 && q_start && (bit_cnt == 3'd0)) begin
                    tx_shift <= tx_byte;
                end else if (q == 2'd0 && q_end) begin
                    sda_o    <= tx_shift[7];
                    tx_shift <= {tx_shift[6:0], 1'b0};
                end
                if (bit_end) begin
                    if (bit_cnt == 3'd7) begin
                        bit_cnt <= 3'd0;
                        sda_oe  <= 1'b0;
                        sda_o   <= 1'b1;
                        state   <= S_ACKRX;
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
            S_ACKRX: begin
                sda_oe <= 1'b0;
                if (smp_end) begin
                    ack_bit <= sda_i;
                end
                if (bit_end) begin
                    if (ack_bit) begin
                        nack  <= 1'b1;
                        state <= S_STOP;
                    end else if (rd_req && (step == 3'd2)) begin
                        state <= S_RSTART;
                    end else if (rd_req && (step == 3'd3)) begin
                        bit_cnt <= 3'd0;
                        rx_shift <= 8'h00;
                        state   <= S_RX;
                    end else if (!rd_req && (step == 3'd3)) begin
                        state   <= S_STOP;
                    end else begin
                        step  <= step + 3'd1;
                        state <= S_TX;
                    end
                end
            end
            S_RSTART: begin
                // 先在 SCL 为低时释放 SDA，再升高 SCL 并拉低 SDA，形成重复起始。
                sda_oe <= 1'b1;
                if (q <= 2'd1) begin
                    sda_o <= 1'b1;
                end else begin
                    sda_o <= 1'b0;
                end
                if (bit_end) begin
                    step    <= 3'd3;
                    bit_cnt <= 3'd0;
                    state   <= S_TX;
                end
            end
            S_RX: begin
                sda_oe <= 1'b0;
                if (smp_end) begin
                    rx_shift <= {rx_shift[6:0], sda_i};
                end
                if (bit_end) begin
                    if (bit_cnt == 3'd7) begin
                        bit_cnt <= 3'd0;
                        rd_data <= rx_shift;
                        state   <= S_ACKTX;
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
            S_ACKTX: begin
                sda_oe <= 1'b1;
                sda_o  <= 1'b1;
                if (bit_end) begin
                    sda_oe <= 1'b0;
                    state  <= S_STOP;
                end
            end
            S_STOP: begin
                sda_oe <= 1'b1;
                if (q == 2'd0) sda_o <= 1'b0;
                if (q == 2'd2) sda_o <= 1'b1;
                if (bit_end) begin
                    sda_oe <= 1'b0;
                    state  <= S_DONE;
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
