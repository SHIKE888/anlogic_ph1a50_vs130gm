// 文件：tb_video_dma.sv
// 功能：模拟相机、AXI 应答和显示扫描，检查帧内容、选帧和缺行统计。

`timescale 1ns/1ps
module tb_video_dma #(parameter STABLE=0, SXGA75=0, FAULT=0);
reg cam=0,pix=0,clk=0,rst=0;
always #4.04 cam=~cam;
always #(SXGA75 ? 3.703704 : 4.62963) pix=~pix;
always #5 clk=~clk;
reg [11:0] x=0,y=1024;
reg [9:0] h=0;
reg [10:0] v=0;
reg [7:0] frame=1;
// 缺行用例同时抑制首帧某一行的包头和负载。
wire missing=FAULT && frame==1 && v==512;
wire [7:0] base={h[5:0],2'b0}+v[7:0]+frame;
// 首帧预取后，第二帧应在后续候选帧中胜出。
wire [7:0] flat=frame==2 ? 72 : (frame[0] ? 24 : 112);
wire [31:0] samples=STABLE ? {4{flat}} : {base+8'd3,base+8'd2,base+8'd1,base};
wire [7:0] raw,pixel_gain;
wire [15:0] drop_gray;
wire [15:0] stats;
wire [27:0] awaddr,araddr;
wire awvalid,wvalid,wlast,bready,arvalid,rready;
wire [127:0] wdata;
reg [127:0] memory[0:393215];
reg [18:0] wa,ra;
reg bvalid=0,reading=0,rvalid=0;
reg [15:0] noise=1;
wire wready=noise[0] || noise[1];
video_dma #(.STABLE_PREVIEW(STABLE)) dut(.cam(cam),.pix(pix),.clk(clk),.crst(rst),.prst(rst),.rst_n(rst),.phy_rdy(rst),
    // 简化存储模型按固定突发长度应答，未使用的输出端口显式留空。
    .debug(),.counts(),.awid(),.awlen(),.awsize(),.awburst(),.wstrb(),.arid(),.arlen(),.arsize(),.arburst(),
    .fs(!h&&!v),.line(h==1 && v<1024 && !missing),.valid(h>=4 && h<324 && v<1024 && !missing),.samples(samples),
    .x(x),.y(y),.raw(raw),.pixel_gain(pixel_gain),.drop_gray(drop_gray),.stats(stats),.awaddr(awaddr),.awvalid(awvalid),.awready(noise[2]),
    .wdata(wdata),.wvalid(wvalid),.wready(wready),.wlast(wlast),.bvalid(bvalid),.bready(bready),
    .bid(4'd0),.bresp(2'd0),.araddr(araddr),.arvalid(arvalid),.arready(noise[3]),.rid(4'd0),
    .rresp(2'd0),.rdata(memory[ra]),.rvalid(rvalid),.rready(rready),.rlast(&ra[6:0]));
initial begin #100 rst=1; #57000000 $fatal(1,"timeout"); end
always @(posedge cam) if(rst) begin
    if(h==499) begin
        h<=0;
        if(v==1055) begin v<=0; frame<=frame+1'b1; end
        else v<=v+1'b1;
    end else h<=h+1'b1;
end
// 用伪随机序列引入地址与数据通道反压，验证等待期间的握手行为。
always @(posedge clk) begin
    noise<={noise[14:0],noise[15]^noise[13]^noise[12]^noise[10]};
    if(awvalid && noise[2]) wa<=awaddr[22:4];
    if(wvalid && wready) begin
        if(wlast!==(&wa[6:0])) $fatal(1,"bad wlast");
        memory[wa]<=wdata; wa<=wa+1'b1; bvalid<=wlast;
    end
    if(bvalid && bready) bvalid<=0;
    if(arvalid && noise[3]) begin ra<=araddr[22:4]; reading<=1; end
    if(reading && (!rvalid || rready)) rvalid<=noise[4];
    if(rvalid && rready) begin
        ra<=ra+1'b1;
        if(&ra[6:0]) begin reading<=0; rvalid<=0; end
    end
end
reg check1=0,check2=0;
reg [7:0] expect1,expect2;
integer checked=0;
always @(posedge pix) if(rst) begin
    if(x==1687) begin x<=0; y<=(y==1065)?0:y+1'b1; end
    else x<=x+1'b1;
    check1<=dut.enable && x<1280 && y<1024;
    check2<=check1;
    expect1<=STABLE ? (checked<1280*1024-2 ? 8'd24 : 8'd72) : x[7:0]+y[7:0]+(FAULT ? 8'd18 : 8'd17); expect2<=expect1;
    if(check2) begin
        if(STABLE && pixel_gain!==(checked<1280*1024 ? 160 : 64))
            $fatal(1,"gain mismatch at %d: %d", checked, pixel_gain);
        if(drop_gray!==(FAULT ? 16'd1 : 16'd0)) $fatal(1,"unexpected dropped frame");
        if(raw!==expect2) $fatal(1,"pixel %d expected %h got %h",checked,expect2,raw);
        checked=checked+1;
        if(checked==(STABLE ? 2 : 1)*1280*1024) begin
            if(stats[15:10]!==6'b111000 || stats[9:0]<(FAULT ? 5 : 6)) $fatal(1,"status %h",stats);
            $display("RESULT: tb_video_dma PASSED: %d pixels, stats=%h",checked,stats); $finish;
        end
    end
end
endmodule

// 各种配置使用独立顶层，防止仿真器复用其他参数的优化结果。
module tb_video_dma75;
    tb_video_dma #(.SXGA75(1), .STABLE(1)) test();
endmodule
module tb_video_dma60;
    tb_video_dma #(.STABLE(1)) test();
endmodule
module tb_video_dma_drop;
    tb_video_dma #(.SXGA75(1), .FAULT(1)) test();
endmodule
