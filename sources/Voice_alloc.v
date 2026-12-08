// SHYqwq 26.12.08
// Module Name: Voice_alloc
//
// 16 声部分配器：note-on 找空闲声部、note-off 按 (音高, 通道) 找回并放音
// 分配口径（CONFIRM005_A3 与 2026-12-03 WORK002）：
// 1. 按到达顺序填空闲声部，全满则丢新音（不抢旧声部）
// 2. 同 (音高, 通道) 再次按下按"合并 + 引用计数"，不占第二个声部，也不叠出 +6 dB
// 3. note-off 只减引用计数，减到 0 才放 gate；找不到对应声部的 note-off 直接丢弃
// 4. "空闲" = 引用计数为 0 且引擎报告该声部彻底静音（gate=0 且包络=0），
//    所以释音尾巴不会被新音掐掉
// 波形按通道查表：ch0–3 脉冲 25%、ch4–9 三角、ch10–15 锯齿
// 音高增量查 128 项表：Inc = round(2^32 × 440 × 2^((n-69)/12) / 48828.125)
//
// Re: 26.12.08 新建

module Voice_alloc (
    input         I_Clk,
    input         I_Rst,       // 同步复位，高有效
    input         I_EvValid,   // 事件有效：valid/ready 握手，每拍最多一个事件
    input         I_EvOn,      // 1 = note-on，0 = note-off
    input  [6:0]  I_EvNote,    // 音高 0 ~ 127
    input  [6:0]  I_EvVel,     // 力度 1 ~ 127
    input  [3:0]  I_EvCh,      // 通道 0 ~ 15
    output        O_EvReady,   // 分配是单拍组合操作，恒可接收
    input  [15:0] I_Busy,      // 引擎声部占用图（gate 或包络未完）
    output        O_CtrlWe,    // 写音高增量 / 力度 / 波形
    output        O_GateWe,    // 写 gate
    output [3:0]  O_VoiceIdx,  // 目标声部
    output [31:0] O_Inc,
    output [6:0]  O_Vel,
    output [1:0]  O_Wave,
    output        O_Gate
);

    // 声部登记表：按下时记录 (音高, 通道)，note-off 靠它找回声部
    // 加 keep 的理由同 Synth_engine 的声部表：演示键盘的音高只有 5 个值，综合会把恒定位剪掉
    (* ram_style = "registers", keep = "true" *) reg [6:0] R_Note [0:15];
    (* ram_style = "registers", keep = "true" *) reg [3:0] R_Ch   [0:15];
    (* ram_style = "registers", keep = "true" *) reg [2:0] R_Ref  [0:15];   // 引用计数，0 = 未占用

    // 通道 -> 波形（CONFIRM005_A3 A1）
    function [1:0] wave_of;
        input [3:0] ch;
        begin
            if (ch <= 4'd3)      wave_of = 2'd0;   // 脉冲 25%
            else if (ch <= 4'd9) wave_of = 2'd1;   // 三角
            else                 wave_of = 2'd2;   // 锯齿
        end
    endfunction

    // 音高 -> 32 bit 相位增量（12 平均律，参考音 A4 = 69 = 440 Hz）
    function [31:0] inc_of;
        input [6:0] n;
        begin
            case (n)
                 7'd0: inc_of = 32'd719151;
                 7'd1: inc_of = 32'd761914;
                 7'd2: inc_of = 32'd807220;
                 7'd3: inc_of = 32'd855219;
                 7'd4: inc_of = 32'd906073;
                 7'd5: inc_of = 32'd959951;
                 7'd6: inc_of = 32'd1017033;
                 7'd7: inc_of = 32'd1077509;
                 7'd8: inc_of = 32'd1141581;
                 7'd9: inc_of = 32'd1209463;
                 7'd10: inc_of = 32'd1281381;
                 7'd11: inc_of = 32'd1357576;
                 7'd12: inc_of = 32'd1438302;
                 7'd13: inc_of = 32'd1523828;
                 7'd14: inc_of = 32'd1614439;
                 7'd15: inc_of = 32'd1710439;
                 7'd16: inc_of = 32'd1812147;
                 7'd17: inc_of = 32'd1919903;
                 7'd18: inc_of = 32'd2034066;
                 7'd19: inc_of = 32'd2155018;
                 7'd20: inc_of = 32'd2283162;
                 7'd21: inc_of = 32'd2418926;
                 7'd22: inc_of = 32'd2562762;
                 7'd23: inc_of = 32'd2715152;
                 7'd24: inc_of = 32'd2876604;
                 7'd25: inc_of = 32'd3047655;
                 7'd26: inc_of = 32'd3228878;
                 7'd27: inc_of = 32'd3420877;
                 7'd28: inc_of = 32'd3624293;
                 7'd29: inc_of = 32'd3839805;
                 7'd30: inc_of = 32'd4068132;
                 7'd31: inc_of = 32'd4310035;
                 7'd32: inc_of = 32'd4566323;
                 7'd33: inc_of = 32'd4837851;
                 7'd34: inc_of = 32'd5125525;
                 7'd35: inc_of = 32'd5430304;
                 7'd36: inc_of = 32'd5753207;
                 7'd37: inc_of = 32'd6095311;
                 7'd38: inc_of = 32'd6457757;
                 7'd39: inc_of = 32'd6841755;
                 7'd40: inc_of = 32'd7248587;
                 7'd41: inc_of = 32'd7679610;
                 7'd42: inc_of = 32'd8136263;
                 7'd43: inc_of = 32'd8620071;
                 7'd44: inc_of = 32'd9132647;
                 7'd45: inc_of = 32'd9675702;
                 7'd46: inc_of = 32'd10251050;
                 7'd47: inc_of = 32'd10860609;
                 7'd48: inc_of = 32'd11506414;
                 7'd49: inc_of = 32'd12190621;
                 7'd50: inc_of = 32'd12915513;
                 7'd51: inc_of = 32'd13683509;
                 7'd52: inc_of = 32'd14497173;
                 7'd53: inc_of = 32'd15359220;
                 7'd54: inc_of = 32'd16272527;
                 7'd55: inc_of = 32'd17240142;
                 7'd56: inc_of = 32'd18265294;
                 7'd57: inc_of = 32'd19351405;
                 7'd58: inc_of = 32'd20502099;
                 7'd59: inc_of = 32'd21721217;
                 7'd60: inc_of = 32'd23012828;
                 7'd61: inc_of = 32'd24381242;
                 7'd62: inc_of = 32'd25831026;
                 7'd63: inc_of = 32'd27367019;
                 7'd64: inc_of = 32'd28994347;
                 7'd65: inc_of = 32'd30718440;
                 7'd66: inc_of = 32'd32545054;
                 7'd67: inc_of = 32'd34480283;
                 7'd68: inc_of = 32'd36530588;
                 7'd69: inc_of = 32'd38702809;
                 7'd70: inc_of = 32'd41004198;
                 7'd71: inc_of = 32'd43442435;
                 7'd72: inc_of = 32'd46025656;
                 7'd73: inc_of = 32'd48762484;
                 7'd74: inc_of = 32'd51662052;
                 7'd75: inc_of = 32'd54734038;
                 7'd76: inc_of = 32'd57988693;
                 7'd77: inc_of = 32'd61436880;
                 7'd78: inc_of = 32'd65090107;
                 7'd79: inc_of = 32'd68960566;
                 7'd80: inc_of = 32'd73061175;
                 7'd81: inc_of = 32'd77405619;
                 7'd82: inc_of = 32'd82008396;
                 7'd83: inc_of = 32'd86884869;
                 7'd84: inc_of = 32'd92051312;
                 7'd85: inc_of = 32'd97524968;
                 7'd86: inc_of = 32'd103324105;
                 7'd87: inc_of = 32'd109468076;
                 7'd88: inc_of = 32'd115977386;
                 7'd89: inc_of = 32'd122873760;
                 7'd90: inc_of = 32'd130180214;
                 7'd91: inc_of = 32'd137921133;
                 7'd92: inc_of = 32'd146122350;
                 7'd93: inc_of = 32'd154811237;
                 7'd94: inc_of = 32'd164016792;
                 7'd95: inc_of = 32'd173769738;
                 7'd96: inc_of = 32'd184102625;
                 7'd97: inc_of = 32'd195049936;
                 7'd98: inc_of = 32'd206648209;
                 7'd99: inc_of = 32'd218936151;
                7'd100: inc_of = 32'd231954772;
                7'd101: inc_of = 32'd245747521;
                7'd102: inc_of = 32'd260360429;
                7'd103: inc_of = 32'd275842266;
                7'd104: inc_of = 32'd292244700;
                7'd105: inc_of = 32'd309622474;
                7'd106: inc_of = 32'd328033585;
                7'd107: inc_of = 32'd347539477;
                7'd108: inc_of = 32'd368205249;
                7'd109: inc_of = 32'd390099873;
                7'd110: inc_of = 32'd413296419;
                7'd111: inc_of = 32'd437872302;
                7'd112: inc_of = 32'd463909545;
                7'd113: inc_of = 32'd491495042;
                7'd114: inc_of = 32'd520720858;
                7'd115: inc_of = 32'd551684531;
                7'd116: inc_of = 32'd584489400;
                7'd117: inc_of = 32'd619244949;
                7'd118: inc_of = 32'd656067170;
                7'd119: inc_of = 32'd695078954;
                7'd120: inc_of = 32'd736410499;
                7'd121: inc_of = 32'd780199746;
                7'd122: inc_of = 32'd826592837;
                7'd123: inc_of = 32'd875744605;
                7'd124: inc_of = 32'd927819089;
                7'd125: inc_of = 32'd982990083;
                7'd126: inc_of = 32'd1041441715;
                7'd127: inc_of = 32'd1103369062;
                default: inc_of = 32'h0000_0000;
            endcase
        end
    endfunction

    // 空闲声部：引用计数 0 且引擎已静音，取编号最小的一个
    reg [3:0] W_FreeIdx;
    reg       W_FreeAny;
    integer   i;

    always @(*) begin
        W_FreeAny = 1'b0;
        W_FreeIdx = 4'd0;
        for (i = 15; i >= 0; i = i - 1) begin
            if ((R_Ref[i] == 3'd0) && (I_Busy[i] == 1'b0)) begin
                W_FreeAny = 1'b1;
                W_FreeIdx = i[3:0];
            end
        end
    end

    // 已登记的同 (音高, 通道) 声部：合并 / 放音都从这里找
    reg [3:0] W_MatchIdx;
    reg       W_MatchAny;

    always @(*) begin
        W_MatchAny = 1'b0;
        W_MatchIdx = 4'd0;
        for (i = 15; i >= 0; i = i - 1) begin
            if ((R_Ref[i] != 3'd0) && (R_Note[i] == I_EvNote) && (R_Ch[i] == I_EvCh)) begin
                W_MatchAny = 1'b1;
                W_MatchIdx = i[3:0];
            end
        end
    end

    wire W_OnNew   = I_EvValid &  I_EvOn & ~W_MatchAny & W_FreeAny;   // 新占一个声部
    wire W_OnMerge = I_EvValid &  I_EvOn &  W_MatchAny;               // 同音再按，只加计数
    wire W_OffHit  = I_EvValid & ~I_EvOn &  W_MatchAny;               // 找到该放的声部
    wire W_OffLast = W_OffHit & (R_Ref[W_MatchIdx] <= 3'd1);          // 计数减到 0，放 gate

    assign O_EvReady  = 1'b1;
    assign O_CtrlWe   = W_OnNew;
    assign O_GateWe   = W_OnNew | W_OffLast;
    assign O_VoiceIdx = W_OnNew ? W_FreeIdx : W_MatchIdx;
    assign O_Inc      = inc_of(I_EvNote);
    assign O_Vel      = I_EvVel;
    assign O_Wave     = wave_of(I_EvCh);
    assign O_Gate     = W_OnNew;   // gate 写 1 只发生在新建声部；放音时写 0

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            for (i = 0; i < 16; i = i + 1) begin
                R_Note[i] <= 7'd0;
                R_Ch[i]   <= 4'd0;
                R_Ref[i]  <= 3'd0;
            end
        end else if (W_OnNew) begin
            R_Note[W_FreeIdx] <= I_EvNote;
            R_Ch[W_FreeIdx]   <= I_EvCh;
            R_Ref[W_FreeIdx]  <= 3'd1;
        end else if (W_OnMerge) begin
            if (R_Ref[W_MatchIdx] != 3'd7) R_Ref[W_MatchIdx] <= R_Ref[W_MatchIdx] + 3'd1;
        end else if (W_OffHit) begin
            R_Ref[W_MatchIdx] <= R_Ref[W_MatchIdx] - 3'd1;
        end
    end

endmodule
