// SHYqwq 26.12.01
// Module Name: Clk_gen
//
// 100 MHz 主时钟 -> 音频时基使能 + 1 ms 节拍使能 + 1 kHz 数码管扫描时钟
// MCLK 12.5 MHz、BCLK 3.125 MHz、LRCK 48.828 kHz 由同一个 2048 计数器分频
//

module Clk_gen #(
    parameter [31:0] C_SCAN_DIV = 32'd100000   // 扫描方波周期 = C_SCAN_DIV 个 100 MHz 周期
)(
    input  I_Clk,      // 100 MHz 板载主时钟
    input  I_Rst,      // 同步复位，高有效
    output O_ScanClk,  // 1 kHz 数码管扫描时钟
    output O_MclkEn,   // 12.5 MHz 使能
    output O_BclkEn,   // 3.125 MHz 使能
    output O_LrckEn,   // 48.828 kHz 使能
    output O_TickEn    // 1 ms 使能
);

    localparam C_AUD_DIV  = 2048;     // 100 MHz / 2048 = 48.828 kHz（LRCK）
    localparam C_TICK_DIV = 100000;   // 100 MHz / 100000 = 1 kHz（1 ms）

   
    (* keep = "true" *) reg [10:0] AudCnt;    // 0 ~ 2047，共用计数
    reg [16:0] TickCnt;   // 0 ~ 99999

    // 计数到 DIV-1 的下一拍回到 0，所以 cnt == 0 每 DIV 个周期出现一次，直接当单周期使能
    always @(posedge I_Clk) begin
        if (I_Rst) begin
            AudCnt  <= 11'd0;
            TickCnt <= 17'd0;
        end else begin
            AudCnt  <= (AudCnt  == C_AUD_DIV  - 1) ? 11'd0 : AudCnt  + 11'd1;
            TickCnt <= (TickCnt == C_TICK_DIV - 1) ? 17'd0 : TickCnt + 17'd1;
        end
    end

    assign O_MclkEn = (AudCnt[2:0] == 3'd0) & ~I_Rst;              // 每 8 拍
    assign O_BclkEn = (AudCnt[4:0] == 5'd0) & ~I_Rst;              // 每 32 拍
    assign O_LrckEn = (AudCnt == 11'd0)     & ~I_Rst;              // 每 2048 拍
    assign O_TickEn = (TickCnt == 17'd0)    & ~I_Rst;              // 每 100000 拍

    // 数码管扫描时钟：分频器给出 1 kHz 方波，直接作为扫描时钟
    Divider #(
        .C_DIV_FACTOR (C_SCAN_DIV)
    ) u_divider (
        .I_Clk (I_Clk),
        .I_Rst (I_Rst),
        .O_Clk (O_ScanClk)
    );

endmodule
