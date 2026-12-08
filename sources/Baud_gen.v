// SHYqwq 26.12.02
// Module Name: Baud_gen
//
// 波特率节拍分频，有115200HZ与31250HZ两种，由I_Sel选择。
//
// Re: 26.12.03 计到分频值改为 >= 判定：中途切 I_Sel 时不会一直数到 14 位回零，最迟一个位周期内跟上新速率

module Baud_gen #(
    parameter [13:0] C_DIV_31250  = 14'd3200,   // 100 MHz / 31250
    parameter [13:0] C_DIV_115200 = 14'd868     // 100 MHz / 115200
)(
    input  I_Clk,
    input  I_Rst,       // 同步复位，高有效
    input  I_Sel,       // 0：31250，1：115200
    input  I_Sync,      // 单周期归零，相位对齐
    output O_BitTick,   // 每位一个单周期脉冲
    output O_MidTick    // 位中点单周期脉冲
);

    wire [13:0] W_Div = I_Sel ? C_DIV_115200 : C_DIV_31250;
    wire [13:0] W_Mid = W_Div >> 1;

    reg [13:0] Cnt;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            Cnt <= 14'd0;
        end else if (I_Sync) begin
            Cnt <= 14'd0;
        end else if (Cnt >= W_Div - 14'd1) begin
            Cnt <= 14'd0;
        end else begin
            Cnt <= Cnt + 14'd1;
        end
    end

    assign O_BitTick = (Cnt >= W_Div - 14'd1) & ~I_Rst;
    assign O_MidTick = (Cnt == W_Mid - 14'd1) & ~I_Rst;

endmodule
