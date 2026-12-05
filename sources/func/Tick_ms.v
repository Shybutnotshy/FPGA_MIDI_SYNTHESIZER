// SHYqwq 26.12.05
// Module Name: Tick_ms
//
// SMF 时间折算：tick -> 微秒 -> 毫秒，全部整数运算，序贯乘除，不占 DSP。
// 累计量：Frac（除以 division 后的微秒余数）、MsFrac（毫秒内微秒余数）、MsAcc（绝对毫秒）。
// 每次折算：
//   Prod  = deltaTick * Tempo + Frac
//   UsInc = Prod / division ，Frac = Prod % division
//   Num   = UsInc + MsFrac ， dMs = Num / 1000 ，MsFrac = Num % 1000 ，MsAcc += dMs
// tempo 事件本身也先按旧 tempo 走完时间，再更新 Tempo。
//

module Tick_ms (
    input         I_Clk,
    input         I_Rst,        // 同步复位，高有效
    input         I_Start,      // 启动一次折算，单周期
    input  [27:0] I_DeltaTicks, // 本次事件相对上一事件的 tick 差
    input  [15:0] I_Division,   // division（每四分音符 tick 数）
    input         I_TempoSet,   // 本次折算后更新 tempo
    input  [23:0] I_Tempo,      // 新 tempo（微秒 / 四分音符）
    output        O_Busy,
    output        O_Done,       // 单周期
    output [31:0] O_Ms,         // 折算后的绝对毫秒
    output        O_Err         // division 为 0
);

    localparam [2:0] S_IDLE   = 3'd0,
                     S_MUL    = 3'd1,
                     S_DIV_US = 3'd2,
                     S_DIV_MS = 3'd3,
                     S_FIN    = 3'd4;

    reg [2:0]  St;
    reg [23:0] Tempo;
    reg [15:0] Div;
    reg [14:0] Frac;
    reg [9:0]  MsFrac;
    reg [31:0] MsAcc;
    reg        ErrR;

    reg [27:0] MulA;
    reg [55:0] Mcand;
    reg [55:0] Prod;
    reg [5:0]  MulCnt;

    reg [55:0] DivIn;
    reg [55:0] DivQuot;
    reg [14:0] DivRem;
    reg [5:0]  DivCnt;

    reg [55:0] UsInc;
    reg [55:0] MsQuot;
    reg [9:0]  MsRem;
    reg [5:0]  MsCnt;

    reg        TempoSetD;
    reg [23:0] TempoD;

    wire [55:0] W_ProdSum = Prod + Mcand;
    wire        W_MulBit  = MulA[0];

    wire [15:0] W_RemShift = {DivRem, DivIn[55]};
    wire        W_DivBit   = (W_RemShift >= Div);
    wire [15:0] W_DivRem   = W_DivBit ? (W_RemShift - Div) : W_RemShift;
    wire [55:0] W_UsInc    = {DivQuot[54:0], W_DivBit};

    wire [55:0] W_MsNum    = W_UsInc + {46'd0, MsFrac};

    wire [10:0] W_MsShift  = {MsRem, DivIn[55]};
    wire        W_MsBit    = (W_MsShift >= 11'd1000);
    wire [10:0] W_MsRem    = W_MsBit ? (W_MsShift - 11'd1000) : W_MsShift;
    wire [55:0] W_MsQuot   = {MsQuot[54:0], W_MsBit};

    assign O_Busy = (St != S_IDLE);
    assign O_Done = (St == S_FIN);
    assign O_Ms   = MsAcc;
    assign O_Err  = ErrR;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            St        <= S_IDLE;
            Tempo     <= 24'd500000;
            Div       <= 16'd96;
            Frac      <= 15'd0;
            MsFrac    <= 10'd0;
            MsAcc     <= 32'd0;
            ErrR      <= 1'b0;
            MulA      <= 28'd0;
            Mcand     <= 56'd0;
            Prod      <= 56'd0;
            MulCnt    <= 6'd0;
            DivIn     <= 56'd0;
            DivQuot   <= 56'd0;
            DivRem    <= 15'd0;
            DivCnt    <= 6'd0;
            UsInc     <= 56'd0;
            MsQuot    <= 56'd0;
            MsRem     <= 10'd0;
            MsCnt     <= 6'd0;
            TempoSetD <= 1'b0;
            TempoD    <= 24'd0;
        end else begin
            case (St)
                S_IDLE: begin
                    if (I_Start) begin
                        TempoSetD <= I_TempoSet;
                        TempoD    <= I_Tempo;
                        ErrR      <= 1'b0;
                        if (I_Division == 16'd0) begin
                            ErrR <= 1'b1;
                            St   <= S_FIN;
                        end else begin
                            Div    <= I_Division;
                            MulA   <= I_DeltaTicks;
                            Mcand  <= {32'd0, I_TempoSet ? I_Tempo : Tempo};
                            Prod   <= {41'd0, Frac};
                            MulCnt <= 6'd28;
                            St     <= S_MUL;
                        end
                    end
                end

                S_MUL: begin
                    if (W_MulBit) Prod <= W_ProdSum;
                    Mcand  <= Mcand << 1;
                    MulA   <= MulA >> 1;
                    MulCnt <= MulCnt - 6'd1;
                    if (MulCnt == 6'd1) begin
                        DivIn   <= W_MulBit ? W_ProdSum : Prod;
                        DivQuot <= 56'd0;
                        DivRem  <= 15'd0;
                        DivCnt  <= 6'd56;
                        St      <= S_DIV_US;
                    end
                end

                S_DIV_US: begin
                    DivIn   <= {DivIn[54:0], 1'b0};
                    DivQuot <= {DivQuot[54:0], W_DivBit};
                    DivRem  <= W_DivRem[14:0];
                    DivCnt  <= DivCnt - 6'd1;
                    if (DivCnt == 6'd1) begin
                        UsInc   <= W_UsInc;
                        Frac    <= W_DivRem[14:0];
                        DivIn   <= W_MsNum;
                        DivQuot <= 56'd0;
                        DivRem  <= 15'd0;
                        MsQuot  <= 56'd0;
                        MsRem   <= 10'd0;
                        MsCnt   <= 6'd56;
                        if (DivQuot[55]) ErrR <= 1'b1;
                        St      <= S_DIV_MS;
                    end
                end

                S_DIV_MS: begin
                    DivIn   <= {DivIn[54:0], 1'b0};
                    MsQuot  <= {MsQuot[54:0], W_MsBit};
                    MsRem   <= W_MsRem[9:0];
                    MsCnt   <= MsCnt - 6'd1;
                    if (MsCnt == 6'd1) begin
                        MsAcc  <= MsAcc + W_MsQuot[31:0];
                        MsFrac <= W_MsRem[9:0];
                        if (TempoSetD) Tempo <= TempoD;
                        if (MsQuot[55]) ErrR <= 1'b1;
                        St     <= S_FIN;
                    end
                end

                S_FIN: begin
                    St <= S_IDLE;
                end

                default: St <= S_IDLE;
            endcase
        end
    end

endmodule
