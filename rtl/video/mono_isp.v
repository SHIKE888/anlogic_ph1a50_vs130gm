// 文件：mono_isp.v
// 功能：黑白预览流水线：黑电平、增益、十字邻域滤波和伽马映射。

`timescale 1ns/1ps
`default_nettype none
// 先扣除 RAW8 黑电平并截零，再乘 Q2.6 增益；增益与同步信号随像素一起延迟。
module black_gain #(parameter [7:0] BLACK=3)(
    input wire clk,
    input wire [7:0] raw,gain,
    input wire [2:0] timing,
    output wire [7:0] pix,
    output reg [2:0] sync_out
);
    reg [7:0] linear,gain_q;
    reg [2:0] timing_q;
    reg [15:0] product;
    always @(posedge clk) begin
        linear<=raw>BLACK ? raw-BLACK : 0;
        gain_q<=gain; timing_q<=timing;
        product<=linear*gain_q; sync_out<=timing_q;
    end
    assign pix=|product[15:14] ? 8'hff : product[13:6];
endmodule

// 输入包含消隐区，设计延迟为 H_TOTAL + 5 个像素周期。
module mono_isp #(parameter integer H_TOTAL=1688)(
    input wire clk, rst_n,
    input wire [7:0] pix,
    input wire [2:0] timing,
    output reg [7:0] gray,
    output reg [2:0] sync_out
);
    // 读地址比写地址超前一格，用输出寄存器补足行延迟，避免同址读写。
    reg [10:0] line1 [0:H_TOTAL-1];
    reg [8:0] line2 [0:H_TOTAL-1];
    reg [11:0] wr;
    wire [11:0] rd = wr==H_TOTAL-1 ? 12'd0 : wr+1'b1;
    reg [10:0] east,mid;
    reg [8:0] north_q,north,west,south;
    reg [1:0] full;
    always @(posedge clk) begin
        if (!rst_n) begin wr<=0; full<=0; end
        else begin
            wr<=rd;
            if (rd==0) full<={full[0],1'b1};
        end
        line1[wr]<={timing,pix}; east<=line1[rd]; mid<=east;
        // 第二级行缓存从 east 取数，抵消其额外的一拍，使上邻点与 mid 同列。
        line2[wr]<={east[10],east[7:0]}; north_q<=line2[rd]; north<=north_q;
        west<={mid[10],mid[7:0]}; south<={timing[2],pix};
    end
    // 行缓存装满标志先于数据一拍；邻点无效时回退到中心像素。
    reg [1:0] valid;
    reg left_valid;
    reg [7:0] c,l,r,u,d;
    reg [2:0] t0,t1,t2,t3;
    always @(posedge clk) begin
        valid<=rst_n ? full : 0;
        left_valid<=rst_n && valid[0];
        c<=mid[7:0];
        l<=left_valid && west[8] ? west[7:0] : mid[7:0];
        r<=east[10] ? east[7:0] : mid[7:0];
        u<=valid[1] && north[8] ? north[7:0] : mid[7:0];
        d<=south[8] ? south[7:0] : mid[7:0];
        t0<=rst_n && valid[0] ? mid[10:8] : 0;
        t1<=rst_n ? t0 : 0; t2<=rst_n ? t1 : 0;
        t3<=rst_n ? t2 : 0; sync_out<=rst_n ? t3 : 0;
    end
    reg [8:0] hsum,vsum;
    reg [7:0] hlo,hhi,vlo,vhi,c1,c2,lo,hi,avg;
    wire [9:0] total={1'b0,hsum}+vsum+10'd2;
    always @(posedge clk) begin
        hsum<={1'b0,l}+r; vsum<={1'b0,u}+d; c1<=c;
        hlo<=l<r ? l:r; hhi<=l>r ? l:r;
        vlo<=u<d ? u:d; vhi<=u>d ? u:d;
        lo<=hlo<vlo ? hlo:vlo; hi<=hhi>vhi ? hhi:vhi;
        avg<=total[9:2]; c2<=c1;
    end
    // 平坦背景下替换孤立异常点或混合降噪，边缘锐化最多改变四级灰度。
    wire [7:0] delta=c2>avg ? c2-avg : avg-c2;
    wire [7:0] span=hi-lo;
    wire [8:0] blend={1'b0,c2}+avg+9'd1;
    wire [2:0] boost=delta>=32 ? 3'd4 : delta[5:3];
    wire [8:0] plus={1'b0,c2}+boost;
    reg [7:0] filtered;
    always @(posedge clk) begin
        if (span<=16 && delta>=48) filtered<=avg;
        else if (span<=16 && delta<=12) filtered<=blend[8:1];
        else if (c2>avg) filtered<=plus[8] ? 8'hff : plus[7:0];
        else filtered<=c2<boost ? 8'd0 : c2-boost;
    end
    // 固定查找表：round(255 × (输入 / 255)^0.70)。
    always @(posedge clk) begin
        case (filtered)
            8'd0: gray<=8'd0;
            8'd1: gray<=8'd5;
            8'd2: gray<=8'd9;
            8'd3: gray<=8'd11;
            8'd4: gray<=8'd14;
            8'd5: gray<=8'd16;
            8'd6: gray<=8'd18;
            8'd7: gray<=8'd21;
            8'd8: gray<=8'd23;
            8'd9: gray<=8'd25;
            8'd10: gray<=8'd26;
            8'd11: gray<=8'd28;
            8'd12: gray<=8'd30;
            8'd13: gray<=8'd32;
            8'd14: gray<=8'd33;
            8'd15: gray<=8'd35;
            8'd16: gray<=8'd37;
            8'd17: gray<=8'd38;
            8'd18: gray<=8'd40;
            8'd19: gray<=8'd41;
            8'd20: gray<=8'd43;
            8'd21: gray<=8'd44;
            8'd22: gray<=8'd46;
            8'd23: gray<=8'd47;
            8'd24: gray<=8'd49;
            8'd25: gray<=8'd50;
            8'd26: gray<=8'd52;
            8'd27: gray<=8'd53;
            8'd28: gray<=8'd54;
            8'd29: gray<=8'd56;
            8'd30: gray<=8'd57;
            8'd31: gray<=8'd58;
            8'd32: gray<=8'd60;
            8'd33: gray<=8'd61;
            8'd34: gray<=8'd62;
            8'd35: gray<=8'd64;
            8'd36: gray<=8'd65;
            8'd37: gray<=8'd66;
            8'd38: gray<=8'd67;
            8'd39: gray<=8'd69;
            8'd40: gray<=8'd70;
            8'd41: gray<=8'd71;
            8'd42: gray<=8'd72;
            8'd43: gray<=8'd73;
            8'd44: gray<=8'd75;
            8'd45: gray<=8'd76;
            8'd46: gray<=8'd77;
            8'd47: gray<=8'd78;
            8'd48: gray<=8'd79;
            8'd49: gray<=8'd80;
            8'd50: gray<=8'd82;
            8'd51: gray<=8'd83;
            8'd52: gray<=8'd84;
            8'd53: gray<=8'd85;
            8'd54: gray<=8'd86;
            8'd55: gray<=8'd87;
            8'd56: gray<=8'd88;
            8'd57: gray<=8'd89;
            8'd58: gray<=8'd90;
            8'd59: gray<=8'd92;
            8'd60: gray<=8'd93;
            8'd61: gray<=8'd94;
            8'd62: gray<=8'd95;
            8'd63: gray<=8'd96;
            8'd64: gray<=8'd97;
            8'd65: gray<=8'd98;
            8'd66: gray<=8'd99;
            8'd67: gray<=8'd100;
            8'd68: gray<=8'd101;
            8'd69: gray<=8'd102;
            8'd70: gray<=8'd103;
            8'd71: gray<=8'd104;
            8'd72: gray<=8'd105;
            8'd73: gray<=8'd106;
            8'd74: gray<=8'd107;
            8'd75: gray<=8'd108;
            8'd76: gray<=8'd109;
            8'd77: gray<=8'd110;
            8'd78: gray<=8'd111;
            8'd79: gray<=8'd112;
            8'd80: gray<=8'd113;
            8'd81: gray<=8'd114;
            8'd82: gray<=8'd115;
            8'd83: gray<=8'd116;
            8'd84: gray<=8'd117;
            8'd85: gray<=8'd118;
            8'd86: gray<=8'd119;
            8'd87: gray<=8'd120;
            8'd88: gray<=8'd121;
            8'd89: gray<=8'd122;
            8'd90: gray<=8'd123;
            8'd91: gray<=8'd124;
            8'd92: gray<=8'd125;
            8'd93: gray<=8'd126;
            8'd94: gray<=8'd127;
            8'd95: gray<=8'd128;
            8'd96: gray<=8'd129;
            8'd97: gray<=8'd130;
            8'd98: gray<=8'd131;
            8'd99: gray<=8'd131;
            8'd100: gray<=8'd132;
            8'd101: gray<=8'd133;
            8'd102: gray<=8'd134;
            8'd103: gray<=8'd135;
            8'd104: gray<=8'd136;
            8'd105: gray<=8'd137;
            8'd106: gray<=8'd138;
            8'd107: gray<=8'd139;
            8'd108: gray<=8'd140;
            8'd109: gray<=8'd141;
            8'd110: gray<=8'd142;
            8'd111: gray<=8'd142;
            8'd112: gray<=8'd143;
            8'd113: gray<=8'd144;
            8'd114: gray<=8'd145;
            8'd115: gray<=8'd146;
            8'd116: gray<=8'd147;
            8'd117: gray<=8'd148;
            8'd118: gray<=8'd149;
            8'd119: gray<=8'd150;
            8'd120: gray<=8'd150;
            8'd121: gray<=8'd151;
            8'd122: gray<=8'd152;
            8'd123: gray<=8'd153;
            8'd124: gray<=8'd154;
            8'd125: gray<=8'd155;
            8'd126: gray<=8'd156;
            8'd127: gray<=8'd157;
            8'd128: gray<=8'd157;
            8'd129: gray<=8'd158;
            8'd130: gray<=8'd159;
            8'd131: gray<=8'd160;
            8'd132: gray<=8'd161;
            8'd133: gray<=8'd162;
            8'd134: gray<=8'd163;
            8'd135: gray<=8'd163;
            8'd136: gray<=8'd164;
            8'd137: gray<=8'd165;
            8'd138: gray<=8'd166;
            8'd139: gray<=8'd167;
            8'd140: gray<=8'd168;
            8'd141: gray<=8'd168;
            8'd142: gray<=8'd169;
            8'd143: gray<=8'd170;
            8'd144: gray<=8'd171;
            8'd145: gray<=8'd172;
            8'd146: gray<=8'd173;
            8'd147: gray<=8'd173;
            8'd148: gray<=8'd174;
            8'd149: gray<=8'd175;
            8'd150: gray<=8'd176;
            8'd151: gray<=8'd177;
            8'd152: gray<=8'd178;
            8'd153: gray<=8'd178;
            8'd154: gray<=8'd179;
            8'd155: gray<=8'd180;
            8'd156: gray<=8'd181;
            8'd157: gray<=8'd182;
            8'd158: gray<=8'd182;
            8'd159: gray<=8'd183;
            8'd160: gray<=8'd184;
            8'd161: gray<=8'd185;
            8'd162: gray<=8'd186;
            8'd163: gray<=8'd186;
            8'd164: gray<=8'd187;
            8'd165: gray<=8'd188;
            8'd166: gray<=8'd189;
            8'd167: gray<=8'd190;
            8'd168: gray<=8'd190;
            8'd169: gray<=8'd191;
            8'd170: gray<=8'd192;
            8'd171: gray<=8'd193;
            8'd172: gray<=8'd194;
            8'd173: gray<=8'd194;
            8'd174: gray<=8'd195;
            8'd175: gray<=8'd196;
            8'd176: gray<=8'd197;
            8'd177: gray<=8'd197;
            8'd178: gray<=8'd198;
            8'd179: gray<=8'd199;
            8'd180: gray<=8'd200;
            8'd181: gray<=8'd201;
            8'd182: gray<=8'd201;
            8'd183: gray<=8'd202;
            8'd184: gray<=8'd203;
            8'd185: gray<=8'd204;
            8'd186: gray<=8'd204;
            8'd187: gray<=8'd205;
            8'd188: gray<=8'd206;
            8'd189: gray<=8'd207;
            8'd190: gray<=8'd208;
            8'd191: gray<=8'd208;
            8'd192: gray<=8'd209;
            8'd193: gray<=8'd210;
            8'd194: gray<=8'd211;
            8'd195: gray<=8'd211;
            8'd196: gray<=8'd212;
            8'd197: gray<=8'd213;
            8'd198: gray<=8'd214;
            8'd199: gray<=8'd214;
            8'd200: gray<=8'd215;
            8'd201: gray<=8'd216;
            8'd202: gray<=8'd217;
            8'd203: gray<=8'd217;
            8'd204: gray<=8'd218;
            8'd205: gray<=8'd219;
            8'd206: gray<=8'd220;
            8'd207: gray<=8'd220;
            8'd208: gray<=8'd221;
            8'd209: gray<=8'd222;
            8'd210: gray<=8'd223;
            8'd211: gray<=8'd223;
            8'd212: gray<=8'd224;
            8'd213: gray<=8'd225;
            8'd214: gray<=8'd226;
            8'd215: gray<=8'd226;
            8'd216: gray<=8'd227;
            8'd217: gray<=8'd228;
            8'd218: gray<=8'd228;
            8'd219: gray<=8'd229;
            8'd220: gray<=8'd230;
            8'd221: gray<=8'd231;
            8'd222: gray<=8'd231;
            8'd223: gray<=8'd232;
            8'd224: gray<=8'd233;
            8'd225: gray<=8'd234;
            8'd226: gray<=8'd234;
            8'd227: gray<=8'd235;
            8'd228: gray<=8'd236;
            8'd229: gray<=8'd237;
            8'd230: gray<=8'd237;
            8'd231: gray<=8'd238;
            8'd232: gray<=8'd239;
            8'd233: gray<=8'd239;
            8'd234: gray<=8'd240;
            8'd235: gray<=8'd241;
            8'd236: gray<=8'd242;
            8'd237: gray<=8'd242;
            8'd238: gray<=8'd243;
            8'd239: gray<=8'd244;
            8'd240: gray<=8'd244;
            8'd241: gray<=8'd245;
            8'd242: gray<=8'd246;
            8'd243: gray<=8'd247;
            8'd244: gray<=8'd247;
            8'd245: gray<=8'd248;
            8'd246: gray<=8'd249;
            8'd247: gray<=8'd249;
            8'd248: gray<=8'd250;
            8'd249: gray<=8'd251;
            8'd250: gray<=8'd251;
            8'd251: gray<=8'd252;
            8'd252: gray<=8'd253;
            8'd253: gray<=8'd254;
            8'd254: gray<=8'd254;
            8'd255: gray<=8'd255;
        endcase
    end
endmodule
`default_nettype wire
