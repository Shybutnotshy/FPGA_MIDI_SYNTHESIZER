// SHYqwq 26.12.09
// Module Name: I2s_tx
//
// I2S 从机发送（WM8960 做主机）：BCLK 3.125 MHz、LRCK 48.828 kHz、64 BCLK/帧
// BCLK/LRCK 各走两级同步进 100 MHz 域（100 MHz / 3.125 MHz = 32 拍，余量充足）
// 帧对齐：LRCK 变沿只置 LoadPending，等下一个 BCLK 下降沿再装帧并输出 MSB
//   —— I2S 规定 WS 变沿比 MSB 早一个 BCLK，这样 MSB 正好落在 LRCK 后第 2 个上升沿
// 数据：16 bit 左对齐，之后 16 个 BCLK 补 0；左/右声道写同一样本（合成器是单声道）
// 乒乓缓存：帧 N 正在移出时，合成引擎把帧 N+1 写进另一块，帧首（WS 下降沿）交换
// 采样请求：每个帧首（WS 下降沿）给 O_SampleReq 一个单拍脉冲，合成引擎约 660 ns 后回 I_SampleValid
// 无时钟静音：连续 C_NO_BCLK_MS 个 1 ms 节拍没有 BCLK 边沿就清 Ready，SDATA 输出 0
// Re: 26.12.10 帧首一次取样：原实现 LRCK 每个变沿都换帧并要样本，等于 2 倍采样率（音高翻倍、左右声道差一个样本）
//

module I2s_tx #(
    parameter [7:0] C_NO_BCLK_MS = 8'd1     // 连续多少个 1 ms 没有 BCLK 边沿判为失锁
)(
    input        I_Clk,
    input        I_Rst,          // 同步复位，高有效
    input        I_Bclk,         // codec 的 BCLK（异步）
    input        I_Lrck,         // codec 的 LRCK/WS（异步）
    input        I_TickMs,       // 1 ms 单拍使能，用于失锁检测
    input [15:0] I_Sample,       // 合成引擎的 16 bit 有符号样本
    input        I_SampleValid,  // 新样本单拍脉冲
    output reg   O_SampleReq,    // 每帧一次的采样请求（单拍）
    output       O_Sdata,        // I2S 串行数据
    output       O_Ready         // 1 = BCLK 还在，可以出声
);

    // ---------------- 异步输入同步 ----------------
    reg [1:0] R_BclkSync;
    reg [1:0] R_LrckSync;

    always @(posedge I_Clk) begin
        R_BclkSync <= {R_BclkSync[0], I_Bclk};
        R_LrckSync <= {R_LrckSync[0], I_Lrck};
    end

    wire W_Bclk = R_BclkSync[1];
    wire W_Lrck = R_LrckSync[1];

    reg  R_BclkD;
    reg  R_LrckD;

    always @(posedge I_Clk) begin
        R_BclkD <= W_Bclk;
        R_LrckD <= W_Lrck;
    end

    wire W_BclkFall = R_BclkD & ~W_Bclk;      // BCLK 下降沿：数据更新
    wire W_BclkEdge = R_BclkD ^ W_Bclk;       // 任一沿，用于失锁检测
    wire W_LrckChg  = W_Lrck  ^ R_LrckD;      // LRCK 变沿（帧首由 ~W_Lrck 判定）

    // ---------------- 乒乓帧缓存 ----------------
    reg        R_Bank;       // 1 = A 帧正在移出
    reg [15:0] R_BufA;
    reg [15:0] R_BufB;
    wire [15:0] W_Active = R_Bank ? R_BufA : R_BufB;

    reg [31:0] R_Shift;      // {样本, 16 个补零}
    reg [5:0]  R_BitsOut;    // 已经移出的位数，0 = 帧间
    reg        R_Sdata;
    reg        R_LoadPend;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            R_Bank     <= 1'b0;
            R_BufA     <= 16'd0;
            R_BufB     <= 16'd0;
            R_Shift    <= 32'd0;
            R_BitsOut  <= 6'd0;
            R_Sdata    <= 1'b0;
            R_LoadPend <= 1'b0;
            O_SampleReq<= 1'b0;
        end else begin
            O_SampleReq <= 1'b0;

            // 合成引擎回写：写非活动帧，正在移出的那一帧不受影响
            if (I_SampleValid) begin
                if (R_Bank) R_BufB <= I_Sample;
                else        R_BufA <= I_Sample;
            end

            // 帧边界：换帧 + 记下"等下一个 BCLK 下降沿装帧" + 请求下一个样本
            // 帧首（WS 下降沿 = 左声道起点）才换帧并要一个新样本；
            // WS 上升沿（右声道起点）只重新装同一块缓存 —— 一帧一个样本、左右声道同数据
            if (W_LrckChg) begin
                R_LoadPend  <= 1'b1;
                if (~W_Lrck) begin
                    R_Bank      <= ~R_Bank;
                    O_SampleReq <= 1'b1;
                end
            end

            // BCLK 下降沿：装帧或移位。装帧优先，LRCK 与 BCLK 同拍检测到时也不会装早一拍
            if (W_BclkFall) begin
                if (R_LoadPend) begin
                    R_Shift    <= {W_Active, 16'd0};
                    R_Sdata    <= W_Active[15];
                    R_BitsOut  <= 6'd1;
                    R_LoadPend <= 1'b0;
                end else if ((R_BitsOut != 6'd0) && (R_BitsOut < 6'd32)) begin
                    R_Sdata   <= R_Shift[30];
                    R_Shift   <= {R_Shift[30:0], 1'b0};
                    R_BitsOut <= R_BitsOut + 6'd1;
                end
            end
        end
    end

    // ---------------- 时钟失锁检测 ----------------
    reg        R_SawBclk;
    reg [7:0]  R_NoBclkMs;
    reg        R_Ready;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            R_SawBclk  <= 1'b0;
            R_NoBclkMs <= 8'd0;
            R_Ready    <= 1'b0;
        end else begin
            if (W_BclkEdge) R_SawBclk <= 1'b1;
            if (I_TickMs) begin
                if (R_SawBclk) begin
                    R_NoBclkMs <= 8'd0;
                    R_Ready    <= 1'b1;
                end else if (R_NoBclkMs == C_NO_BCLK_MS - 8'd1) begin
                    R_Ready    <= 1'b0;
                end else begin
                    R_NoBclkMs <= R_NoBclkMs + 8'd1;
                end
                R_SawBclk <= 1'b0;
            end
        end
    end

    // 时钟没稳之前把数据线压 0，避免上电"咔哒"
    assign O_Sdata = R_Ready ? R_Sdata : 1'b0;
    assign O_Ready = R_Ready;

endmodule
