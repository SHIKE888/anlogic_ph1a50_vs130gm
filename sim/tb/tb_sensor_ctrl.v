// 文件：tb_sensor_ctrl.v
// 功能：检查上电时序、芯片编号、寄存器写入以及自动模式轮询。

`timescale 1ns / 1ps

`define SC_REG_PRINT(addr) mem[addr]

module tb_sensor_auto;
    tb_sensor_ctrl #(.AUTO_AE(1)) test();
endmodule

module tb_sensor_ctrl #(parameter AUTO_AE=0);

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    wire scl, sda;
    pullup (scl);
    pullup (sda);

    wire scl_o, sda_o, scl_oe, sda_oe;
    assign scl = scl_oe ? scl_o : 1'bz;
    assign sda = sda_oe ? sda_o : 1'bz;

    reg         start = 1'b0;
    reg  [15:0] exposure = 16'h1A00;
    reg  [7:0]  gain = 8'h20;
    reg         trigger_mode = 1'b1;
    reg         cfg_apply = 1'b0;

    wire        cam_pdn_n, busy, ready, id_ok;
    wire [15:0] err_cnt;
    wire [15:0] dbg_id;
    wire [31:0] dbg_rb;
    wire [39:0] dbg_ae;

    sc130gs_ctrl #(
        .AUTO_AE (AUTO_AE),
        .CLK_HZ    (50_000_000),
        .SCL_HZ    (400_000),
        .DELAY_DIV (1000)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (start),
        .exposure     (exposure),
        .gain         (gain),
        .trigger_mode (trigger_mode),
        .cfg_apply    (cfg_apply),
        .cam_pdn_n    (cam_pdn_n),
        .busy         (busy),
        .ready        (ready),
        .id_ok        (id_ok),
        .err_cnt      (err_cnt),
        .dbg_id       (dbg_id),
        .dbg_rb       (dbg_rb),
        .dbg_ae       (dbg_ae),
        .sda_i        (sda),
        .scl_o        (scl_o),
        .sda_o        (sda_o),
        .scl_oe       (scl_oe),
        .sda_oe       (sda_oe)
    );

    wire [15:0] wr_addr;
    wire [7:0]  wr_data;
    wire        wr_stb;
    wire        proto_err;

    i2c_slave_model #(.DEV_ADDR(7'h30)) slave (
        .scl            (scl),
        .sda            (sda),
        .reg_wr_addr    (wr_addr),
        .reg_wr_data    (wr_data),
        .reg_wr         (wr_stb),
        .protocol_error (proto_err)
    );

    `define REG(addr) slave.mem[(addr)]

    integer errors = 0;
    integer pd_rise_cycle = -1;
    integer pd_fall_cycle = -1;
    integer cycle = 0;

    always @(posedge clk) cycle <= cycle + 1;

    // 记录 PDN 的实际边沿，不将复位初值视为跳变。
    reg pd_q;
    always @(posedge clk) begin
        pd_q <= cam_pdn_n;
        if (rst_n && cam_pdn_n !== pd_q) begin
            if (cam_pdn_n) pd_rise_cycle <= cycle;
            else           pd_fall_cycle <= cycle;
        end
    end

    task apply_cfg;
        begin
            @(negedge clk);
            cfg_apply = 1'b1;
            @(negedge clk);
            cfg_apply = 1'b0;
            wait (ready && !busy);
            repeat (20) @(negedge clk);
        end
    endtask

    initial begin
        $display("=== tb_sensor_ctrl ===");

        // 设置传感器编号回读值。
        `REG(16'h3107) = 8'h01;
        `REG(16'h3108) = 8'h30;

        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        if (cam_pdn_n !== 1'b1) begin
            $display("FAIL: cam_pdn_n must be high (powered down) in reset");
            errors = errors + 1;
        end

        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;

        wait (ready);
        repeat (50) @(negedge clk);

        if (cam_pdn_n !== 1'b0) begin
            $display("FAIL: cam_pdn_n = %b while running, expected 0", cam_pdn_n);
            errors = errors + 1;
        end else begin
            $display("PASS: cam_pdn_n low (sensor running)");
        end
        if (pd_fall_cycle < 0) begin
            $display("FAIL: no power-down release edge observed");
            errors = errors + 1;
        end else if ((pd_fall_cycle < 400) || (pd_fall_cycle > 700)) begin
            $display("FAIL: release after %0d clocks, expected ~500 (10 us)", pd_fall_cycle);
            errors = errors + 1;
        end else begin
            $display("PASS: power-down released after %0d clocks (10 us)", pd_fall_cycle);
        end

        if (`REG(16'h0100) !== 8'h01) begin
            $display("FAIL: 0x0100 = %02x, expected 01 (stream on)", `REG(16'h0100));
            errors = errors + 1;
        end else begin
            $display("PASS: stream enabled");
        end
        if (`REG(16'h3018) !== 8'h70) begin
            $display("FAIL: 0x3018 = %02x, expected 70 (4 lanes)", `REG(16'h3018));
            errors = errors + 1;
        end else begin
            $display("PASS: 4-lane MIPI configuration written");
        end
        if (`REG(16'h3031) !== 8'h0A) begin
            $display("FAIL: 0x3031 = %02x, expected 0A (RAW10)", `REG(16'h3031));
            errors = errors + 1;
        end else begin
            $display("PASS: RAW10 output mode written");
        end
        if (`REG(16'h5040) !== 8'h00) begin
            $display("FAIL: 0x5040 = %02x, expected 00 (live)", `REG(16'h5040));
            errors = errors + 1;
        end else begin
            $display("PASS: live mode enabled");
        end
        if (`REG(16'h3234) !== 8'h81) begin
            $display("FAIL: 0x3234 = %02x, expected 81 (trigger + slave)", `REG(16'h3234));
            errors = errors + 1;
        end else begin
            $display("PASS: external trigger (slave) mode written");
        end
        if (AUTO_AE) begin
            if (`REG(16'h3E03) !== 0 || `REG(16'h3518) !== 1 || `REG(16'h3519) !== 0 ||
                {`REG(16'h3E01),`REG(16'h3E02)} !== 16'h2050) errors=errors+1;
            // 模拟传感器自主调节，确认轮询未改写曝光和增益。
            `REG(16'h3E02)=8'hA0;
            `REG(16'h3E09)=8'h30;
            wait(busy); wait(!busy);
            if (!ready || err_cnt || proto_err || dbg_ae !== 40'h0020A00230 ||
                dbg_rb !== 32'h0A7000D2) errors=errors+1;
            if (errors==0) $display("RESULT: tb_sensor_auto PASSED");
            else $display("RESULT: tb_sensor_auto FAILED %h %h", dbg_ae,dbg_rb);
            $finish;
        end
        if (`REG(16'h3E01) !== exposure[15:8] || `REG(16'h3E02) !== exposure[7:0]) begin
            $display("FAIL: exposure registers %02x:%02x, expected %04x",
                     `REG(16'h3E01), `REG(16'h3E02), exposure);
            errors = errors + 1;
        end else begin
            $display("PASS: exposure written %04x", exposure);
        end
        if (id_ok !== 1'b1) begin
            $display("FAIL: chip id read back as %04x, id_ok low", dbg_id);
            errors = errors + 1;
        end else begin
            $display("PASS: chip id read back (0x0130)");
        end

        exposure = 16'h0800;
        gain     = 8'h40;
        trigger_mode = 1'b0;
        apply_cfg;

        if (`REG(16'h3E01) !== 8'h08 || `REG(16'h3E02) !== 8'h00) begin
            $display("FAIL: exposure not updated on cfg_apply (%02x:%02x)",
                     `REG(16'h3E01), `REG(16'h3E02));
            errors = errors + 1;
        end else begin
            $display("PASS: cfg_apply updated the exposure");
        end
        if (`REG(16'h3E09) !== 8'h40) begin
            $display("FAIL: gain not updated on cfg_apply (%02x)", `REG(16'h3E09));
            errors = errors + 1;
        end else begin
            $display("PASS: cfg_apply updated the gain");
        end
        if (`REG(16'h3234) !== 8'h00) begin
            $display("FAIL: trigger mode not cleared (%02x)", `REG(16'h3234));
            errors = errors + 1;
        end else begin
            $display("PASS: cfg_apply switched to free running mode");
        end

        if (proto_err) begin
            $display("FAIL: I2C protocol error reported");
            errors = errors + 1;
        end

        if (errors == 0) $display("RESULT: tb_sensor_ctrl PASSED");
        else             $display("RESULT: tb_sensor_ctrl FAILED (%0d errors)", errors);
        $finish;
    end

    initial begin
        #130_000_000;
        $display("RESULT: tb_sensor_ctrl TIMEOUT");
        $finish;
    end

endmodule
