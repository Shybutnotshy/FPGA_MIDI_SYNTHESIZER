// SHYqwq 26.12.08
// Module Name: Pwm_dac
//
// 样本高 10 位（16 bit 有符号样本的偏移码） -> 10 bit 板载 PWM（开漏输出，1 = 高阻、0 = 拉低）
// 载频 100 MHz / 1024 = 97.66 kHz，正好是音频率 48.828 kHz 的 2 倍
// 占空比按"高阻占比"算：-32768 → 0%，0 → 50%（静音中点），+32767 → 99.9%
// 板上 J8（MONO AUDIO OUTPUT）前的 4 阶巴特沃斯低通把 PWM 还原成模拟电压
//
// Re: 26.12.08 新建，预计后续删除

module Pwm_dac (
    input      I_Clk,
    input      I_Rst,        // 同步复位，高有效
    input      I_SampleEn,   // 音频样本使能（LRCK，48.828 kHz），在此拍锁存新样本
    input [9:0]  I_Sample,   // 样本高 10 位（有符号样本的偏移码），直接当占空比偏移
    output     O_PwmBit      // 1 = 高阻（开漏释放），0 = 拉低
);

    reg [9:0] PwmCnt;    // 0 ~ 1023，自由计数
    reg [9:0] Duty;
    reg [9:0] SampleR;   // 等于样本的高 10 位，16 bit 里的低 6 位在 PWM 上没有意义

    // 载波计数：一周期 1024 拍
    always @(posedge I_Clk) begin
        if (I_Rst) PwmCnt <= 10'd0;
        else       PwmCnt <= (PwmCnt == 10'd1023) ? 10'd0 : PwmCnt + 10'd1;
    end

    // 新样本先落到 SampleR，等载波回到 0 再换占空比，避免周期中途改占空比切出毛刺
    always @(posedge I_Clk) begin
        if (I_Rst)           SampleR <= 10'd0;   // 样本 0 就是中点，占空比 512
        else if (I_SampleEn) SampleR <= I_Sample;
    end

    always @(posedge I_Clk) begin
        if (I_Rst)                Duty <= 10'd512;
        else if (PwmCnt == 10'd0) Duty <= SampleR + 10'd512;
    end

    assign O_PwmBit = (PwmCnt < Duty) ? 1'b1 : 1'b0;

endmodule
