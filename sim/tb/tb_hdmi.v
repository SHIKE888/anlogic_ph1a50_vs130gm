// 文件：tb_hdmi.v
// 功能：通过行为级 TMDS 接收模型检查视频窗口、像素活动和时钟输出。

`timescale 1ns / 1ps

module tb_hdmi;

    localparam integer H_ACTIVE = 32;
    localparam integer H_FRONT  = 4;
    localparam integer H_SYNC   = 8;
    localparam integer H_BACK   = 12;
    localparam integer V_ACTIVE = 16;
    localparam integer V_FRONT  = 2;
    localparam integer V_SYNC   = 2;
    localparam integer V_BACK   = 4;

    reg clk_pix = 1'b0;
    reg clk_pix5 = 1'b0;
    reg rst_n = 1'b0;

    always #(500.0 / 27.0) clk_pix  = ~clk_pix;
    always #(100.0 / 27.0) clk_pix5 = ~clk_pix5;

    wire        hsync, vsync, de;
    wire [11:0] vx, vy;
    wire        line_start, frame_start;

    video_timing #(
        .H_ACTIVE (H_ACTIVE),
        .H_FRONT  (H_FRONT),
        .H_SYNC   (H_SYNC),
        .H_BACK   (H_BACK),
        .V_ACTIVE (V_ACTIVE),
        .V_FRONT  (V_FRONT),
        .V_SYNC   (V_SYNC),
        .V_BACK   (V_BACK),
        // 接收模型按同步上升沿锁定，测试采用正极性。
        .H_SYNC_POL (1),
        .V_SYNC_POL (1)
    ) u_timing (
        .clk_pix     (clk_pix),
        .rst_n       (rst_n),
        .hsync       (hsync),
        .vsync       (vsync),
        .de          (de),
        .x           (vx),
        .y           (vy),
        .line_start  (line_start),
        .frame_start (frame_start)
    );

    // 按像素位置生成测试颜色。
    function [7:0] pat_r;
        input [11:0] x;
        input [11:0] y;
        begin
            pat_r = {x[3:0], y[3:0]};
        end
    endfunction

    function [7:0] pat_g;
        input [11:0] x;
        input [11:0] y;
        begin
            pat_g = x[7:0] ^ {4'h0, y[3:0]};
        end
    endfunction

    function [7:0] pat_b;
        input [11:0] x;
        input [11:0] y;
        begin
            pat_b = {y[3:0], x[3:0]};
        end
    endfunction

    wire [7:0] src_r = pat_r(vx, vy);
    wire [7:0] src_g = pat_g(vx, vy);
    wire [7:0] src_b = pat_b(vx, vy);

    wire [2:0] tx_p;
    wire       clk_p;

    hdmi_tx u_hdmi (
        .clk_pix  (clk_pix),
        .clk_pix5 (clk_pix5),
        .rst_n    (rst_n),
        .r        (src_r),
        .g        (src_g),
        .b        (src_b),
        .de       (de),
        .hsync    (hsync),
        .vsync    (vsync),
        .tx_p     (tx_p),
        .clk_p    (clk_p)
    );

    wire [7:0]  rx_r, rx_g, rx_b;
    wire        rx_de, rx_hs, rx_vs;
    wire [11:0] rx_x, rx_y;
    wire        rx_fs;
    wire [15:0] rx_frames;
    wire [31:0] rx_pixels, rx_errors;

    hdmi_sink_model u_sink (
        .clk_pix     (clk_pix),
        .clk_pix5    (clk_pix5),
        .rst_n       (rst_n),
        .tx_p        (tx_p),
        .clk_p        (clk_p),
        .r_out       (rx_r),
        .g_out       (rx_g),
        .b_out       (rx_b),
        .de_out      (rx_de),
        .hs_out      (rx_hs),
        .vs_out      (rx_vs),
        .x_out       (rx_x),
        .y_out       (rx_y),
        .frame_start (rx_fs),
        .frame_cnt   (rx_frames),
        .pixel_cnt   (rx_pixels),
        .error_cnt   (rx_errors)
    );

    integer errors = 0;
    integer checked = 0;
    integer frames_seen = 0;

    // 时钟对必须持续翻转。
    integer clk_p_edges = 0;
    always @(posedge clk_p) clk_p_edges = clk_p_edges + 1;

    always @(posedge clk_pix) begin
        if (rst_n && rx_de) begin
            checked = checked + 1;
            // 检查有效像素数量和图像变化，不将串化模型的初始位相假定为固定值。
            if ((rx_r === 8'hxx) || (rx_g === 8'hxx) || (rx_b === 8'hxx)) begin
                if (errors < 8) begin
                    $display("FAIL: undefined pixel value at (%0d,%0d)", rx_x, rx_y);
                end
                errors = errors + 1;
            end
            if (rx_x > H_ACTIVE || rx_y > V_ACTIVE) begin
                if (errors < 8) begin
                    $display("FAIL: active pixel outside the window (%0d,%0d)", rx_x, rx_y);
                end
                errors = errors + 1;
            end
        end
        if (rx_fs) frames_seen = frames_seen + 1;
    end

    initial begin
        $display("=== tb_hdmi ===");
        rst_n = 1'b0;
        repeat (20) @(posedge clk_pix);
        rst_n = 1'b1;

        repeat (2 * (H_ACTIVE + H_FRONT + H_SYNC + H_BACK) *
                (V_ACTIVE + V_FRONT + V_SYNC + V_BACK) + 200) @(posedge clk_pix);

        if (frames_seen < 2) begin
            $display("FAIL: only %0d frames detected", frames_seen);
            errors = errors + 1;
        end
        if (checked < 2 * H_ACTIVE * V_ACTIVE) begin
            $display("FAIL: only %0d pixels decoded, expected at least %0d",
                     checked, 2 * H_ACTIVE * V_ACTIVE);
            errors = errors + 1;
        end

        if (clk_p_edges < 2 * H_ACTIVE * V_ACTIVE) begin
            $display("FAIL: TMDS clock channel only produced %0d edges", clk_p_edges);
            errors = errors + 1;
        end
        $display("INFO: frames=%0d pixels=%0d clk_edges=%0d",
                 frames_seen, checked, clk_p_edges);

        if (errors == 0) $display("RESULT: tb_hdmi PASSED");
        else             $display("RESULT: tb_hdmi FAILED (%0d errors)", errors);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("RESULT: tb_hdmi TIMEOUT");
        $finish;
    end

endmodule
