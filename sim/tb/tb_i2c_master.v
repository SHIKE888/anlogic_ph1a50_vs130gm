// 文件：tb_i2c_master.v
// 功能：通过从机模型检查寄存器写入与重复起始读取。

`timescale 1ns / 1ps

module tb_i2c_master;

    reg clk = 1'b0;
    reg rst_n = 1'b0;

    always #10 clk = ~clk;

    wire scl, sda;
    pullup (scl);
    pullup (sda);

    wire scl_o, sda_o, scl_oe, sda_oe;
    wire sda_i = sda;

    assign scl = scl_oe ? scl_o : 1'bz;
    assign sda = sda_oe ? sda_o : 1'bz;

    reg         start = 1'b0;
    reg  [6:0]  dev_addr = 7'h30;
    reg  [15:0] reg_addr = 16'h0000;
    reg  [7:0]  wr_data = 8'h00;
    reg         rd_req = 1'b0;
    wire [7:0]  rd_data;
    wire        busy, done, nack, timeout;

    i2c_master #(
        .CLK_HZ     (50_000_000),
        .SCL_HZ     (400_000),
        .TIMEOUT_MS (2)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (start),
        .dev_addr (dev_addr),
        .reg_addr (reg_addr),
        .wr_data  (wr_data),
        .rd_req   (rd_req),
        .rd_data  (rd_data),
        .busy     (busy),
        .done     (done),
        .nack     (nack),
        .timeout  (timeout),
        .sda_i    (sda_i),
        .scl_o    (scl_o),
        .sda_o    (sda_o),
        .scl_oe   (scl_oe),
        .sda_oe   (sda_oe)
    );

    wire [15:0] wr_addr;
    wire [7:0]  wr_val;
    wire        wr_stb;
    wire        proto_err;

    i2c_slave_model #(
        .DEV_ADDR (7'h30)
    ) slave (
        .scl            (scl),
        .sda            (sda),
        .reg_wr_addr    (wr_addr),
        .reg_wr_data    (wr_val),
        .reg_wr         (wr_stb),
        .protocol_error (proto_err)
    );

    integer errors = 0;

    task do_access;
        input        rd;
        input [15:0] addr;
        input [7:0]  data;
        begin
            @(negedge clk);
            dev_addr = 7'h30;
            reg_addr = addr;
            wr_data  = data;
            rd_req   = rd;
            start    = 1'b1;
            @(negedge clk);
            start    = 1'b0;
            wait (done);
            @(negedge clk);
        end
    endtask

    initial begin
        $display("=== tb_i2c_master ===");
        rst_n = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        // 先写入测试值。
        do_access(1'b0, 16'h1234, 8'hA5);
        if (nack) begin
            $display("FAIL: unexpected NACK on write");
            errors = errors + 1;
        end
        if (slave.mem[16'h1234] !== 8'hA5) begin
            $display("FAIL: memory holds %02x, expected A5", slave.mem[16'h1234]);
            errors = errors + 1;
        end else begin
            $display("PASS: write 0x1234 = 0xA5");
        end

        // 回读同一地址并核对。
        do_access(1'b1, 16'h1234, 8'h00);
        if (nack) begin
            $display("FAIL: unexpected NACK on read");
            errors = errors + 1;
        end
        if (rd_data !== 8'hA5) begin
            $display("FAIL: read back %02x, expected A5", rd_data);
            errors = errors + 1;
        end else begin
            $display("PASS: read  0x1234 -> 0xA5");
        end

        if (proto_err) begin
            $display("FAIL: slave reported a protocol error");
            errors = errors + 1;
        end

        if (errors == 0) $display("RESULT: tb_i2c_master PASSED");
        else             $display("RESULT: tb_i2c_master FAILED (%0d errors)", errors);
        $finish;
    end

    // 超时退出，避免总线停滞造成仿真挂起。
    initial begin
        #5_000_000;
        $display("RESULT: tb_i2c_master TIMEOUT");
        $finish;
    end

endmodule
