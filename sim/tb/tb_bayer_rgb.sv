// 文件：tb_bayer_rgb.sv
// 功能：用合成 Bayer 输入核对颜色插值和有效像素输出。

`timescale 1ns/1ps
module tb_bayer_rgb;
reg clk=0;
always #5 clk=~clk;
reg [11:0] x=0,y=0;
wire [2:0] sync;
wire [23:0] rgb;
wire [7:0] raw=(x>=16 || y>=8)?0:(x[0]!=y[0])?8'd80:x[0]?8'd220:8'd25;
bayer_rgb #(.WIDTH(16),.HEIGHT(8)) dut(.clk(clk),.x(x),.y(y),.raw(raw),
    .timing({x<16 && y<8,x==18,y==9}),.sync(sync),.rgb(rgb));
integer seen=0;
always @(posedge clk) begin
    if(y>1 || (y==1 && x>=3)) begin
        if(sync[2]!== (x>=3 && x<19 && y<=8)) $fatal(1,"sync %d %d",x,y);
        if(sync[2]) begin
            if(rgb!=={8'd220,8'd80,8'd25}) $fatal(1,"color %d %d %h",x,y,rgb);
            seen=seen+1;
        end
    end
    if(x==21) begin y<=y+1'b1; x<=0; end else x<=x+1'b1;
    if(y==10) begin
        if(seen!=128) $fatal(1,"count");
        $display("RESULT: tb_bayer_rgb PASSED"); $finish;
    end
end
endmodule
