// 文件：tb_trigger.v
// 功能：检查触发脉宽和最小间隔。

`timescale 1ns / 1ps

module tb_trigger;

    localparam integer CLK_HZ = 50_000_000;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    reg  ext_in = 1'b0;
    wire ext_pulse, ext_level;

    trigger_input #(
        .DEBOUNCE_CYCLES     (10),
        .MIN_INTERVAL_CYCLES (100)
    ) u_in (
        .clk        (clk),
        .rst_n      (rst_n),
        .trig_i     (ext_in),
        .trig_pulse (ext_pulse),
        .trig_level (ext_level)
    );

    reg  [1:0] source = 2'b00;
    reg        enable = 1'b0;
    wire       trig_out, trig_ack, trig_busy;
    wire [15:0] trig_count;

    // 50 MHz 下 2 µs 对应 100 拍，20 µs 对应 1000 拍。
    trigger_gen #(
        .CLK_HZ          (CLK_HZ),
        .EXPO_NS         (2000),
        .MIN_PERIOD_NS   (20000),
        .TIMER_PERIOD_NS (40000)
    ) u_gen (
        .clk        (clk),
        .rst_n      (rst_n),
        .source     (source),
        .ext_pulse  (ext_pulse),
        .sync_pulse (1'b0),
        .enable     (enable),
        .trig_out   (trig_out),
        .trig_ack   (trig_ack),
        .trig_count (trig_count),
        .busy       (trig_busy)
    );

    integer errors = 0;
    integer width = 0;
    integer last_width = 0;
    integer pulses = 0;
    integer first_pulse_cycle = -1;
    integer cycle = 0;

    always @(posedge clk) cycle <= cycle + 1;

    // 按系统时钟计量高电平宽度。
    always @(posedge clk) begin
        if (trig_out) begin
            width <= width + 1;
        end else if (width != 0) begin
            last_width <= width;
            width      <= 0;
        end
        if (trig_ack) begin
            pulses <= pulses + 1;
            if (first_pulse_cycle < 0) first_pulse_cycle <= cycle;
        end
    end

    task do_pulse;
        begin
            @(negedge clk);
            ext_in = 1'b1;
            repeat (30) @(negedge clk);
            ext_in = 1'b0;
            repeat (30) @(negedge clk);
        end
    endtask

    integer i;
    integer cnt_before;

    initial begin
        $display("=== tb_trigger ===");
        rst_n = 1'b0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);

        enable = 1'b1;
        source = 2'b00;
        do_pulse;

        if (pulses != 1) begin
            $display("FAIL: %0d trigger pulses for one external edge", pulses);
            errors = errors + 1;
        end else begin
            $display("PASS: one external edge produced one trigger");
        end
        repeat (150) @(posedge clk);
        if (last_width < 90 || last_width > 115) begin
            $display("FAIL: pulse width %0d clocks, expected ~100", last_width);
            errors = errors + 1;
        end else begin
            $display("PASS: pulse width %0d clocks", last_width);
        end

        cnt_before = pulses;
        do_pulse;
        if (pulses != cnt_before) begin
            $display("FAIL: trigger accepted inside the minimum period");
            errors = errors + 1;
        end else begin
            $display("PASS: minimum period enforced");
        end

        repeat (40000) @(posedge clk);
        cnt_before = pulses;
        for (i = 0; i < 8; i = i + 1) begin
            @(negedge clk);
            ext_in = 1'b1;
            repeat (15) @(negedge clk);
            ext_in = 1'b0;
            repeat (5) @(negedge clk);
        end
        repeat (200) @(negedge clk);
        if (pulses != cnt_before + 1) begin
            $display("FAIL: debounce produced %0d pulses, expected 1", pulses - cnt_before);
            errors = errors + 1;
        end else begin
            $display("PASS: debounce collapsed the bounce into one trigger");
        end

        repeat (40000) @(posedge clk);
        source = 2'b01;
        cnt_before = pulses;
        repeat (4200) @(posedge clk);
        if ((pulses - cnt_before) < 2) begin
            $display("FAIL: timer source produced %0d pulses in 4200 clocks",
                     pulses - cnt_before);
            errors = errors + 1;
        end else begin
            $display("PASS: timer source produced %0d pulses", pulses - cnt_before);
        end

        if (errors == 0) $display("RESULT: tb_trigger PASSED");
        else             $display("RESULT: tb_trigger FAILED (%0d errors)", errors);
        $finish;
    end

    initial begin
        #2_000_000;
        $display("RESULT: tb_trigger TIMEOUT");
        $finish;
    end

endmodule
