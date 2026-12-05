// SHYqwq 26.12.05
// Module Name: Smf_prescan
//
// 预扫描总控：重新走一遍 MTrk 头建 32 路轨道表，驱动 Smf_scan 逐事件归并，
// 用 Tick_ms 把 tick 折成毫秒，按 32 bit 事件表写入 Event_ram，表尾补 type=2 结束记录。
// 错误码：1 轨道表非法、2 事件表满、3 毫秒间隔超过 65535、4 读越界、
//         5 非法字节流、6 VLV 超过 4 字节、7 参数非法。
//

module Smf_prescan (
    input         I_Clk,
    input         I_Rst,        // 同步复位，高有效
    input         I_Start,      // 加载完成后置高
    input  [7:0]  I_TrackNum,
    input  [15:0] I_Division,
    output [15:0] O_FileAddr,   // File_ram 读地址
    input  [7:0]  I_FileData,   // File_ram 读数据，落后地址 1 拍
    output        O_EvWr,       // Event_ram 写使能
    output [13:0] O_EvAddr,
    output [31:0] O_EvData,
    output        O_Busy,
    output        O_Done,
    output        O_Err,
    output [2:0]  O_ErrCode,
    output [14:0] O_Count
);

    localparam [3:0] S_IDLE      = 4'd0,
                     S_HDR_INIT  = 4'd1,
                     S_HDR_RD0   = 4'd2,
                     S_HDR_RD1   = 4'd3,
                     S_HDR_CHK   = 4'd4,
                     S_TBLWR     = 4'd5,
                     S_SCAN_GO   = 4'd6,
                     S_SCAN_WAIT = 4'd7,
                     S_EV_LATCH  = 4'd8,
                     S_TM_WAIT   = 4'd9,
                     S_WRITE     = 4'd10,
                     S_ACK       = 4'd11,
                     S_END_WRITE = 4'd12,
                     S_FIN       = 4'd13,
                     S_ERR       = 4'd14;

    reg [3:0]  St;
    reg        PhaseHdr;
    reg        ErrR;
    reg [2:0]  ErrCode;
    reg [14:0] Count;
    reg [31:0] LastMs;

    // ---------------- 轨道表扫描 ----------------
    reg [15:0] HdrAddr;
    reg [3:0]  HIdx;
    reg [7:0]  TIdx;
    reg [7:0]  H [0:7];
    reg [15:0] TblAddr;
    reg [15:0] TblLen;

    wire [31:0] W_Len = {H[4], H[5], H[6], H[7]};
    // ---------------- 扫描器 ----------------
    wire        ScanStart;
    wire        ScanAck;
    wire [15:0] ScanAddr;
    wire        EvValid;
    wire [31:0] EvTick;
    wire [6:0]  EvNote;
    wire [6:0]  EvVel;
    wire [2:0]  EvType;
    wire [23:0] EvTempo;
    wire        ScanDone;
    wire        ScanErr;
    wire [2:0]  ScanErrCode;

    reg [31:0] EvTickL;
    reg [31:0] LastTick;
    reg [31:0] R_Delta;
    reg [6:0]  EvNoteL;
    reg [6:0]  EvVelL;
    reg [2:0]  EvTypeL;
    reg [23:0] EvTempoL;
    reg [31:0] MsL;

    // ---------------- 时间折算 ----------------
    wire        TmStart;
    wire        TmDone;
    wire [31:0] TmMs;
    wire        TmErr;

    wire W_NoteEv  = (EvTypeL == 3'd1) || (EvTypeL == 3'd2);
    wire [31:0] W_DeltaMs = MsL - LastMs;
    wire W_DeltaOk = (W_DeltaMs <= 32'd65535);
    wire W_NoteWr  = (St == S_WRITE) && W_NoteEv && W_DeltaOk && (Count != 15'd16383);
    wire W_EndWr   = (St == S_END_WRITE);
    wire [1:0] W_TableType = (EvTypeL == 3'd2) ? 2'd1 : 2'd0;

    assign O_FileAddr = PhaseHdr ? HdrAddr : ScanAddr;
    assign O_EvWr     = W_NoteWr | W_EndWr;
    assign O_EvAddr   = Count[13:0];
    assign O_EvData   = W_EndWr ? 32'h0000_0002 :
                        {W_DeltaMs[15:0], EvNoteL, EvVelL, W_TableType};
    assign O_Busy     = (St != S_IDLE) && (St != S_FIN) && (St != S_ERR);
    assign O_Done     = (St == S_FIN);
    assign O_Err      = ErrR;
    assign O_ErrCode  = ErrCode;
    assign O_Count    = Count;

    assign ScanStart  = (St == S_SCAN_GO);
    assign ScanAck    = (St == S_ACK);
    assign TmStart    = (St == S_EV_LATCH) && ((EvTypeL == 3'd3) || (R_Delta != 32'd0));

    Smf_scan u_scan (
        .I_Clk      (I_Clk),
        .I_Rst      (I_Rst),
        .I_Start    (ScanStart),
        .I_TrackNum (I_TrackNum),
        .I_TblWrEn  (St == S_TBLWR),
        .I_TblIdx   (TIdx[4:0]),
        .I_TblAddr  (TblAddr),
        .I_TblLen   (TblLen),
        .O_Addr     (ScanAddr),
        .I_Data     (I_FileData),
        .O_EvValid  (EvValid),
        .O_EvTick   (EvTick),
        .O_EvNote   (EvNote),
        .O_EvVel    (EvVel),
        .O_EvType   (EvType),
        .O_EvTempo  (EvTempo),
        .I_EvAck    (ScanAck),
        .O_Busy     (),
        .O_Done     (ScanDone),
        .O_Err      (ScanErr),
        .O_ErrCode  (ScanErrCode)
    );

    Tick_ms u_tick_ms (
        .I_Clk       (I_Clk),
        .I_Rst       (I_Rst),
        .I_Start     (TmStart),
        .I_DeltaTicks(R_Delta[27:0]),
        .I_Division  (I_Division),
        .I_TempoSet  (EvTypeL == 3'd3),
        .I_Tempo     (EvTempoL),
        .O_Busy      (),
        .O_Done      (TmDone),
        .O_Ms        (TmMs),
        .O_Err       (TmErr)
    );

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            St         <= S_IDLE;
            PhaseHdr   <= 1'b1;
            ErrR       <= 1'b0;
            ErrCode    <= 3'd0;
            Count      <= 15'd0;
            LastMs     <= 32'd0;
            HdrAddr    <= 16'd0;
            HIdx       <= 4'd0;
            TIdx       <= 8'd0;
            TblAddr    <= 16'd0;
            TblLen     <= 16'd0;
            EvTickL    <= 32'd0;
            LastTick   <= 32'd0;
            R_Delta    <= 32'd0;
            EvNoteL    <= 7'd0;
            EvVelL     <= 7'd0;
            EvTypeL    <= 3'd0;
            EvTempoL   <= 24'd0;
            MsL        <= 32'd0;
        end else begin
            case (St)
                S_IDLE: begin
                    Count    <= 15'd0;
                    LastMs   <= 32'd0;
                    ErrR     <= 1'b0;
                    ErrCode  <= 3'd0;
                    TIdx     <= 8'd0;
                    HIdx     <= 4'd0;
                    PhaseHdr <= 1'b1;
                    if (I_Start) begin
                        if ((I_Division == 16'd0) || (I_TrackNum == 8'd0)) begin
                            ErrR <= 1'b1; ErrCode <= 3'd7; St <= S_ERR;
                        end else begin
                            HdrAddr <= 16'd14;
                            St      <= S_HDR_INIT;
                        end
                    end
                end

                S_HDR_INIT: begin
                    HIdx  <= 4'd0;
                    St    <= S_HDR_RD0;
                end

                S_HDR_RD0: begin
                    St <= S_HDR_RD1;
                end

                S_HDR_RD1: begin
                    H[HIdx] <= I_FileData;
                    HdrAddr <= HdrAddr + 16'd1;
                    HIdx    <= HIdx + 4'd1;
                    if (HIdx == 4'd7) begin
                        St <= S_HDR_CHK;
                    end else begin
                        St <= S_HDR_RD0;
                    end
                end

                S_HDR_CHK: begin
                    if ({H[0], H[1], H[2], H[3]} != 32'h4D54726B) begin
                        ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                    end else if (W_Len > 32'd65535) begin
                        ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                    end else if ({1'b0, HdrAddr} + {1'b0, W_Len[15:0]} > 17'd65536) begin
                        ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                    end else begin
                        TblAddr <= HdrAddr;
                        TblLen  <= W_Len[15:0];
                        St      <= S_TBLWR;
                    end
                end

                S_TBLWR: begin
                    TIdx    <= TIdx + 8'd1;
                    HdrAddr <= HdrAddr + W_Len[15:0];
                    HIdx    <= 4'd0;
                    if ((TIdx + 8'd1) >= I_TrackNum) begin
                        PhaseHdr <= 1'b0;
                        St       <= S_SCAN_GO;
                    end else begin
                        St <= S_HDR_RD0;
                    end
                end

                S_SCAN_GO: begin
                    St <= S_SCAN_WAIT;
                end

                S_SCAN_WAIT: begin
                    if (ScanErr) begin
                        ErrR <= 1'b1;
                        case (ScanErrCode)
                            3'd1:    ErrCode <= 3'd7;
                            3'd2:    ErrCode <= 3'd4;
                            3'd3:    ErrCode <= 3'd5;
                            3'd4:    ErrCode <= 3'd6;
                            default: ErrCode <= 3'd7;
                        endcase
                        St <= S_ERR;
                    end else if (EvValid) begin
                        EvTickL  <= EvTick;
                        R_Delta  <= EvTick - LastTick;
                        LastTick <= EvTick;
                        EvNoteL  <= EvNote;
                        EvVelL   <= EvVel;
                        EvTypeL  <= EvType;
                        EvTempoL <= EvTempo;
                        St       <= S_EV_LATCH;
                    end else if (ScanDone) begin
                        St <= S_END_WRITE;
                    end
                end

                S_EV_LATCH: begin
                    if ((EvTypeL != 3'd3) && (R_Delta == 32'd0)) begin
                        MsL <= TmMs;
                        St  <= S_WRITE;
                    end else begin
                        St <= S_TM_WAIT;
                    end
                end

                S_TM_WAIT: begin
                    if (TmErr) begin
                        ErrR <= 1'b1; ErrCode <= 3'd7; St <= S_ERR;
                    end else if (TmDone) begin
                        MsL <= TmMs;
                        St  <= S_WRITE;
                    end
                end

                S_WRITE: begin
                    if (W_NoteEv) begin
                        if (!W_DeltaOk) begin
                            ErrR <= 1'b1; ErrCode <= 3'd3; St <= S_ERR;
                        end else if (Count == 15'd16383) begin
                            ErrR <= 1'b1; ErrCode <= 3'd2; St <= S_ERR;
                        end else begin
                            Count  <= Count + 15'd1;
                            LastMs <= MsL;
                            St     <= S_ACK;
                        end
                    end else begin
                        St <= S_ACK;
                    end
                end

                S_ACK: begin
                    St <= S_SCAN_WAIT;
                end

                S_END_WRITE: begin
                    Count <= Count + 15'd1;
                    St    <= S_FIN;
                end

                S_FIN: begin
                    St <= S_FIN;
                end

                S_ERR: begin
                    St <= S_ERR;
                end

                default: St <= S_IDLE;
            endcase
        end
    end

endmodule
