// 文件：video_dma.v
// 功能：相机、AXI 和显示三个时钟域之间的灰度帧缓存与预览选帧。

`timescale 1ns/1ps
module video_dma #(parameter STABLE_PREVIEW=0) (
    input wire cam, crst, fs, line, valid,
    input wire [31:0] samples,
    input wire pix, prst,
    input wire [11:0] x,y,
    output reg [7:0] raw,
    input  wire         clk,
    input  wire         rst_n,
    input  wire         phy_rdy,
    output wire [15:0] debug,
    output reg [15:0] drop_gray,
    output reg [7:0] pixel_gain,

    // AXI 写地址。
    output wire [3:0]   awid,
    output wire [27:0]  awaddr,
    output wire [7:0]   awlen,
    output wire [2:0]   awsize,
    output wire [1:0]   awburst,
    output reg          awvalid,
    input  wire         awready,

    // AXI 写数据，每拍 16 字节。
    output wire [127:0] wdata,
    output wire [15:0]  wstrb,
    output wire         wlast,
    output reg          wvalid,
    input  wire         wready,

    // AXI 写响应。
    input  wire [3:0]   bid,
    input  wire [1:0]   bresp,
    input  wire         bvalid,
    output wire         bready,

    // AXI 读地址。
    output wire [3:0]   arid,
    output wire [27:0]  araddr,
    output wire [7:0]   arlen,
    output wire [2:0]   arsize,
    output wire [1:0]   arburst,
    output reg          arvalid,
    input  wire         arready,

    // AXI 读数据。
    input  wire [3:0]   rid,
    input  wire [127:0] rdata,
    input  wire [1:0]   rresp,
    input  wire         rlast,
    input  wire         rvalid,
    output wire         rready,

    output wire [15:0] stats,
    output wire [15:0] counts
);
// 读写方向各使用八个 2 KiB 页；每帧 640 页，每页一次突发，不跨 4 KiB 边界。
reg [127:0] capture [0:1023];
reg [127:0] display [0:1023];
reg [9:0] tags [0:7];
// 采集环指针含回绕位，寄存后的格雷码跨域；页标签保持到写响应返回。
reg [3:0] filled, consumed, put, get, c1,c2,f1,f2;
wire [2:0] ci=put[2:0], wi=get[2:0];
wire full = filled=={~c2[3:2],c2[1:0]};
wire [3:0] put_next=put+1'b1, get_next=get+1'b1;
reg [7:0] posted, released;
reg [7:0] p1,p2,d1,d2;
reg [2:0] ri,pi;
reg [95:0] pack_data;
reg [8:0] offset;
reg [9:0] page;
reg [8:0] groups;
reg [10:0] lines,last_lines;
reg [15:0] frames;
reg [13:0] idle;
reg active,overflow;
wire gap = &idle;
wire start_frame = fs || (line && gap);
// 每四组相邻的四像素样本组成一个 128 位数据拍。
always @(posedge cam) begin
    if(valid && active) begin
        pack_data <= {samples,pack_data[95:32]};
        if(offset[1:0]==3 && !full)
            capture[{ci,offset[8:2]}] <= {samples,pack_data};
    end
end
always @(posedge cam or negedge crst) begin
    if(!crst) begin
        c1<=0; c2<=0; filled<=0; put<=0; offset<=0; page<=0;
        groups<=0; lines<=0; frames<=0; last_lines<=0;
        idle<=0; active<=0; overflow<=0;
    end else begin
        c1<=consumed; c2<=c1;
        if(line || fs) idle<=0; else if(!gap) idle<=idle+1'b1;
        if(start_frame) begin
            last_lines<=lines; lines<=line; frames<=frames+1'b1;
            offset<=0; page<=0; active<=1; groups<=0;
        end else if(line) begin
            lines<=lines+1'b1; groups<=0;
            if(lines!=0 && groups!=320) active<=0;
        end else if(valid && active) begin
            groups<=groups+1'b1;
            offset<=offset+1'b1;
            if(full) begin active<=0; overflow<=1; end
            else if(&offset) begin
                tags[ci]<=page; filled<=put_next^(put_next>>1); put<=put_next;
                page<=page+1'b1;
                if(page==639) active<=0;
            end
        end
    end
end
// 三缓冲分别跟踪写入帧、显示帧和候选帧，避免覆盖在读数据。
reg [1:0] writer,reader,latest;
reg [9:0] wp,rp;
reg [6:0] wb,rb;
reg [1:0] ws,rs;
reg [127:0] wd;
reg ready_frame,err;
reg [15:0] completed;
assign awid=0; assign arid=0; assign awlen=127; assign arlen=127;
assign awsize=4; assign arsize=4; assign awburst=1; assign arburst=1;
assign awaddr={5'b0,writer,wp,11'b0};
assign araddr={5'b0,reader,rp,11'b0};
assign wstrb=16'hffff; assign wlast=&wb; assign wdata=wd;
assign bready=ws==3; assign rready=rs==2;
wire take=wready && wvalid;
// 中间 512 页每拍抽取两个相邻样本，共 2^17 个样本，留出末尾 64 页计算增益。
reg [24:0] light;
reg [7:0] score,best;
// 预览增益为 Q2.6 格式，目标均值 72，限幅范围 0.75～2.5 倍。
reg [7:0] gain, candidate_gain, read_gain;
reg [13:0] scaled;
reg [7:0] page_gain [0:7];
wire [7:0] mean = light[24:17];
wire select_frame = ready_frame && rs==0 && posted[ri]==d2[ri] && rp==0;
always @(posedge clk) begin
    if(awvalid && wp==0) light<=0;
    else if(take && wp>=64 && wp<576) light<=light+wd[7:0]+wd[15:8];
    if(awvalid && wp==576) begin gain<=0; scaled<={7'd0,mean[7:1]}; end
    else if(gain<160 && scaled<4608) begin
        gain<=gain+1'b1; scaled<=scaled+mean;
    end
    if(rready && rvalid && rlast) page_gain[ri]<=read_gain;
    score<=mean>=72 ? mean-8'd72 : 8'd72-mean;
end
always @(posedge clk) begin
    wd<=capture[{wi,wb+take}];
    if(rready && rvalid) display[{ri,rb}]<=rdata;
end
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        f1<=0; f2<=0; d1<=0; d2<=0; consumed<=0; posted<=0;
        get<=0; ri<=0; wp<=0; rp<=0; wb<=0; rb<=0;
        writer<=1; reader<=0; latest<=2; ready_frame<=0;
        ws<=0; rs<=0; awvalid<=0; wvalid<=0; arvalid<=0;
        err<=0; completed<=0; best<=255;
    end else begin
        f1<=filled; f2<=f1; d1<=released; d2<=d1;
        // 每次开始读取新帧时重置候选评分；同拍完成的写帧进入下一轮。
        if(select_frame) best<=255;
        // 写状态依次等待整页、提交地址、传输数据、确认响应；最后一页完成才发布帧。
        case(ws)
        0: if(phy_rdy && consumed!=f2) begin
            wp<=tags[wi]; awvalid<=1; ws<=1;
            if(tags[wi]==0) begin
                if(reader!=0 && latest!=0) writer<=0;
                else if(reader!=1 && latest!=1) writer<=1;
                else writer<=2;
            end
        end
        1: if(awready) begin awvalid<=0; wvalid<=1; ws<=2; end
        2: if(take) begin
            wb<=wb+1'b1;
            if(wlast) begin wvalid<=0; ws<=3; end
        end
        3: if(bvalid) begin
            if(|bresp) err<=1;
            consumed<=get_next^(get_next>>1); get<=get_next; ws<=0;
            if(wp==639 && !err && !bresp) begin
                if(!STABLE_PREVIEW || select_frame || score<=best) begin
                    latest<=writer; best<=score;
                    candidate_gain<=gain<48 ? 8'd48 : gain;
                end
                ready_frame<=1; completed<=completed+1'b1;
            end
        end
        endcase
        // 读帧首地址确定后锁定帧号和增益，收到 RLAST 后交给显示端。
        case(rs)
        0: if(ready_frame && posted[ri]==d2[ri]) begin
            if(rp==0) begin reader<=latest; read_gain<=candidate_gain; end
            arvalid<=1; rs<=1;
        end
        1: if(arready) begin arvalid<=0; rs<=2; end
        2: if(rvalid) begin
            if(|rresp || rlast!=(&rb)) err<=1;
            rb<=rb+1'b1;
            if(rlast) begin
                rp<=rp==639 ? 0 : rp+1'b1;
                posted[ri]<=~posted[ri]; ri<=ri+1'b1; rs<=0;
            end
        end
        endcase
    end
end
reg [10:0] pos;
reg [127:0] word;
reg [3:0] sel;
reg [7:0] gain_q;
reg show,underflow,enable;
wire visible=x<1280 && y<1024;
wire play=visible && enable && p2[pi]!=released[pi];
// 按页内偏移寻址，低四位选择 128 位数据中的灰度字节。
always @(posedge pix) begin
    word<=display[{pi,pos[10:4]}]; sel<=pos[3:0];
    gain_q<=page_gain[pi]; pixel_gain<=gain_q;
    raw<=show ? word[sel*8+:8] : 0;
end
always @(posedge pix or negedge prst) begin
    if(!prst) begin
        p1<=0; p2<=0; released<=0; pi<=0; pos<=0;
        enable<=0; underflow<=0; show<=0;
    end else begin
        p1<=posted; p2<=p1; show<=play;
        if(y==1025 && x==0 && (&(p2^released))) enable<=1;
        if(play) begin
            pos<=pos+1'b1;
            if(&pos) begin released[pi]<=p2[pi]; pi<=pi+1'b1; end
        end else if(visible && enable) underflow<=1;
    end
end
assign stats={phy_rdy,ready_frame,enable,err,overflow,underflow,completed[9:0]};
assign debug={wp,ws,rs,active,show};
// 以相邻帧起点为界，统计未收齐 640 页的帧，忽略启动前空档。
reg [15:0] drops;
reg seen_frame;
always @(posedge cam or negedge crst) begin
    if(!crst) begin drops<=0; drop_gray<=0; seen_frame<=0; end
    else begin
        drop_gray<=drops^(drops>>1);
        if(start_frame) begin
            seen_frame<=1;
            if(seen_frame && page!=640) drops<=drops+1'b1;
        end
    end
end
assign counts={frames[4:0],last_lines};
endmodule
