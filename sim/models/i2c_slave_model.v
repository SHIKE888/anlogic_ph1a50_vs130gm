// 文件：i2c_slave_model.v
// 功能：仿真用寄存器从机，响应地址、写入数据并提供回读值。

`timescale 1ns / 1ps
`default_nettype none

module i2c_slave_model #(
    parameter [6:0] DEV_ADDR = 7'h30
) (
    input  wire        scl,
    inout  wire        sda,

    output reg  [15:0] reg_wr_addr,
    output reg  [7:0]  reg_wr_data,
    output reg         reg_wr,
    output reg         protocol_error
);

    reg [7:0]  mem [0:65535];
    reg [7:0]  sr;
    reg [7:0]  byte_val;
    reg [3:0]  bit_cnt;
    reg        active;
    reg        ack_sent;
    reg        ack_en;
    reg        tx_mode;
    reg [7:0]  tx_shift;
    reg [15:0] addr;
    reg [1:0]  phase;
    reg        oe;
    reg        sda_out;

    wire [7:0] sr_nxt = {sr[6:0], sda};

    assign sda = oe ? sda_out : 1'bz;

    integer m;
    initial begin
        for (m = 0; m < 65536; m = m + 1) begin
            mem[m] = 8'h00;
        end
        sr             = 8'h00;
        byte_val       = 8'h00;
        bit_cnt        = 4'd0;
        active         = 1'b0;
        ack_sent       = 1'b0;
        ack_en         = 1'b0;
        tx_mode        = 1'b0;
        tx_shift       = 8'h00;
        addr           = 16'h0000;
        phase          = 2'd0;
        oe             = 1'b0;
        sda_out        = 1'b1;
        reg_wr         = 1'b0;
        reg_wr_addr    = 16'h0000;
        reg_wr_data    = 8'h00;
        protocol_error = 1'b0;
    end

    // 每收满一字节，按事务阶段更新寄存器地址或数据。
    task process_byte;
        begin
            reg_wr <= 1'b0;
            if (phase == 2'd0) begin
                if (byte_val[7:1] == DEV_ADDR) begin
                    if (byte_val[0]) begin
                        tx_mode  <= 1'b1;
                        oe       <= 1'b1;
                        sda_out  <= mem[addr][7];
                        tx_shift <= {mem[addr][6:0], 1'b0};
                        bit_cnt  <= 4'd1;
                    end else begin
                        phase <= 2'd1;
                    end
                end
            end else if (phase == 2'd1) begin
                addr[15:8] <= byte_val;
                phase      <= 2'd2;
            end else if (phase == 2'd2) begin
                addr[7:0] <= byte_val;
                phase      <= 2'd3;
            end else begin
                mem[addr] <= byte_val;
                reg_wr_addr    <= addr;
                reg_wr_data    <= byte_val;
                reg_wr         <= 1'b1;
                addr           <= addr + 16'd1;
            end
        end
    endtask

    // 检测起始与停止条件。
    always @(sda) begin
        if (scl) begin
            if (!sda) begin
                active   <= 1'b1;
                bit_cnt  <= 4'd0;
                ack_sent <= 1'b0;
                ack_en   <= 1'b0;
                tx_mode  <= 1'b0;
                oe       <= 1'b0;
                phase    <= 2'd0;
            end else begin
                active  <= 1'b0;
                oe      <= 1'b0;
                tx_mode <= 1'b0;
            end
        end
    end

    // 从机发送期间不采样自身驱动的数据。
    always @(posedge scl) begin
        if (active && !tx_mode && (bit_cnt < 4'd8)) begin
            sr      <= sr_nxt;
            bit_cnt <= bit_cnt + 4'd1;
            if (bit_cnt == 4'd7) begin
                byte_val <= sr_nxt;
                ack_en   <= (phase == 2'd0) ? (sr_nxt[7:1] == DEV_ADDR) : 1'b1;
            end
        end
    end

    // 驱动应答与返回数据，最后一位之后释放总线。
    always @(negedge scl) begin
        if (active) begin
            if (bit_cnt == 4'd8) begin
                if (tx_mode) begin
                    oe      <= 1'b0;
                    tx_mode <= 1'b0;
                end else if (!ack_sent) begin
                    ack_sent <= 1'b1;
                    oe       <= ack_en;
                    sda_out  <= 1'b0;
                end else begin
                    ack_sent <= 1'b0;
                    oe       <= 1'b0;
                    bit_cnt  <= 4'd0;
                    process_byte;
                end
            end else if (tx_mode) begin
                sda_out  <= tx_shift[7];
                tx_shift <= {tx_shift[6:0], 1'b0};
                bit_cnt  <= bit_cnt + 4'd1;
                oe       <= 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
