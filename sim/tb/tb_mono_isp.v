// 文件：tb_mono_isp.v
// 功能：独立验证黑电平增益、灰度滤波结果和同步延迟。

`timescale 1ns/1ps
module tb_mono_isp;
    localparam H=24, W=18, V=13, A=10, N=H*V*5, LAT=H+5;
    reg clk=0,rst_n=0;
    always #5 clk=~clk;
    reg [7:0] raw,gain,pix;
    reg [2:0] timing;
    wire [7:0] gray,scaled;
    wire [2:0] sync_out,scale_sync;
    mono_isp #(.H_TOTAL(H)) dut(.*);
    black_gain #(.BLACK(3)) bg(.clk(clk),.raw(raw),.gain(gain),.timing(timing),.pix(scaled),.sync_out(scale_sync));
    integer i,j,x,y,f,c,l,r,u,d,m,lo,hi,delta,b,v,expected,prev,seen;
    // 用含消隐的光栅索引生成有效区与行场标志。
    function automatic [2:0] tag(input integer n);
        integer xx,yy;
        begin
            xx=n%H; yy=(n/H)%V;
            tag=n<0 ? 0 : {xx<W && yy<A,xx==20,yy==11};
        end
    endfunction
    // 使用脉冲噪声、阶跃、低对比纹理和渐变等输入，消隐区填入非零值。
    function automatic integer sample(input integer n);
        integer xx,yy;
        begin
            xx=n%H; yy=(n/H)%V;
            if(xx>=W || yy>=A) sample=237;
            else case(n/(H*V))
                0: sample=(xx==4 && yy==3) ? 255 : (xx==9 && yy==5) ? 0 : 64;
                1: sample=xx<9 ? 1:254;
                2: sample=90+(n*7)%13;
                3: sample=(n*77+n/11)%256;
                default: sample=yy*25;
            endcase
        end
    endfunction
    initial begin
        seen=0; timing=0; pix=0;
        repeat(5) @(negedge clk);
        rst_n=1;
        for(i=0;i<N+LAT;i=i+1) begin
            pix=sample(i); timing=tag(i); raw=i%256; gain=(i%3==0)?160:(i%3==1)?64:48;
            @(posedge clk); #1;
            if(i>0 && (scaled!==prev || scale_sync!==tag(i-1))) $fatal(1,"BLC/gain %d",i);
            prev=raw>3 ? (raw-3)*gain/64 : 0;
            if(prev>255) prev=255;
            // 按预期流水线延迟回推中心像素索引。
            j=i-LAT;
            if(sync_out!==tag(j)) $fatal(1,"sync %d %b expected %b",j,sync_out,tag(j));
            if(sync_out[2]) begin
                x=j%H; y=(j/H)%V; c=sample(j);
                l=x==0?c:sample(j-1); r=x==W-1?c:sample(j+1);
                u=y==0?c:sample(j-H); d=y==A-1?c:sample(j+H);
                lo=l;hi=l;
                if(r<lo) lo=r; if(u<lo) lo=u; if(d<lo) lo=d;
                if(r>hi) hi=r; if(u>hi) hi=u; if(d>hi) hi=d;
                m=(l+r+u+d+2)/4; delta=c>m?c-m:m-c;
                b=delta/8; if(b>4)b=4;
                if(hi-lo<=16 && delta>=48) v=m;
                else if(hi-lo<=16 && delta<=12) v=(m+c+1)/2;
                else v=c>m?c+b:c-b;
                if(v<0)v=0; if(v>255)v=255;
                expected=$rtoi(0.5+255.0*((v/255.0)**0.70));
                if(gray!==expected) $fatal(1,"pixel %d got %d expected %d",j,gray,expected);
                seen=seen+1;
            end
            @(negedge clk);
        end
        if(seen!=W*A*5) $fatal(1,"count");
        $display("RESULT: tb_mono_isp PASSED"); $finish;
    end
endmodule
