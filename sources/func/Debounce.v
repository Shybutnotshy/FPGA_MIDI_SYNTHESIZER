// SHYqwq 26.12.01
// Module Name: Debounce
//
// 本文件说明：
// 按键消抖

module Debounce #(
    parameter [19:0] C_CNT_MAX = 20'd1000000   // 消抖计数上限，100 MHz 下 10 ms
)(
    input  I_Clk,
    input  I_Rst,      // 同步复位，高有效
    input  I_Btn,      // 按键原始输入
    output O_Level,    // 消抖后的电平
    output O_Press     // 按下时刻的单周期脉冲
);

    reg [1:0]  SyncR;    // 异步输入同步
    reg        Stable;   // 消抖后的电平
    reg        StableD;  // 上一拍电平，用来取上升沿
    reg [19:0] Cnt;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            SyncR   <= 2'b00;
            Stable  <= 1'b0;
            StableD <= 1'b0;
            Cnt     <= 20'd0;
        end else begin
            SyncR   <= {SyncR[0], I_Btn};
            StableD <= Stable;
            if (SyncR[1] == Stable) begin
                Cnt <= 20'd0;                       // 与稳定值一致，不需要计数
            end else if (Cnt == C_CNT_MAX - 1) begin
                Stable <= SyncR[1];                 // 稳定满 C_CNT_MAX 拍，接受新电平
                Cnt    <= 20'd0;
            end else begin
                Cnt <= Cnt + 20'd1;
            end
        end
    end

    assign O_Level = Stable;
    assign O_Press = Stable & ~StableD;

endmodule
