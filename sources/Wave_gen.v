// SHYqwq 26.12.08
// Module Name: Wave_gen
//
// 8 bit 风波形发生器（纯组合逻辑）：25% 脉冲 / 三角 / 锯齿，出 16 bit 有符号样本
// 输入直接是相位累加器的高 16 位：走完一圈就是一个波形周期
//
// Re: 26.12.08 新建，替代原计划的正弦表（CONFIRM005_A3 的音色口径）

module Wave_gen (
    input      [15:0] I_P,      // 相位累加器高 16 位（波形索引）
    input      [1:0]  I_Type,   // 0 脉冲 25%，1 三角，2 锯齿，3 保留（按脉冲处理）
    output reg [15:0] O_Wave    // 有符号样本，满幅约 ±32767
);

    wire [15:0] W_P = I_P;

    // ---- 25% 脉冲 ----
    // 先按 ±满幅取值，再减 (2·pw-1)·满幅（pw=0.25 时是 -0.5·32768 的直流），最后右移 1 留混音余量
    // 结果 +24575 / -8192，均值 -0.25 即零直流，峰值 0.75 满幅
    wire signed [15:0] W_PulseRaw = (W_P[15:14] == 2'b00) ? 16'sh7FFF : 16'sh8000;
    wire signed [16:0] W_PulseDc  = {W_PulseRaw[15], W_PulseRaw} + 17'sd16384;
    wire signed [15:0] W_Pulse    = W_PulseDc >>> 1;

    // ---- 三角 ----
    // 前半周期 -32768 → +32766，后半周期 +32767 → -32767，接缝处差 1 LSB
    wire signed [16:0] W_Up    = {1'b0, W_P[14:0], 1'b0};    // 0 ~ 65534
    wire signed [16:0] W_Tri17 = W_P[15] ? (17'sd32767 - W_Up) : (W_Up - 17'sd32768);
    wire signed [15:0] W_Tri   = W_Tri17[15:0];

    // ---- 锯齿 ----
    // 相位高位按偏移码递增，翻转最高位就是从偏移码转补码：-32768 线性升到 +32767
    wire signed [15:0] W_Saw = {~W_P[15], W_P[14:0]};

    always @(*) begin
        case (I_Type)
            2'd1:    O_Wave = W_Tri;
            2'd2:    O_Wave = W_Saw;
            default: O_Wave = W_Pulse;   // 0 与 3 都按 25% 脉冲
        endcase
    end

endmodule
