// 文件：tmds_encoder.v
// 功能：对有效视频进行跳变最小化与直流平衡编码，消隐时发送控制码。

`timescale 1ns / 1ps
`default_nettype none

module tmds_encoder (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  din,
    input  wire [1:0]  ctrl,
    input  wire        de,
    output reg  [9:0]  dout
);

    // 第一级将八位像素转换为九位中间码。
    wire [3:0] n1d = din[0] + din[1] + din[2] + din[3] +
                     din[4] + din[5] + din[6] + din[7];

    // 置位数大于四，或等于四且最低位为零时选择同或链。
    wire xnor_mode = (n1d > 4'd4) || ((n1d == 4'd4) && (din[0] == 1'b0));

    reg [8:0] q_m;
    integer i;

    always @(*) begin
        q_m[0] = din[0];
        if (xnor_mode) begin
            for (i = 1; i < 8; i = i + 1) begin
                q_m[i] = ~(q_m[i-1] ^ din[i]);
            end
            q_m[8] = 1'b0;
        end else begin
            for (i = 1; i < 8; i = i + 1) begin
                q_m[i] = q_m[i-1] ^ din[i];
            end
            q_m[8] = 1'b1;
        end
    end

    // 第二级根据累计偏差决定是否反相，生成十位码字。
    reg [3:0] pc_qm;
    integer k;
    always @(*) begin
        pc_qm = 4'd0;
        for (k = 0; k < 8; k = k + 1) begin
            pc_qm = pc_qm + q_m[k];
        end
    end

    reg [8:0] q;
    reg [3:0] ones;
    reg en;
    reg [1:0] control;
    reg signed [5:0] rd;
    wire signed [5:0] balance = $signed({1'b0,ones,1'b0}) - 6'sd8;
    wire invert = (rd==0 || ones==4) ? !q[8] : (rd[5]==balance[5]);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            q<=0; ones<=0; en<=0; control<=0;
            dout<=10'b1101010100; rd<=0;
        end else begin
            q<=q_m; ones<=pc_qm; en<=de; control<=ctrl;
            if(!en) begin
                case(control)
                    0: dout<=10'b1101010100;
                    1: dout<=10'b0010101011;
                    2: dout<=10'b0101010100;
                    3: dout<=10'b1010101011;
                endcase
                rd<=0;
            end else if(invert) begin
                dout<={1'b1,q[8],~q[7:0]};
                rd<=rd-balance+(q[8]?6'sd2:6'sd0);
            end else begin
                dout<={1'b0,q};
                rd<=rd+balance-(q[8]?6'sd0:6'sd2);
            end
        end
    end
endmodule
`default_nettype wire
