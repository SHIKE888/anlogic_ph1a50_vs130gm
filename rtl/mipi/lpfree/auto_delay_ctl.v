// 文件：auto_delay_ctl.v
// 功能：等待有效数据后扫描输入延迟，选择最长连续通过区间的中点。
// 来源：米联客 mipi_csi_lpfree 适配版，保留原模块的隐式网络设置。

// 此模块按全通道对齐周期数评分，扫描 0～31 档；顶层默认使用 mipi_front 强制指定的档位。
`timescale 1ns / 1ps
`default_nettype wire

module auto_delay_ctl #(
    parameter MIPI_LAN      = 4,
    parameter LAN_DATA_CUNT = 10'h3ff  // 保留旧参数名兼容（未使用）
) (
    input   wire                    I_byte_clk,
    input   wire                    I_reset_n,
    input   wire [MIPI_LAN-1:0]    I_byte_align_done,
    output  reg  [5:0]             O_delay_value,
    output  reg                    O_delay_vaild,
    output  reg                    O_auto_delay_done,
    output  wire [5:0]             O_dbg_best_len  // 最长通过区间宽度
);

// ---- 参数 ----
localparam [15:0] TEST_LEN    = 16'h7FFF;  // 测试计数上限
localparam [15:0] PASS_THRESH = 16'd64;  // 至少 64 个周期全部通道对齐才算通过

// ---- 状态定义 ----
localparam [3:0]
    ST_WAIT_DATA = 4'd0,  // 等待 相机 开始发送数据
    ST_WAIT_SET  = 4'd1,  // 等待初始延迟稳定
    ST_SET_TAP   = 4'd2,
    ST_SETTLE    = 4'd3,
    ST_TEST      = 4'd4,
    ST_NEXT      = 4'd5,
    ST_FIND      = 4'd6,
    ST_APPLY     = 4'd7,
    ST_DONE      = 4'd8;

reg [3:0]   state;
reg [5:0]   scan_tap;
reg [15:0]  cnt;  // 稳定期与测试期共用计数器
reg [15:0]  align_cnt;  // 全通道对齐周期数
reg         pass_flag;

wire w_all_aligned = & I_byte_align_done;
wire w_any_aligned = | I_byte_align_done;

// ---- 等待 相机 数据计数器 ----
reg [23:0]  wait_cnt;

// ---- 连续通过区间跟踪 ----
reg [5:0]  cur_start;
reg [5:0]  cur_len;
reg        in_run;
reg [5:0]  best_start;
reg [5:0]  best_len;

assign O_dbg_best_len = best_len;

// ---- 主状态机 ----
always @(posedge I_byte_clk or negedge I_reset_n) begin
    if (!I_reset_n) begin
        state             <= ST_WAIT_DATA;
        scan_tap          <= 6'd0;
        cnt               <= 16'd0;
        align_cnt         <= 16'd0;
        pass_flag         <= 1'b0;
        O_delay_value     <= 6'd32;
        O_delay_vaild     <= 1'b0;
        O_auto_delay_done <= 1'b0;
        wait_cnt          <= 24'd0;
        cur_start         <= 6'd0;
        cur_len           <= 6'd0;
        in_run            <= 1'b0;
        best_start        <= 6'd0;
        best_len          <= 6'd0;
    end else begin
        O_delay_vaild <= 1'b0;

        case (state)
        // ---- 等待 相机 发送数据 ----
        ST_WAIT_DATA: begin
            O_delay_value <= 6'd32;  // 扫描前的等待档位
            O_delay_vaild <= 1'b1;
            wait_cnt      <= 24'd0;
            cnt           <= 16'd0;
            state         <= ST_WAIT_SET;
        end

        ST_WAIT_SET: begin
            wait_cnt <= wait_cnt + 1'b1;
            // 任一路对齐或等待计数器最高位置位后开始扫描。
            if (w_any_aligned || wait_cnt[23]) begin
                scan_tap <= 6'd0;
                state    <= ST_SET_TAP;
            end
        end

        // ---- 逐档扫描 ----
        ST_SET_TAP: begin
            O_delay_value <= scan_tap;
            O_delay_vaild <= 1'b1;
            cnt           <= 16'd0;
            align_cnt     <= 16'd0;
            state         <= ST_SETTLE;
        end

        ST_SETTLE: begin
            if (cnt == 16'hFF) begin
                cnt       <= 16'd0;
                pass_flag <= 1'b0;
                state     <= ST_TEST;
            end else
                cnt <= cnt + 1'b1;
        end

        ST_TEST: begin
            if (cnt == TEST_LEN) begin
                pass_flag <= (align_cnt >= PASS_THRESH);
                state     <= ST_NEXT;
            end else begin
                cnt <= cnt + 1'b1;
                if (w_all_aligned)
                    align_cnt <= align_cnt + 1'b1;
            end
        end

        ST_NEXT: begin
            if (pass_flag) begin
                if (!in_run) begin
                    in_run    <= 1'b1;
                    cur_start <= scan_tap;
                    cur_len   <= 6'd1;
                end else begin
                    cur_len   <= cur_len + 1'b1;
                end
            end else begin
                if (in_run) begin
                    if (cur_len > best_len) begin
                        best_start <= cur_start;
                        best_len   <= cur_len;
                    end
                    in_run  <= 1'b0;
                    cur_len <= 6'd0;
                end
            end

            // 扫描限制为 32 档，以兼容仅支持五位延迟值的 PHY。
            if (scan_tap == 6'd31) begin
                state <= ST_FIND;
            end else begin
                scan_tap <= scan_tap + 1'b1;
                state    <= ST_SET_TAP;
            end
        end

        ST_FIND: begin
            if (in_run && cur_len > best_len) begin
                best_start <= cur_start;
                best_len   <= cur_len;
            end
            state <= ST_APPLY;
        end

        ST_APPLY: begin
            if (best_len != 6'd0) begin
                O_delay_value <= best_start + best_len[5:1];
            end else begin
                O_delay_value <= 6'd32;
            end
            O_delay_vaild <= 1'b1;
            state         <= ST_DONE;
        end

        ST_DONE: begin
            O_auto_delay_done <= 1'b1;
        end

        default: state <= ST_WAIT_DATA;
        endcase
    end
end

endmodule
