// 文件：bayer_rgb.v
// 功能：可选双线性去马赛克；RED 指定红色位置的行列奇偶性，黑白模组旁路。

`timescale 1ns/1ps
module bayer_rgb #(
    parameter [1:0] RED=2'b11,
    parameter WIDTH=1280, HEIGHT=1024
)(
    input wire clk,
    input wire [11:0] x,y,
    input wire [7:0] raw,
    input wire [2:0] timing,
    output reg [2:0] sync,
    output reg [23:0] rgb
);
    // 两行像素连同消隐时序一起缓存，同一地址提前一拍读取。
    reg [18:0] rows[0:2047];
    reg [18:0] prev;
    reg [11:0] col,row;
    reg [7:0] pixel;
    reg [2:0] t,t_mid;
    always @(posedge clk) begin
        prev<=rows[x[10:0]];
        rows[col[10:0]]<={t,prev[7:0],pixel};
        col<=x; row<=y; pixel<=raw; t<=timing;
        t_mid<=prev[18:16]; sync<=t_mid;
    end
    // 边缘采用镜像邻点，保持滤色阵列的奇偶相位。
    wire [7:0] top=(row==1) ? pixel : prev[15:8];
    wire [7:0] mid=prev[7:0];
    wire [7:0] bot=(row==HEIGHT) ? top : pixel;
    reg [7:0] a,b,d,e,g,h;
    wire [7:0] tl=(col==1)?top:a, ml=(col==1)?mid:d, bl=(col==1)?bot:g;
    wire [7:0] tr=(col==WIDTH)?a:top, mr=(col==WIDTH)?d:mid, br=(col==WIDTH)?g:bot;
    wire [9:0] diag=tl+tr+bl+br+10'd2;
    wire [9:0] cross_sum=b+h+ml+mr+10'd2;
    wire [8:0] hor=ml+mr+9'd1, ver=b+h+9'd1;
    always @(posedge clk) begin
        a<=b; b<=top; d<=e; e<=mid; g<=h; h<=bot;
        case((~{row[0],col[0]}) ^ RED)
            2'b00: rgb<={e,cross_sum[9:2],diag[9:2]};
            2'b01: rgb<={hor[8:1],e,ver[8:1]};
            2'b10: rgb<={ver[8:1],e,hor[8:1]};
            2'b11: rgb<={diag[9:2],cross_sum[9:2],e};
        endcase
    end
endmodule
