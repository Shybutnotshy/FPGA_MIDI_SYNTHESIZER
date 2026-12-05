// SHYqwq 26.12.01
// Module Name: Seg7_scan
//
// 本文件说明：
// 8 位数码管动态扫描。
//

module Seg7_scan(
    input  I_ScanClk,          // 1 kHz 扫描时钟
    input  I_ScanRst,          // 扫描域复位，高有效
    input  [20:0] I_DispData,  // 待显示字段，nibble0 为最右位
    input  I_DpOn,             // 小数点点亮（运行指示），高有效
    output [7:0]  O_An,        // 位选，低有效
    output [6:0]  O_Seg,       // 段码 {g,f,e,d,c,b,a}，低有效
    output        O_Dp         // 小数点，低有效
);

    reg [20:0] Sync0;
    reg [20:0] Sync1;

    always @(posedge I_ScanClk) begin
        if (I_ScanRst) begin
            Sync0 <= 21'd0;
            Sync1 <= 21'd0;
        end else begin
            Sync0 <= I_DispData;
            Sync1 <= Sync0;
        end
    end

    // 拼成 8 个 nibble，固定位（第 7、5 位）在这里补 0
    wire [31:0] W_Word = {
        4'd0, 2'b00, Sync1[20:19], 4'd0,
        1'b0, Sync1[18:16], Sync1[15:12], Sync1[11:8], Sync1[7:4], Sync1[3:0]
    };

    wire [2:0] W_DigitIdx;   // 当前扫描位 0 ~ 7

    Counter_8 u_cnt8 (
        .I_Clk   (I_ScanClk),
        .I_Rst_n (~I_ScanRst),
        .O_Count (W_DigitIdx)
    );

    Decoder_3_8 u_dec38 (
        .I_Data (W_DigitIdx),
        .I_En   (1'b1),        // 扫描时译码常开
        .O_Data (O_An)
    );

    wire [3:0] W_Nibble = W_Word[{W_DigitIdx, 2'b00} +: 4];

    Seg7_display u_disp7 (
        .I_Data (W_Nibble),
        .O_Seg  (O_Seg)
    );

    assign O_Dp = ~I_DpOn;     // 低有效：运行时小数点常亮

endmodule
