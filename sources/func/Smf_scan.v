// SHYqwq 26.12.05
// Module Name: Smf_scan
//
// 多轨事件归并：32 路轨道状态、最小 NextTick 选择（同 tick 取轨号小的）、单事件解码。
// 支持 format 0/1、running status、1~4 字节变长 delta、meta、SysEx；
// note-on/off、tempo、EOT 分别上报 type 1/2/3/4，其余事件上报 type 0，保证时间照常流逝。
// 文件字节由内部预取队列从 File_ram 读出（读延迟 1 拍），事件解码按字节出队。
// 错误码：1 表/参数非法、2 读越界、3 非法字节流、4 VLV 超过 4 字节。
//

module Smf_scan (
    input         I_Clk,
    input         I_Rst,        // 同步复位，高有效
    input         I_Start,      // 建表完成后启动，单周期
    input  [7:0]  I_TrackNum,   // 实际轨道数
    input         I_TblWrEn,    // 轨道表写入
    input  [4:0]  I_TblIdx,
    input  [15:0] I_TblAddr,    // 该轨数据起始地址
    input  [15:0] I_TblLen,     // 该轨数据长度
    output [15:0] O_Addr,       // File_ram 读地址
    input  [7:0]  I_Data,       // File_ram 读数据，落后地址 1 拍
    output reg        O_EvValid,
    output reg [31:0] O_EvTick,   // 本事件的绝对 tick
    output reg [6:0]  O_EvNote,
    output reg [6:0]  O_EvVel,
    output reg [2:0]  O_EvType,  // 0 其他、1 note-off、2 note-on、3 tempo、4 EOT
    output reg [23:0] O_EvTempo,
    input             I_EvAck,   // 预扫描取走事件
    output            O_Busy,
    output            O_Done,
    output            O_Err,
    output reg [2:0]  O_ErrCode
);

    localparam [4:0] S_IDLE       = 5'd0,
                     S_INIT0      = 5'd1,
                     S_INIT_SETUP = 5'd2,
                     S_INIT_DELTA = 5'd3,
                     S_PICK0      = 5'd4,
                     S_PICK_LOOP  = 5'd5,
                     S_PICK_GO    = 5'd6,
                     S_WAIT_STREAM= 5'd7,
                     S_EV_STATUS  = 5'd8,
                     S_EV_D0      = 5'd9,
                     S_EV_DATA    = 5'd10,
                     S_META_TYPE  = 5'd11,
                     S_META_LEN   = 5'd12,
                     S_META_BODY  = 5'd13,
                     S_META_TEMPO = 5'd14,
                     S_SYX_LEN    = 5'd15,
                     S_SYX_BODY   = 5'd16,
                     S_EMIT       = 5'd17,
                     S_NEXT_CHECK = 5'd18,
                     S_NEXT_DELTA = 5'd19,
                     S_FIN        = 5'd20,
                     S_ERR        = 5'd21;

    reg [4:0]  St;
    reg        ErrR;

    // ---------------- 轨道表与状态 ----------------
    (* ram_style = "registers" *) reg [15:0] T_Addr [0:31];
    (* ram_style = "registers" *) reg [15:0] T_Len  [0:31];
    (* ram_style = "registers" *) reg [15:0] T_Ptr  [0:31];
    (* ram_style = "registers" *) reg [31:0] T_Tick [0:31];
    (* ram_style = "registers" *) reg [7:0]  T_Stat [0:31];
    (* ram_style = "registers" *) reg        T_Done [0:31];

    reg [4:0]  Sel;
    reg [4:0]  R_InitIdx;
    reg [4:0]  R_PickIdx;
    reg [4:0]  R_BestIdx;
    reg [31:0] R_BestTick;
    reg        R_Found;
    reg        R_NextEv;   // 0 = 读首 delta，1 = 解事件

    // ---------------- 字节预取队列 ----------------
    reg [7:0]  Buf [0:7];
    reg [2:0]  BWr;
    reg [2:0]  BRd;
    reg [3:0]  BCnt;
    reg [15:0] ReadPtr;
    reg [15:0] TrackEnd;
    reg        PipeValid;
    reg        StreamEn;

    wire        W_Have  = (BCnt != 4'd0);
    wire [7:0]  W_Top   = Buf[BRd];
    wire        W_Push  = PipeValid & (BCnt != 4'd8);
    wire        W_Space = W_Push ? (BCnt <= 4'd6) : (BCnt <= 4'd7);
    wire        W_Issue = StreamEn & (ReadPtr < TrackEnd) & W_Space;

    // ---------------- 事件解码现场 ----------------
    reg [3:0]  R_Status;
    reg [6:0]  R_D0;
    reg [1:0]  R_DataLeft;
    reg [7:0]  R_MetaType;
    reg [27:0] R_Skip;
    reg [15:0] R_Tempo;
    reg [1:0]  R_TempoCnt;
    reg [20:0] R_Vlv;
    reg [1:0]  R_Vshift;
    reg        R_IsEot;

    assign O_Addr = ReadPtr;
    assign O_Busy = (St != S_IDLE) && (St != S_FIN) && (St != S_ERR);
    assign O_Done = (St == S_FIN);
    assign O_Err  = ErrR;

    // 需要从队列取字节的状态
    wire W_ByteState = (St == S_INIT_DELTA) || (St == S_NEXT_DELTA) ||
                       (St == S_EV_STATUS)  || (St == S_EV_D0)      || (St == S_EV_DATA) ||
                       (St == S_META_TYPE)  || (St == S_META_LEN)   || (St == S_META_BODY) ||
                       (St == S_META_TEMPO) || (St == S_SYX_LEN)    || (St == S_SYX_BODY);
    wire W_Pop = W_ByteState & W_Have;

    // VLV 当前字节拼出的值
    wire [27:0] W_VlvNew  = {R_Vlv[20:0], W_Top[6:0]};
    // 当前字节是数据字节时，本事件的 note-on/off 类型
    wire [2:0]  W_TypeNow = (R_Status == 4'h9) ? ((W_Top[6:0] == 7'd0) ? 3'd1 : 3'd2) :
                            (R_Status == 4'h8) ? 3'd1 : 3'd0;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            St         <= S_IDLE;
            ErrR       <= 1'b0;
            O_ErrCode  <= 3'd0;
            O_EvValid  <= 1'b0;
            O_EvTick   <= 32'd0;
            O_EvNote   <= 7'd0;
            O_EvVel    <= 7'd0;
            O_EvType   <= 3'd0;
            O_EvTempo  <= 24'd0;
            Sel        <= 5'd0;
            R_InitIdx  <= 5'd0;
            R_PickIdx  <= 5'd0;
            R_BestIdx  <= 5'd0;
            R_BestTick <= 32'd0;
            R_Found    <= 1'b0;
            R_NextEv   <= 1'b1;
            BWr        <= 3'd0;
            BRd        <= 3'd0;
            BCnt       <= 4'd0;
            ReadPtr    <= 16'd0;
            TrackEnd   <= 16'd0;
            PipeValid  <= 1'b0;
            StreamEn   <= 1'b0;
            R_Status   <= 4'd0;
            R_D0       <= 7'd0;
            R_DataLeft <= 2'd0;
            R_MetaType <= 8'd0;
            R_Skip     <= 28'd0;
            R_Tempo    <= 16'd0;
            R_TempoCnt <= 2'd0;
            R_Vlv      <= 21'd0;
            R_Vshift   <= 2'd0;
            R_IsEot    <= 1'b0;
        end else begin
            // 轨道表写入
            if (I_TblWrEn) begin
                T_Addr[I_TblIdx] <= I_TblAddr;
                T_Len[I_TblIdx]  <= I_TblLen;
            end

            // ---------------- 预取队列与指针 ----------------
            if (W_Push) begin
                Buf[BWr] <= I_Data;
                BWr      <= BWr + 3'd1;
            end
            if (W_Pop) begin
                BRd <= BRd + 3'd1;
                T_Ptr[Sel] <= T_Ptr[Sel] + 16'd1;
            end
            case ({W_Push, W_Pop})
                2'b10:   BCnt <= BCnt + 4'd1;
                2'b01:   BCnt <= BCnt - 4'd1;
                default: BCnt <= BCnt;
            endcase
            PipeValid <= W_Issue;
            if (W_Issue) begin
                ReadPtr <= ReadPtr + 16'd1;
            end

            // ---------------- 主状态机 ----------------
            case (St)
                S_IDLE: begin
                    R_InitIdx  <= 5'd0;
                            O_ErrCode  <= 3'd0;
                    O_EvValid  <= 1'b0;
                    ErrR       <= 1'b0;
                    BCnt       <= 4'd0;
                    BWr        <= 3'd0;
                    BRd        <= 3'd0;
                    PipeValid  <= 1'b0;
                    StreamEn   <= 1'b0;
                    if (I_Start) begin
                        St <= S_INIT0;
                    end
                end

                // 逐轨装首 delta
                S_INIT0: begin
                    if (R_InitIdx >= I_TrackNum) begin
                        St <= S_PICK0;
                    end else if (T_Len[R_InitIdx] == 16'd0) begin
                        T_Done[R_InitIdx] <= 1'b1;
                        R_InitIdx <= R_InitIdx + 5'd1;
                        St <= S_INIT0;
                    end else begin
                        Sel          <= R_InitIdx;
                        T_Ptr[R_InitIdx]  <= T_Addr[R_InitIdx];
                        T_Tick[R_InitIdx] <= 32'd0;
                        T_Stat[R_InitIdx] <= 8'd0;
                        T_Done[R_InitIdx] <= 1'b0;
                        TrackEnd     <= T_Addr[R_InitIdx] + T_Len[R_InitIdx];
                        R_NextEv     <= 1'b0;
                        St           <= S_INIT_SETUP;
                    end
                end

                S_INIT_SETUP: begin
                    ReadPtr   <= T_Ptr[Sel];
                    TrackEnd  <= T_Addr[Sel] + T_Len[Sel];
                    BCnt      <= 4'd0;
                    BWr       <= 3'd0;
                    BRd       <= 3'd0;
                    PipeValid <= 1'b0;
                    StreamEn  <= 1'b0;
                    R_Vlv     <= 21'd0;
                    R_Vshift  <= 2'd0;
                    St        <= S_WAIT_STREAM;
                end

                S_WAIT_STREAM: begin
                    StreamEn <= 1'b1;
                    St       <= R_NextEv ? S_EV_STATUS : S_INIT_DELTA;
                end

                S_INIT_DELTA: begin
                    if (W_Have) begin
                        if (W_Top[7]) begin
                            if (R_Vshift == 2'd3) begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd4; St <= S_ERR;
                            end else begin
                                R_Vlv    <= W_VlvNew[20:0];
                                R_Vshift <= R_Vshift + 2'd1;
                                St       <= S_INIT_DELTA;
                            end
                        end else begin
                            T_Tick[Sel] <= {4'd0, W_VlvNew};
                            if ((T_Ptr[Sel] + 16'd1) >= TrackEnd) begin
                                T_Done[Sel] <= 1'b1;
                            end
                            R_InitIdx <= R_InitIdx + 5'd1;
                            St <= S_INIT0;
                        end
                    end
                end

                S_PICK0: begin
                    R_PickIdx  <= 5'd0;
                    R_Found    <= 1'b0;
                    R_BestIdx  <= 5'd0;
                    R_BestTick <= 32'hFFFFFFFF;
                    St         <= S_PICK_LOOP;
                end

                S_PICK_LOOP: begin
                    if (R_PickIdx >= I_TrackNum) begin
                        if (R_Found) begin
                            Sel <= R_BestIdx;
                            St  <= S_PICK_GO;
                        end else begin
                            St <= S_FIN;
                        end
                    end else begin
                        if (!T_Done[R_PickIdx] &&
                            (!R_Found || (T_Tick[R_PickIdx] < R_BestTick))) begin
                            R_BestTick <= T_Tick[R_PickIdx];
                            R_BestIdx  <= R_PickIdx;
                            R_Found    <= 1'b1;
                        end
                        R_PickIdx <= R_PickIdx + 5'd1;
                        St        <= S_PICK_LOOP;
                    end
                end

                S_PICK_GO: begin
                    ReadPtr   <= T_Ptr[Sel];
                    TrackEnd  <= T_Addr[Sel] + T_Len[Sel];
                    BCnt      <= 4'd0;
                    BWr       <= 3'd0;
                    BRd       <= 3'd0;
                    PipeValid <= 1'b0;
                    StreamEn  <= 1'b0;
                    R_NextEv  <= 1'b1;
                    St        <= S_WAIT_STREAM;
                end

                // ---------------- 事件解码 ----------------
                S_EV_STATUS: begin
                    if (W_Have) begin
                        if (W_Top[7]) begin
                            if (W_Top == 8'hF0 || W_Top == 8'hF7) begin
                                T_Stat[Sel] <= 8'd0;
                                R_Vlv     <= 21'd0;
                                R_Vshift  <= 2'd0;
                                St        <= S_SYX_LEN;
                            end else if (W_Top == 8'hFF) begin
                                T_Stat[Sel] <= 8'd0;
                                St <= S_META_TYPE;
                            end else if (W_Top < 8'hF0) begin
                                R_Status    <= W_Top[7:4];
                                T_Stat[Sel] <= W_Top;
                                R_D0        <= 7'd0;
                                R_DataLeft  <= ((W_Top[7:4] == 4'hC) || (W_Top[7:4] == 4'hD)) ? 2'd1 : 2'd2;
                                St          <= S_EV_D0;
                            end else begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd3; St <= S_ERR;
                            end
                        end else begin
                            // running status
                            if (T_Stat[Sel] == 8'd0) begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd3; St <= S_ERR;
                            end else begin
                                R_Status <= T_Stat[Sel][7:4];
                                R_D0     <= W_Top[6:0];
                                if ((T_Stat[Sel][7:4] == 4'hC) || (T_Stat[Sel][7:4] == 4'hD)) begin
                                    O_EvValid <= 1'b1;
                                    O_EvTick  <= T_Tick[Sel];
                                    O_EvNote  <= 7'd0;
                                    O_EvVel   <= 7'd0;
                                    O_EvType  <= 3'd0;
                                    O_EvTempo <= 24'd0;
                                    St        <= S_EMIT;
                                end else begin
                                    R_DataLeft <= 2'd1;
                                    St <= S_EV_DATA;
                                end
                            end
                        end
                    end
                end

                S_EV_D0: begin
                    if (W_Have) begin
                        R_D0       <= W_Top[6:0];
                        R_DataLeft <= R_DataLeft - 2'd1;
                        if (R_DataLeft == 2'd1) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= 7'd0;
                            O_EvVel   <= 7'd0;
                            O_EvType  <= 3'd0;
                            O_EvTempo <= 24'd0;
                            St        <= S_EMIT;
                        end else begin
                            St <= S_EV_DATA;
                        end
                    end
                end

                S_EV_DATA: begin
                    if (W_Have) begin
                        R_DataLeft <= R_DataLeft - 2'd1;
                        if (R_DataLeft == 2'd1) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= R_D0;
                            O_EvVel   <= W_Top[6:0];
                            O_EvType  <= W_TypeNow;
                            O_EvTempo <= 24'd0;
                            St        <= S_EMIT;
                        end
                    end
                end

                //---------------元事件----------------
                
                S_META_TYPE: begin
                    if (W_Have) begin
                        R_MetaType <= W_Top;
                        R_Vlv      <= 21'd0;
                        R_Vshift   <= 2'd0;
                        St         <= S_META_LEN;
                    end
                end

                S_META_LEN: begin
                    if (W_Have) begin
                        if (W_Top[7]) begin
                            if (R_Vshift == 2'd3) begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd4; St <= S_ERR;
                            end else begin
                                R_Vlv    <= W_VlvNew[20:0];
                                R_Vshift <= R_Vshift + 2'd1;
                                St       <= S_META_LEN;
                            end
                        end else if (R_MetaType == 8'h2F) begin
                            if (W_VlvNew != 28'd0) begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd3; St <= S_ERR;
                            end else begin
                                R_IsEot   <= 1'b1;
                                O_EvValid <= 1'b1;
                                O_EvTick  <= T_Tick[Sel];
                                O_EvNote  <= 7'd0;
                                O_EvVel   <= 7'd0;
                                O_EvType  <= 3'd4;
                                O_EvTempo <= 24'd0;
                                St        <= S_EMIT;
                            end
                        end else if (W_VlvNew > 28'd65535) begin
                            ErrR <= 1'b1; O_ErrCode <= 3'd2; St <= S_ERR;
                        end else if ((R_MetaType == 8'h51) && (W_VlvNew == 28'd3)) begin
                            R_Tempo    <= 16'd0;
                            R_TempoCnt <= 2'd3;
                            St         <= S_META_TEMPO;
                        end else if (W_VlvNew == 28'd0) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= 7'd0;
                            O_EvVel   <= 7'd0;
                            O_EvType  <= 3'd0;
                            O_EvTempo <= 24'd0;
                            St        <= S_EMIT;
                        end else begin
                            R_Skip <= W_VlvNew;
                            St     <= S_META_BODY;
                        end
                    end
                end

                S_META_BODY: begin
                    if (W_Have) begin
                        R_Skip <= R_Skip - 28'd1;
                        if (R_Skip == 28'd1) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= 7'd0;
                            O_EvVel   <= 7'd0;
                            O_EvType  <= 3'd0;
                            O_EvTempo <= 24'd0;
                            St        <= S_EMIT;
                        end
                    end
                end

                S_META_TEMPO: begin
                    if (W_Have) begin
                        R_Tempo    <= {R_Tempo[7:0], W_Top};
                        R_TempoCnt <= R_TempoCnt - 2'd1;
                        if (R_TempoCnt == 2'd1) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= 7'd0;
                            O_EvVel   <= 7'd0;
                            O_EvType  <= 3'd3;
                            O_EvTempo <= {R_Tempo, W_Top};
                            St        <= S_EMIT;
                        end
                    end
                end
                
                //---------------sysex事件----------------
                
                S_SYX_LEN: begin
                    if (W_Have) begin
                        if (W_Top[7]) begin
                            if (R_Vshift == 2'd3) begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd4; St <= S_ERR;
                            end else begin
                                R_Vlv    <= W_VlvNew[20:0];
                                R_Vshift <= R_Vshift + 2'd1;
                                St       <= S_SYX_LEN;
                            end
                        end else if (W_VlvNew > 28'd65535) begin
                            ErrR <= 1'b1; O_ErrCode <= 3'd2; St <= S_ERR;
                        end else if (W_VlvNew == 28'd0) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= 7'd0;
                            O_EvVel   <= 7'd0;
                            O_EvType  <= 3'd0;
                            O_EvTempo <= 24'd0;
                            St        <= S_EMIT;
                        end else begin
                            R_Skip <= W_VlvNew;
                            St     <= S_SYX_BODY;
                        end
                    end
                end

                S_SYX_BODY: begin
                    if (W_Have) begin
                        R_Skip <= R_Skip - 28'd1;
                        if (R_Skip == 28'd1) begin
                            O_EvValid <= 1'b1;
                            O_EvTick  <= T_Tick[Sel];
                            O_EvNote  <= 7'd0;
                            O_EvVel   <= 7'd0;
                            O_EvType  <= 3'd0;
                            O_EvTempo <= 24'd0;
                            St        <= S_EMIT;
                        end
                    end
                end

                S_EMIT: begin
                    if (I_EvAck) begin
                        O_EvValid  <= 1'b0;
                        if (R_IsEot) begin
                            T_Done[Sel] <= 1'b1;
                            R_IsEot     <= 1'b0;
                            St <= S_PICK0;
                        end else begin
                            St <= S_NEXT_CHECK;
                        end
                    end else begin
                        O_EvValid <= 1'b1;
                    end
                end

                S_NEXT_CHECK: begin
                    if (T_Ptr[Sel] >= TrackEnd) begin
                        T_Done[Sel] <= 1'b1;
                        St <= S_PICK0;
                    end else begin
                        R_Vlv    <= 21'd0;
                        R_Vshift <= 2'd0;
                        St       <= S_NEXT_DELTA;
                    end
                end

                S_NEXT_DELTA: begin
                    if (W_Have) begin
                        if (W_Top[7]) begin
                            if (R_Vshift == 2'd3) begin
                                ErrR <= 1'b1; O_ErrCode <= 3'd4; St <= S_ERR;
                            end else begin
                                R_Vlv    <= W_VlvNew[20:0];
                                R_Vshift <= R_Vshift + 2'd1;
                                St       <= S_NEXT_DELTA;
                            end
                        end else begin
                            T_Tick[Sel] <= T_Tick[Sel] + {4'd0, W_VlvNew};
                            St <= S_PICK0;
                        end
                    end
                end

                S_FIN: begin
                    St <= S_FIN;
                end

                S_ERR: begin
                    St <= S_ERR;
                end

                default: St <= S_IDLE;
            endcase

            // 事件字节越过轨道末尾：不再有可取字节，报读越界
            if (W_ByteState && (BCnt == 4'd0) && !PipeValid &&
                (ReadPtr >= TrackEnd)) begin
                ErrR <= 1'b1; O_ErrCode <= 3'd2; St <= S_ERR;
            end
        end
    end

endmodule
