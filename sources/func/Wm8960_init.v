// SHYqwq 26.12.09
// Module Name: Wm8960_init
//
// WM8960 上电初始化表 + 状态机：复位 -> VREF/VMID -> PLL -> 时钟 -> 音频接口 -> 输出通路 -> 解静音
// 写口交给 I2c_master：O_Start 单拍请求，I_Done 回应，I_Ack 判断应答
// 采样率链（24 MHz 板载晶振 -> codec MCLK）：
//   MCLK 24 MHz -> PLLPRESCALE=1（12 MHz）-> PLLN=8、PLLK=1/3 -> f2 = 100 MHz
//   -> 固定 /4、SYSCLKDIV=2 -> SYSCLK 12.5 MHz -> DACDIV=000 -> LRCK 48.828 kHz
//   -> BCLKDIV=0100 -> BCLK 3.125 MHz（64 BCLK/帧），与 T004 的音高表、包络步长一致
// 关键几条（写错就不出声）：
//   1. R52 必须带 SDM=1（0x0038），只写 0x0018 会退到整数模式，LRCK 变 46.875 kHz
//   2. R9 的 ALRCGPIO 必须置 1（0x0040）：模块把 ADCLRC（15 脚）与 DACLRC（13 脚）并在同一根 WS 上，
//      不改的话 ADCLRC 默认输出 0 会把 WS 拉死
//   3. R7 = 0x0042：MS=1 主机、WL=00 16 bit、FORMAT=10 I2S
//   4. R47/R34/R37 是"DAC 出声"的必经之路，三条默认全是关/静音，漏一条耳机就完全没声：
//        R47 (0x2F) bit3 LOMIX + bit2 ROMIX  左右输出混音器使能（默认 0 = 关）
//        R34 (0x22) bit8 LD2LO               左 DAC -> 左输出混音（默认 0 = 静音）
//        R37 (0x25) bit8 RD2RO               右 DAC -> 右输出混音（默认 0 = 静音）
//   5. R26 = 0x1E1 才把 DACL/DACR/LOUT1/ROUT1 四个输出级一起上电，最后 R5 = 0x000 解 DACMU
// 延时都用 1 ms 使能 I_TickMs 数，语义是"写这一项之前先等几毫秒"，所以要挂在"被等的那一项"上：
//   上电后等 C_PWR_MS 再发软复位、软复位后等 C_RST_MS 再写 R25、PLL 使能后等 C_PLL_MS 再写 R4、
//   DAC 上电后等 C_UNM_MS 再解静音
// 容错：任一寄存器 NACK 或 I2C 超时都不直接认输，先等 C_RT_MS 再整表重来，最多 C_TRY 次；
//       全部失败才拉 O_Err（对应下板"复位后 LED13 有时不亮"）
//
// Re: 26.12.10  WORKREPORT005_Q2：首条软复位前加 C_PWR_MS 上电等待（默认 20 ms）；
//              软复位后的等待 1 -> 5 ms；耳机音量 0 -> -9 dB（下板实测过响、多键削波）
// Re: 26.12.10  WORKREPORT005_A4：加 C_DAC_DIAG（0 = 左右都接、1 = 右 DAC 不进输出混音、
//              2 = 左 DAC 不进输出混音）。用来把"右声道有杂音"分成数据侧与模块侧：
//              关掉那一侧的 DAC 通路后右耳还有杂音 -> 在模块；干净 -> 在数据。默认 0，不影响正常出声
//

module Wm8960_init #(
    parameter [7:0] C_PWR_MS = 8'd20,    // 上电/配置完成后先等这么久再写第一条（等 codec 出 POR）
    parameter [7:0] C_RST_MS = 8'd5,     // 软复位寄存器写完后的等待（手册要求 >= 1 ms，留余量）
    parameter [7:0] C_PLL_MS = 8'd10,    // PLL 使能到切时钟的等待（数据手册建议 10 ms 量级）
    parameter [7:0] C_UNM_MS = 8'd2,     // DAC 上电到解静音的等待
    parameter [7:0] C_RT_MS  = 8'd2,     // 一次失败后整表重来前的等待
    parameter [2:0] C_TRY    = 3'd3,     // 整表最多做几次（含第一次）
    parameter [1:0] C_DAC_DIAG = 2'd0    // 0 = 左右都接、1 = 右 DAC 静音（诊断用）、2 = 左 DAC 静音
)(
    input        I_Clk,
    input        I_Rst,        // 同步复位，高有效
    input        I_Start,      // 电平启动：高则开始，低则保持空闲
    input        I_TickMs,     // 1 ms 单拍使能
    output       O_Busy,
    output       O_Done,       // 整张表写完（保持到复位）
    output       O_Err,        // C_TRY 次都没写成功（保持到复位）
    output reg   O_Start,      // 给 I2c_master 的单拍启动
    output reg [6:0] O_Reg,
    output reg [8:0] O_Data,
    input        I_Done,       // I2c_master 传输结束
    input        I_Ack         // 1 = 从机应答
);

    localparam [4:0] C_NUM = 5'd18;    // 表项数

    localparam [2:0] S_IDLE  = 3'd0;
    localparam [2:0] S_WAIT  = 3'd1;
    localparam [2:0] S_REQ   = 3'd2;
    localparam [2:0] S_BUSY  = 3'd3;
    localparam [2:0] S_DONE  = 3'd4;
    localparam [2:0] S_ERR   = 3'd5;
    localparam [2:0] S_RTRY  = 3'd6;

    reg  [2:0] State;
    reg  [4:0] Idx;
    reg  [7:0] DlyCnt;
    reg  [7:0] Dly;
    reg  [2:0] Try;
    reg        DoneR;
    reg        ErrR;

    // 初始化表：{寄存器, 9 bit 数据, 写之前的等待毫秒数}
    always @(*) begin
        O_Reg  = 7'h00;
        O_Data = 9'h000;
        Dly    = 8'd0;
        case (Idx)
            // 软复位
            5'd0:  begin O_Reg = 7'h0F; O_Data = 9'h000; Dly = C_PWR_MS; end
            // R25：VREF 上电 + VMIDSEL=11（2 x 5k，快速启动）；复位之后先等 C_RST_MS
            5'd1:  begin O_Reg = 7'h19; O_Data = 9'h1C0; Dly = C_RST_MS; end
            // R52：SDM=1、PLLPRESCALE=1（24 -> 12 MHz）、PLLN=8
            5'd2:  begin O_Reg = 7'h34; O_Data = 9'h038; end
            // R53/R54/R55：PLLK = 0x555555 = 1/3，f2 = 12 MHz x (8 + 1/3) = 100 MHz
            5'd3:  begin O_Reg = 7'h35; O_Data = 9'h055; end
            5'd4:  begin O_Reg = 7'h36; O_Data = 9'h055; end
            5'd5:  begin O_Reg = 7'h37; O_Data = 9'h055; end
            // R26：先只开 PLL_EN
            5'd6:  begin O_Reg = 7'h1A; O_Data = 9'h001; end
            // R4：CLKSEL=1 用 PLL、SYSCLKDIV=10（/2）、DACDIV=000 -> 12.5 MHz / 256 = 48.828 kHz
            5'd7:  begin O_Reg = 7'h04; O_Data = 9'h005; Dly = C_PLL_MS; end
            // R8：BCLKDIV=0100（/4 -> 3.125 MHz）、DCLKDIV=111
            5'd8:  begin O_Reg = 7'h08; O_Data = 9'h1C4; end
            // R7：MS=1 主机、WL=00（16 bit）、FORMAT=10（I2S）
            5'd9:  begin O_Reg = 7'h07; O_Data = 9'h042; end
            // R9：ALRCGPIO=1，ADCLRC/GPIO1 改 GPIO，别和 DACLRC 抢 WS
            5'd10: begin O_Reg = 7'h09; O_Data = 9'h040; end
            // R2/R3：耳机音量 -9 dB（0x70；0x79 = 0 dB，1 dB 一档），OUT1VU=1 立即生效
            // WORKREPORT005_Q2 下板实测：0 dB 叠上合成器 x3，耳机端过响、多键一起削波（爆音）。
            // 想更响改 0x173（-6 dB）/ 0x179（0 dB），想更小改 0x16A（-15 dB），改完只动这一处
            5'd11: begin O_Reg = 7'h02; O_Data = 9'h16A; end
            5'd12: begin O_Reg = 7'h03; O_Data = 9'h16A; end
            // R34/R37：左/右 DAC 接进左/右输出混音器（默认静音，漏了就完全没声）
            // C_DAC_DIAG 只在这两笔上做手脚：关掉一侧的 DAC->混音器开关，那一侧就只剩
            // 模块自己的底噪，用来判断"这一侧的杂音跟数据有没有关系"
            5'd13: begin O_Reg = 7'h22; O_Data = (C_DAC_DIAG == 2'd2) ? 9'h000 : 9'h100; end
            5'd14: begin O_Reg = 7'h25; O_Data = (C_DAC_DIAG == 2'd1) ? 9'h000 : 9'h100; end
            // R47：左/右输出混音器使能（LOMIX + ROMIX）
            5'd15: begin O_Reg = 7'h2F; O_Data = 9'h00C; end
            // R26：DACL/DACR/LOUT1/ROUT1 + PLL_EN
            5'd16: begin O_Reg = 7'h1A; O_Data = 9'h1E1; end
            // R5：DACMU=0 解静音，等 DAC 上电稳定后再放开
            default: begin O_Reg = 7'h05; O_Data = 9'h000; Dly = C_UNM_MS; end
        endcase
    end

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            State  <= S_IDLE;
            Idx    <= 5'd0;
            DlyCnt <= 8'd0;
            Try    <= 3'd0;
            O_Start<= 1'b0;
            DoneR  <= 1'b0;
            ErrR   <= 1'b0;
        end else begin
            O_Start <= 1'b0;

            case (State)
                S_IDLE: begin
                    if (I_Start) begin
                        Idx    <= 5'd0;
                        DlyCnt <= 8'd0;
                        Try    <= 3'd0;
                        DoneR  <= 1'b0;
                        ErrR   <= 1'b0;
                        State  <= S_WAIT;
                    end
                end

                // 等待本表项要求的毫秒数；Dly = 0 时立刻进 S_REQ
                S_WAIT: begin
                    if (Dly == 8'd0) begin
                        State <= S_REQ;
                    end else if (I_TickMs) begin
                        if ((DlyCnt + 8'd1) >= Dly) begin
                            DlyCnt <= 8'd0;
                            State  <= S_REQ;
                        end else begin
                            DlyCnt <= DlyCnt + 8'd1;
                        end
                    end
                end

                S_REQ: begin
                    O_Start <= 1'b1;
                    State   <= S_BUSY;
                end

                S_BUSY: begin
                    if (I_Done) begin
                        if (!I_Ack) begin
                            // NACK 或 I2C 超时：整表重来，次数用完才报错
                            if ((Try + 3'd1) < C_TRY) begin
                                Try    <= Try + 3'd1;
                                Idx    <= 5'd0;
                                DlyCnt <= 8'd0;
                                State  <= S_RTRY;
                            end else begin
                                ErrR  <= 1'b1;
                                State <= S_ERR;
                            end
                        end else if (Idx == C_NUM - 5'd1) begin
                            DoneR <= 1'b1;
                            State <= S_DONE;
                        end else begin
                            Idx    <= Idx + 5'd1;
                            DlyCnt <= 8'd0;
                            State  <= S_WAIT;
                        end
                    end
                end

                // 重来之前先歇 C_RT_MS，让从机把总线放开
                S_RTRY: begin
                    if (C_RT_MS == 8'd0) begin
                        State <= S_WAIT;
                    end else if (I_TickMs) begin
                        if ((DlyCnt + 8'd1) >= C_RT_MS) begin
                            DlyCnt <= 8'd0;
                            State  <= S_WAIT;
                        end else begin
                            DlyCnt <= DlyCnt + 8'd1;
                        end
                    end
                end

                S_DONE: State <= S_DONE;
                S_ERR:  State <= S_ERR;
                default: State <= S_IDLE;
            endcase
        end
    end

    assign O_Busy = (State == S_WAIT) || (State == S_REQ) || (State == S_BUSY) || (State == S_RTRY);
    assign O_Done = DoneR;
    assign O_Err  = ErrR;

endmodule