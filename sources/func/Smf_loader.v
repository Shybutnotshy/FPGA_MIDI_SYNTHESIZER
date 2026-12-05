// SHYqwq 26.12.05
// Module Name: Smf_loader
//
// UART 字节流 -> File_ram，同时按 MThd / MTrk 结构算出文件总长。
// 状态：IDLE -> MTHD(14) -> MTRK(8) -> DATA(len) -> ... -> FIN
// O_Len 是实际收下的字节数，O_Exp 是 14 + Σ(8 + len) 的期望值，两者相等才算 DONE。
// 错误码：1 MThd/format/division 不对、2 chunk 不是 MTrk、3 超过 64 KiB、
//         4 1 s 没有新字节、5 ntrks 为 0 或 >32。
//
// Re: 26.12.05 下板暴露：超时从"进入 mode3"就开始计 1 s，PC 端还没开始发就报错误码 4，
// 且 S_ERR 是锁死的，只能拨模式或按复位才能重来。改成**收到第一个字节之后**才计超时
// （C_TIMEOUT_MS 只约束字节间隔）：mode3 可以一直等文件开头，字节流断 1 s 仍报错误码 4。
//

module Smf_loader #(
    parameter [15:0] C_TIMEOUT_MS = 16'd1000
)(
    input         I_Clk,
    input         I_Rst,        // 同步复位，高有效
    input         I_Start,      // 进入文件模式后置高
    input         I_ByteValid,  // UART 收到一个字节
    input  [7:0]  I_Byte,
    output        O_ByteAck,    // 取走该字节，单周期
    input         I_TickEn,     // 1 ms 使能
    output [15:0] O_Len,        // 已收字节数
    output [15:0] O_Exp,        // 期望总长
    output [7:0]  O_TrackCount, // MThd 里的 ntrks
    output [15:0] O_Division,   // MThd 里的 division
    output        O_Busy,
    output        O_Done,
    output        O_Err,
    output [2:0]  O_ErrCode,
    output        O_RamWr,
    output [15:0] O_RamAddr,
    output [7:0]  O_RamData
);

    localparam [2:0] S_IDLE  = 3'd0,
                     S_MTHD  = 3'd1,
                     S_MTRK  = 3'd2,
                     S_DATA  = 3'd3,
                     S_FIN   = 3'd4,
                     S_ERR   = 3'd5;

    reg [2:0]  St;
    reg [16:0] WrAddr;
    reg [16:0] ExpLen;
    reg [7:0]  HdrIdx;
    reg [7:0]  TrkIdx;
    reg [7:0]  TrackCount;
    reg [15:0] Division;
    reg [16:0] SkipCnt;
    reg [15:0] TimeOutCnt;
    reg        ErrR;
    reg [2:0]  ErrCode;
    reg [7:0]  Hdr [0:13];

    wire        W_Run    = (St == S_MTHD) || (St == S_MTRK) || (St == S_DATA);
    wire        W_Take   = I_ByteValid & W_Run;
    wire [31:0] W_NewLen = {Hdr[4], Hdr[5], Hdr[6], I_Byte};
    wire [16:0] W_NewEnd = WrAddr + 17'd1 + {1'b0, W_NewLen[15:0]};
    wire [16:0] W_NewExp = ExpLen + 17'd8 + {1'b0, W_NewLen[15:0]};

    // 超时只在收到第一个字节之后才计：等文件开头不设上限，1 s 只约束字节间隔
    wire        W_TimeoutTick = I_TickEn & (WrAddr != 17'd0);

    assign O_ByteAck    = W_Take;
    assign O_Len        = WrAddr[15:0];
    assign O_Exp        = ExpLen[15:0];
    assign O_TrackCount = TrackCount;
    assign O_Division   = Division;
    assign O_Busy       = W_Run;
    assign O_Done       = (St == S_FIN);
    assign O_Err        = ErrR;
    assign O_ErrCode    = ErrCode;
    assign O_RamWr      = W_Take;
    assign O_RamAddr    = WrAddr[15:0];
    assign O_RamData    = I_Byte;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            St         <= S_IDLE;
            WrAddr     <= 17'd0;
            ExpLen     <= 17'd0;
            HdrIdx     <= 8'd0;
            TrkIdx     <= 8'd0;
            TrackCount <= 8'd0;
            Division   <= 16'd0;
            SkipCnt    <= 17'd0;
            TimeOutCnt <= 16'd0;
            ErrR       <= 1'b0;
            ErrCode    <= 3'd0;
        end else begin
            case (St)
                S_IDLE: begin
                    WrAddr     <= 17'd0;
                    ExpLen     <= 17'd0;
                    HdrIdx     <= 8'd0;
                    TrkIdx     <= 8'd0;
                    SkipCnt    <= 17'd0;
                    TimeOutCnt <= 16'd0;
                    ErrR       <= 1'b0;
                    ErrCode    <= 3'd0;
                    if (I_Start) begin
                        St <= S_MTHD;
                    end
                end

                S_MTHD: begin
                    if (W_Take) begin
                        Hdr[HdrIdx] <= I_Byte;
                        WrAddr      <= WrAddr + 17'd1;
                        HdrIdx      <= HdrIdx + 8'd1;
                        TimeOutCnt  <= 16'd0;
                        if (HdrIdx == 8'd3) begin
                            if ({Hdr[0], Hdr[1], Hdr[2], I_Byte} != 32'h4D546864) begin
                                ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                            end
                        end else if (HdrIdx == 8'd7) begin
                            if ({Hdr[4], Hdr[5], Hdr[6], I_Byte} != 32'h00000006) begin
                                ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                            end
                        end else if (HdrIdx == 8'd9) begin
                            if ({Hdr[8], I_Byte} > 16'd1) begin
                                ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                            end
                        end else if (HdrIdx == 8'd11) begin
                            if ({Hdr[10], I_Byte} == 16'd0) begin
                                ErrR <= 1'b1; ErrCode <= 3'd5; St <= S_ERR;
                            end else if ({Hdr[10], I_Byte} > 16'd32) begin
                                ErrR <= 1'b1; ErrCode <= 3'd5; St <= S_ERR;
                            end
                        end else if (HdrIdx == 8'd13) begin
                            if ({Hdr[12], I_Byte} == 16'd0) begin
                                ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                            end else if (Hdr[12][7]) begin
                                ErrR <= 1'b1; ErrCode <= 3'd1; St <= S_ERR;
                            end else begin
                                TrackCount <= {Hdr[10], Hdr[11]};
                                Division   <= {Hdr[12], I_Byte};
                                ExpLen     <= 17'd14;
                                HdrIdx     <= 8'd0;
                                TrkIdx     <= 8'd0;
                                St         <= S_MTRK;
                            end
                        end
                    end else if (W_TimeoutTick) begin
                        if (TimeOutCnt >= (C_TIMEOUT_MS - 16'd1)) begin
                            ErrR <= 1'b1; ErrCode <= 3'd4; St <= S_ERR;
                        end else begin
                            TimeOutCnt <= TimeOutCnt + 16'd1;
                        end
                    end
                end

                S_MTRK: begin
                    if (W_Take) begin
                        Hdr[HdrIdx] <= I_Byte;
                        WrAddr      <= WrAddr + 17'd1;
                        HdrIdx      <= HdrIdx + 8'd1;
                        TimeOutCnt  <= 16'd0;
                        if (HdrIdx == 8'd3) begin
                            if ({Hdr[0], Hdr[1], Hdr[2], I_Byte} != 32'h4D54726B) begin
                                ErrR <= 1'b1; ErrCode <= 3'd2; St <= S_ERR;
                            end
                        end else if (HdrIdx == 8'd7) begin
                            HdrIdx <= 8'd0;
                            if (W_NewLen > 32'd65535) begin
                                ErrR <= 1'b1; ErrCode <= 3'd3; St <= S_ERR;
                            end else if (W_NewEnd > 17'd65536) begin
                                ErrR <= 1'b1; ErrCode <= 3'd3; St <= S_ERR;
                            end else if (W_NewLen == 32'd0) begin
                                ExpLen <= W_NewExp;
                                TrkIdx <= TrkIdx + 8'd1;
                                if ((TrkIdx + 8'd1) == TrackCount) begin
                                    if ((WrAddr + 17'd1) != W_NewExp) begin
                                        ErrR <= 1'b1; ErrCode <= 3'd2; St <= S_ERR;
                                    end else begin
                                        St <= S_FIN;
                                    end
                                end
                            end else begin
                                ExpLen  <= W_NewExp;
                                SkipCnt <= {1'b0, W_NewLen[15:0]};
                                St      <= S_DATA;
                            end
                        end
                    end else if (W_TimeoutTick) begin
                        if (TimeOutCnt >= (C_TIMEOUT_MS - 16'd1)) begin
                            ErrR <= 1'b1; ErrCode <= 3'd4; St <= S_ERR;
                        end else begin
                            TimeOutCnt <= TimeOutCnt + 16'd1;
                        end
                    end
                end

                S_DATA: begin
                    if (W_Take) begin
                        WrAddr     <= WrAddr + 17'd1;
                        SkipCnt    <= SkipCnt - 17'd1;
                        TimeOutCnt <= 16'd0;
                        if (SkipCnt == 17'd1) begin
                            TrkIdx <= TrkIdx + 8'd1;
                            if ((TrkIdx + 8'd1) == TrackCount) begin
                                if ((WrAddr + 17'd1) != ExpLen) begin
                                    ErrR <= 1'b1; ErrCode <= 3'd2; St <= S_ERR;
                                end else begin
                                    St <= S_FIN;
                                end
                            end else begin
                                St <= S_MTRK;
                            end
                        end
                    end else if (W_TimeoutTick) begin
                        if (TimeOutCnt >= (C_TIMEOUT_MS - 16'd1)) begin
                            ErrR <= 1'b1; ErrCode <= 3'd4; St <= S_ERR;
                        end else begin
                            TimeOutCnt <= TimeOutCnt + 16'd1;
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
        end
    end

endmodule
