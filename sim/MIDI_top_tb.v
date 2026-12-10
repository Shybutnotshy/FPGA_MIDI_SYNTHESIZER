`timescale 1ns / 1ps

// SHYqwq 26.12.01
// Module Name: MIDI_top_tb
//
// 顶层冒烟：复位后无 X、模式切换与非法态显示、按键消抖后的音高占位与按键编号。
// 为加速仿真，消抖计数改 200 拍、扫描分频改 100；真实时基由 Clk_gen_tb / Debounce_tb 保证。
//
// Re: 26.12.03 音高占位用例改在模式 2 下做（模式 0/1 的第 4、5 位显示 UART 字节）
// Re: 26.12.03 加 UART 回环用例：模式 0（115200）与模式 1（31250）各灌字节、收回同一字节、
//             数码管第 4/5 位显示十六进制、LED14/15 各翻转一次；再加 8 字节背靠背突发。
// Re: 26.12.08 加合成引擎与 PWM 用例：静音时 A11 占空比 50%、按住 BTNC 后占空比随波形摆动、
//             松开后回到 50%；包络步长参数化成 60000，起落各两个样本就到端点。
// Re: 26.12.08 合成引擎加输出增益 x3，按住 BTNC 的占空比从 487/586 变成 437/736。
// Re: 26.12.09 加 WM8960 用例：I2C 从机 BFM 应答初始化表、LED13 完成、LED12 无错；
//             I2S BFM 产生 3.125 MHz/48.828 kHz，模式 2 下检查帧数据与 O_SampleReq（每个整帧一次）。

module MIDI_top_tb;

    reg         I_Clk;
    reg         I_Rst_n;
    reg  [2:0]  I_SwMode;
    reg         I_BtnC;
    reg         I_BtnU;
    reg         I_BtnD;
    reg         I_BtnL;
    reg         I_BtnR;
    reg         I_UartRx;
    wire        O_UartTx;
    wire [15:0] O_Led;
    wire [7:0]  O_An;
    wire [6:0]  O_Seg;
    wire        O_Dp;
    wire        O_AudPwm;
    wire        IO_I2cScl;
    wire        IO_I2cSda;
    reg         I_I2sBclk;
    reg         I_I2sLrck;
    wire        O_I2sSdata;

    integer CheckCnt;
    integer FailCnt;
    integer UartDiv;
    integer EchoCnt;
    integer CapEn;
    integer k;
    integer t;
    integer Got;

    reg [7:0] Echo [0:31];
    reg [7:0] Burst [0:7];

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    MIDI_top #(
        .C_DB_CNT      (20'd200),
        .C_SCAN_DIV    (32'd100),
        .C_ATK_STEP    (16'd60000),   // 起音 2 个样本到满幅，免得仿真跑 5 ms
        .C_REL_STEP    (16'd60000),   // 释音 2 个样本到零
        .C_I2C_HALF    (16'd16),      // 仿真里 I2C 快一点，160 ns 一个半周期
        .C_INIT_PWR_MS (8'd0),        // 四处等待都置 0，初始化几十微秒就结束
        .C_INIT_RST_MS (8'd0),
        .C_INIT_PLL_MS (8'd0),
        .C_INIT_UNM_MS (8'd0)
    ) u_dut (
        .I_Clk     (I_Clk),
        .I_Rst_n   (I_Rst_n),
        .I_SwMode  (I_SwMode),
        .I_BtnC    (I_BtnC),
        .I_BtnU    (I_BtnU),
        .I_BtnD    (I_BtnD),
        .I_BtnL    (I_BtnL),
        .I_BtnR    (I_BtnR),
        .I_UartRx  (I_UartRx),
        .O_UartTx  (O_UartTx),
        .O_Led     (O_Led),
        .O_An      (O_An),
        .O_Seg     (O_Seg),
        .O_Dp      (O_Dp),
        .O_AudPwm  (O_AudPwm),
        .IO_I2cScl (IO_I2cScl),
        .IO_I2cSda (IO_I2cSda),
        .I_I2sBclk (I_I2sBclk),
        .I_I2sLrck (I_I2sLrck),
        .O_I2sSdata(O_I2sSdata)
    );

    // ---------------- WM8960 用的两个 BFM ----------------
    // 1) I2C 从机：开漏总线（pull1 上拉 + 强 0），每 8 位后的第 9 个时钟拉低 SDA 应答
    // 2) I2S 主机：BCLK 3.125 MHz、LRCK 48.828 kHz，顺带按 I2S 时序收 16 bit 数据

    reg        TbSdaLow;
    reg        SclD;
    reg        SdaD;
    integer    I2cBitCnt;
    assign (pull1, pull0) IO_I2cScl = 1'b1;
    assign (pull1, pull0) IO_I2cSda = 1'b1;
    assign IO_I2cSda = TbSdaLow ? 1'b0 : 1'bz;

    always @(posedge I_Clk) begin
        SclD <= IO_I2cScl;
        SdaD <= IO_I2cSda;
        if (I_Rst_n) begin
            // START：SCL 高时 SDA 下降，位计数清零
            if (SdaD && !IO_I2cSda && (IO_I2cScl === 1'b1)) begin
                I2cBitCnt <= 0;
                TbSdaLow  <= 1'b0;
            end
            // SCL 下降沿：第 9 / 18 / 27 个下降沿是应答位（地址 + 两个数据字节），从机拉低 SDA
            if (SclD && !IO_I2cScl) begin
                if ((I2cBitCnt == 8) || (I2cBitCnt == 17) || (I2cBitCnt == 26)) TbSdaLow <= 1'b1;
                else                                                             TbSdaLow <= 1'b0;
                if (I2cBitCnt < 30) I2cBitCnt <= I2cBitCnt + 1;
            end
        end
    end

    integer I2sHalfBit;
    integer I2sBclkCnt;
    integer I2sGood;
    integer I2sReqCnt;
    reg [15:0] I2sWord;
    reg [15:0] I2sLast;

    initial begin
        I_I2sBclk  = 1'b0;
        I_I2sLrck  = 1'b0;
        I2sHalfBit = 0;
        I2sBclkCnt = 0;
        I2sGood    = 0;
        I2sWord    = 16'd0;
        I2sLast    = 16'd0;
        forever begin
            #160 I_I2sBclk = 1'b0;
            I2sBclkCnt = I2sBclkCnt + 1;
            if (I2sBclkCnt == 32) begin
                if (I2sHalfBit >= 17) begin
                    I2sLast = I2sWord;      // 半帧收齐 16 bit
                    I2sGood = I2sGood + 1;
                end
                I2sBclkCnt = 0;
                I_I2sLrck  = ~I_I2sLrck;
                I2sHalfBit = 0;
            end
            #160 I_I2sBclk = 1'b1;
            // LRCK 后第 1 个上升沿是上一帧的补零，第 2..17 个才是 16 bit 数据
            if ((I2sHalfBit >= 1) && (I2sHalfBit <= 16)) begin
                I2sWord = {I2sWord[14:0], O_I2sSdata};
            end
            I2sHalfBit = I2sHalfBit + 1;
        end
    end

    always @(posedge I_Clk) if (u_dut.W_SampleReq) I2sReqCnt <= I2sReqCnt + 1;

    function [6:0] seg_of;
        input [3:0] v;
        begin
            case (v)
                4'd0: seg_of = 7'b1000000;
                4'd1: seg_of = 7'b1111001;
                4'd2: seg_of = 7'b0100100;
                4'd3: seg_of = 7'b0110000;
                4'd4: seg_of = 7'b0011001;
                4'd5: seg_of = 7'b0010010;
                4'd6: seg_of = 7'b0000010;
                4'd7: seg_of = 7'b1111000;
                4'd8: seg_of = 7'b0000000;
                4'd9: seg_of = 7'b0010000;
                4'hA: seg_of = 7'b0001000;
                4'hB: seg_of = 7'b0000011;
                4'hC: seg_of = 7'b1000110;
                4'hD: seg_of = 7'b0100001;
                4'hE: seg_of = 7'b0000110;
                4'hF: seg_of = 7'b0001110;
                default: seg_of = 7'b1111111;
            endcase
        end
    endfunction

    // 回环字节捕捉：每个 O_UartTx 下降沿起一帧，按位中点采样，连续帧也不会错位
    always @(negedge O_UartTx) begin
        if (CapEn && (EchoCnt < 32)) begin
            #(UartDiv * 5);
            Got = 0;
            for (k = 0; k < 8; k = k + 1) begin
                #(UartDiv * 10);
                Got = Got | (O_UartTx << k);
            end
            Echo[EchoCnt] = Got;
            EchoCnt = EchoCnt + 1;
        end
    end

    // 等一整轮扫描，确保开关/按键的变化已经反映到显示数据上
    task settle;
        begin
            repeat (1000) @(posedge I_Clk);
        end
    endtask

    // 抓到第 d 位数码管被选中时的一帧段码
    task check_digit;
        input integer d;
        input [3:0] exp;
        integer t;
        begin
            settle;
            t = 0;
            while ((O_An[d] !== 1'b0) && (t < 20000)) begin
                @(posedge I_Clk);
                t = t + 1;
            end
            #1;
            CheckCnt = CheckCnt + 1;
            if (t >= 20000) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: digit %0d never selected", d);
            end else if (O_Seg !== seg_of(exp)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: digit %0d seg = %b, expect %b", d, O_Seg, seg_of(exp));
            end
        end
    endtask

    task check_led;
        input integer got;
        input integer exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got != exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: led field expect %0d, got %0d", exp, got);
            end
        end
    endtask

    // 按 8N1 在 I_UartRx 上灌一字节
    task uart_send_byte;
        input [7:0] d;
        integer i;
        begin
            I_UartRx = 1'b0;
            #(UartDiv * 10);
            for (i = 0; i < 8; i = i + 1) begin
                I_UartRx = d[i];
                #(UartDiv * 10);
            end
            I_UartRx = 1'b1;
            #(UartDiv * 10);
        end
    endtask

    task press_r;
        begin I_BtnR = 1'b1; #5000; I_BtnR = 1'b0; #5000; end
    endtask

    task press_l;
        begin I_BtnL = 1'b1; #5000; I_BtnL = 1'b0; #5000; end
    endtask

    task press_d;
        begin I_BtnD = 1'b1; #5000; I_BtnD = 1'b0; #5000; end
    endtask

    task press_u;
        begin I_BtnU = 1'b1; #5000; I_BtnU = 1'b0; #5000; end
    endtask

    task press_c;
        begin I_BtnC = 1'b1; #5000; I_BtnC = 1'b0; #5000; end
    endtask

    integer bi;

    integer PwmMin;
    integer PwmMax;
    integer PwmOther;
    integer pi;
    integer pk;
    integer pcnt;
    integer PwmArr [0:15];

    // 测 n 个 PWM 周期里高阻的拍数（一个周期 1024 拍，占空比按高阻占比算）
    task measure_pwm;
        input integer n;
        begin
            PwmMin   = 4096;
            PwmMax   = -1;
            PwmOther = 0;
            for (pk = 0; pk < n; pk = pk + 1) begin
                // 开漏输出：高阻(z) 才是逻辑 1，占空比按高阻占比算；先等一次电平变化对齐
                @(O_AudPwm);
                pcnt = 0;
                for (pi = 0; pi < 1024; pi = pi + 1) begin
                    @(posedge I_Clk);
                    if (O_AudPwm === 1'bz) pcnt = pcnt + 1;
                end
                PwmArr[pk] = pcnt;
                if (pcnt < PwmMin) PwmMin = pcnt;
                if (pcnt > PwmMax) PwmMax = pcnt;
                if (pcnt != 512) PwmOther = PwmOther + 1;
            end
        end
    endtask

    task wait_echo;
        input integer n;
        begin
            t = 0;
            while ((EchoCnt < n) && (t < 400000)) begin
                @(posedge I_Clk);
                t = t + 1;
            end
            CheckCnt = CheckCnt + 1;
            if (EchoCnt < n) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: only %0d echo frames, expect %0d", EchoCnt, n);
            end
        end
    endtask

    task check_echo;
        input integer idx;
        input [7:0] exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (Echo[idx] !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: echo %0d = %02h, expect %02h", idx, Echo[idx], exp);
            end
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt = 0;
        UartDiv  = 868;
        EchoCnt  = 0;
        CapEn    = 0;
        k        = 0;
        t        = 0;
        Got      = 0;
        I_SwMode = 3'b000;
        I_BtnC = 1'b0;
        I_BtnU = 1'b0;
        I_BtnD = 1'b0;
        I_BtnL = 1'b0;
        I_BtnR = 1'b0;
        I_UartRx = 1'b1;
        TbSdaLow  = 1'b0;
        SclD      = 1'b1;
        SdaD      = 1'b1;
        I2cBitCnt = 0;
        I2sReqCnt = 0;

        I_Rst_n = 1'b0;
        #2000;
        I_Rst_n = 1'b1;
        #2000;

        $display("MIDI_top: outputs carry no X after reset");
        CheckCnt = CheckCnt + 1;
        if ((^{O_Led, O_An, O_Seg, O_Dp, O_UartTx}) === 1'bx) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: X on outputs");
        end

        $display("MIDI_top: an is one-hot after reset");
        CheckCnt = CheckCnt + 1;
        if ((^O_An) === 1'bx) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: X on an");
        end else if ((O_An == 8'hFF) || (O_An == 8'h00)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: an = %b", O_An);
        end

        // 模式 0：全 0 开关
        $display("MIDI_top: mode 0 shows 0 in digit 6");
        check_digit(6, 4'd0);
        $display("MIDI_top: mode 0 shows 0 in digit 4 (no error)");
        check_digit(4, 4'd0);

        // 模式 1/2/3
        I_SwMode = 3'b001;
        $display("MIDI_top: SW0 shows mode 1 in digit 6");
        check_digit(6, 4'd1);

        I_SwMode = 3'b010;
        $display("MIDI_top: SW1 shows mode 2 in digit 6");
        check_digit(6, 4'd2);

        I_SwMode = 3'b100;
        $display("MIDI_top: SW2 shows mode 3 in digit 6");
        check_digit(6, 4'd3);

        // 非法开关态
        I_SwMode = 3'b011;
        $display("MIDI_top: multi switch shows error in digit 4");
        check_digit(4, 4'd1);
        $display("MIDI_top: multi switch keeps mode 3 in digit 6");
        check_digit(6, 4'd3);
        $display("MIDI_top: led2 flags illegal switch state");
        check_led((O_Led >> 2) & 1'h1, 1);

        I_SwMode = 3'b001;
        $display("MIDI_top: back to SW0 clears error in digit 4");
        check_digit(4, 4'd0);
        $display("MIDI_top: back to SW0 clears led2");
        check_led((O_Led >> 2) & 1'h1, 0);

        // 音高占位只在模式 2/3 可见：模式 0/1 的第 4、5 位按约定显示最后收到的 UART 字节
        I_SwMode = 3'b010;
        settle;
        $display("MIDI_top: mode 2 shows the pitch placeholder again");
        check_digit(2, 4'd0);
        check_digit(3, 4'd0);

        // 按键：音高占位
        press_r;
        $display("MIDI_top: BTNR increments pitch units to 1");
        check_digit(2, 4'd1);
        $display("MIDI_top: BTNR keeps pitch tens at 0");
        check_digit(3, 4'd0);
        $display("MIDI_top: BTNR records button code 5 on led7-5");
        check_led((O_Led >> 5) & 3'h7, 5);

        press_r;
        $display("MIDI_top: second BTNR makes pitch units 2");
        check_digit(2, 4'd2);

        press_l;
        $display("MIDI_top: BTNL decrements pitch units to 1");
        check_digit(2, 4'd1);

        press_d;
        $display("MIDI_top: BTND clears pitch back to 0");
        check_digit(2, 4'd0);
        $display("MIDI_top: BTND records button code 3 on led7-5");
        check_led((O_Led >> 5) & 3'h7, 3);

        // 按键：运行/暂停
        press_u;
        $display("MIDI_top: BTNU stops the self-test counter (led4)");
        check_led((O_Led >> 4) & 1'h1, 0);
        $display("MIDI_top: stopped run turns the decimal point off");
        check_led(O_Dp, 1);
        $display("MIDI_top: BTNU records button code 2 on led7-5");
        check_led((O_Led >> 5) & 3'h7, 2);

        press_u;
        $display("MIDI_top: second BTNU resumes the counter (led4)");
        check_led((O_Led >> 4) & 1'h1, 1);
        $display("MIDI_top: running turns the decimal point on");
        check_led(O_Dp, 0);

        press_c;
        $display("MIDI_top: BTNC records button code 1 on led7-5");
        check_led((O_Led >> 5) & 3'h7, 1);

        $display("MIDI_top: ms counter digits are 00 before the first tick");
        check_digit(0, 4'd0);
        check_digit(1, 4'd0);

        $display("MIDI_top: led1-0 shows mode 2");
        check_led(O_Led & 3'h3, 2);

        // ---------------- UART 回环自检 ----------------
        CapEn = 1;

        // 模式 0：115200
        UartDiv  = 868;
        EchoCnt  = 0;
        I_SwMode = 3'b000;
        settle;

        $display("MIDI_top: mode 0 echoes A5 at 115200");
        uart_send_byte(8'hA5);
        wait_echo(1);
        check_echo(0, 8'hA5);

        $display("MIDI_top: last byte A5 is shown on digit 3 and 2");
        check_digit(3, 4'hA);
        check_digit(2, 4'h5);

        $display("MIDI_top: led14 rx and led15 tx toggled once");
        check_led((O_Led >> 14) & 1'h1, 1);
        check_led((O_Led >> 15) & 1'h1, 1);

        // 模式 1：31250
        UartDiv  = 3200;
        EchoCnt  = 0;
        I_SwMode = 3'b001;
        settle;

        $display("MIDI_top: mode 1 echoes 3C at 31250");
        uart_send_byte(8'h3C);
        wait_echo(1);
        check_echo(0, 8'h3C);

        $display("MIDI_top: last byte 3C is shown on digit 3 and 2");
        check_digit(3, 4'h3);
        check_digit(2, 4'hC);

        // 非法开关态：保持上一个有效模式，回环与波特率不变
        EchoCnt  = 0;
        I_SwMode = 3'b011;
        settle;
        $display("MIDI_top: illegal switch keeps the 31250 loopback");
        uart_send_byte(8'h5A);
        wait_echo(1);
        check_echo(0, 8'h5A);

        I_SwMode = 3'b001;
        settle;

        // 8 字节背靠背突发：115200
        UartDiv  = 868;
        EchoCnt  = 0;
        I_SwMode = 3'b000;
        settle;
        $display("MIDI_top: 8 byte burst at 115200 is echoed in order");
        for (bi = 0; bi < 8; bi = bi + 1) begin
            Burst[bi] = 8'h10 + bi;
        end
        for (bi = 0; bi < 8; bi = bi + 1) begin
            uart_send_byte(Burst[bi]);
        end
        wait_echo(8);
        for (bi = 0; bi < 8; bi = bi + 1) begin
            check_echo(bi, Burst[bi]);
        end
        CapEn = 0;

        // ---------------- 文件模式（T003） ----------------
        $display("MIDI_top: mode 3 loads a 34 byte SMF into the file buffer");
        UartDiv  = 868;
        I_SwMode = 3'b100;
        settle;

        uart_send_byte(8'h4D); uart_send_byte(8'h54); uart_send_byte(8'h68); uart_send_byte(8'h64);
        uart_send_byte(8'h00); uart_send_byte(8'h00); uart_send_byte(8'h00); uart_send_byte(8'h06);
        uart_send_byte(8'h00); uart_send_byte(8'h00); uart_send_byte(8'h00); uart_send_byte(8'h01);
        uart_send_byte(8'h00); uart_send_byte(8'h60);
        uart_send_byte(8'h4D); uart_send_byte(8'h54); uart_send_byte(8'h72); uart_send_byte(8'h6B);
        uart_send_byte(8'h00); uart_send_byte(8'h00); uart_send_byte(8'h00); uart_send_byte(8'h0C);
        uart_send_byte(8'h00); uart_send_byte(8'h90); uart_send_byte(8'h3C); uart_send_byte(8'h64);
        uart_send_byte(8'h00); uart_send_byte(8'h80); uart_send_byte(8'h3C); uart_send_byte(8'h00);
        uart_send_byte(8'h00); uart_send_byte(8'hFF); uart_send_byte(8'h2F); uart_send_byte(8'h00);

        t = 0;
        while ((((O_Led >> 5) & 1'h1) !== 1'h1) && (t < 1000000)) begin
            @(posedge I_Clk);
            t = t + 1;
        end
        CheckCnt = CheckCnt + 1;
        if (t >= 1000000) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: file load never finished");
        end
        $display("MIDI_top: mode 3 reports done on led5 and no error on led6");
        check_led((O_Led >> 5) & 1'h1, 1);
        check_led((O_Led >> 6) & 1'h1, 0);
        check_led((O_Led >> 4) & 1'h1, 0);
        $display("MIDI_top: mode 3 shows length 0022 on digit 3..0");
        check_digit(3, 4'd0);
        check_digit(2, 4'd0);
        check_digit(1, 4'd2);
        check_digit(0, 4'd2);
        $display("MIDI_top: mode 3 shows no error code on digit 4");
        check_digit(4, 4'd0);

        $display("MIDI_top: back to mode 0 the loopback still works");
        I_SwMode = 3'b000;
        settle;
        CapEn   = 1;
        EchoCnt = 0;
        uart_send_byte(8'h77);
        wait_echo(1);
        check_echo(0, 8'h77);
        CapEn = 0;

        // ---------------- WM8960 初始化与 I2S（T005） ----------------
        $display("MIDI_top: WM8960 init finished (led13) and reported no error (led12)");
        check_led((O_Led >> 13) & 1'h1, 1);
        check_led((O_Led >> 12) & 1'h1, 0);

        $display("MIDI_top: mode 2 asks for one I2S sample per frame (20480 cycles = 10)");
        I_SwMode = 3'b010;
        settle;
        I2sReqCnt = 0;
        repeat (20480) @(posedge I_Clk);
        CheckCnt = CheckCnt + 1;
        if ((I2sReqCnt < 9) || (I2sReqCnt > 11)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: %0d sample requests in 20480 cycles, expect 10", I2sReqCnt);
        end

        $display("MIDI_top: the I2S frame carries the synth sample while BTNC is held");
        I_BtnC = 1'b1;
        repeat (20000) @(posedge I_Clk);
        t = 0;
        k = I2sGood + 3;
        while ((I2sGood < k) && (t < 40000)) begin
            @(posedge I_Clk);
            t = t + 1;
        end
        CheckCnt = CheckCnt + 1;
        if (I2sGood < k) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: no complete I2S frame captured");
        end
        CheckCnt = CheckCnt + 1;
        if ((I2sLast !== 16'd14397) && (I2sLast !== 16'hED40)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: I2S word = %04h, expect 383D (14397) or ED40 (-4800)", I2sLast);
        end

        $display("MIDI_top: releasing BTNC drives the I2S word back to zero");
        I_BtnC = 1'b0;
        repeat (20000) @(posedge I_Clk);
        t = 0;
        k = I2sGood + 3;
        while ((I2sGood < k) && (t < 40000)) begin
            @(posedge I_Clk);
            t = t + 1;
        end
        CheckCnt = CheckCnt + 1;
        if (I2sLast !== 16'd0) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: I2S word after release = %04h, expect 0000", I2sLast);
        end
        CheckCnt = CheckCnt + 1;
        if (I2sGood < k) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: no I2S frame after release");
        end

        // ---------------- 合成引擎与 PWM（T004） ----------------
        // 静音：PWM 占空比 50%（高阻 512/1024 拍），不是 0%
        $display("MIDI_top: idle pwm is 50%% high-Z (mid scale silence)");
        measure_pwm(4);
        CheckCnt = CheckCnt + 1;
        if ((PwmMin != 512) || (PwmMax != 512)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: idle pwm = %0d..%0d, expect 512", PwmMin, PwmMax);
        end

        // 按住 BTNC：ch0 的 25% 脉冲，力度 100、满包络时混音样本 +4799 / -1600，
        // 乘输出增益 x3 得 +14397 / -4800；占空比 = 512 + 样本[15:6]，即 736 / 437
        $display("MIDI_top: holding BTNC sweeps the pwm between 437 and 736");
        I_SwMode = 3'b010;
        settle;
        I_BtnC = 1'b1;
        repeat (20000) @(posedge I_Clk);
        measure_pwm(4);
        for (pk = 0; pk < 4; pk = pk + 1) begin
            CheckCnt = CheckCnt + 1;
            if (!(((PwmArr[pk] >= 434) && (PwmArr[pk] <= 440)) ||
                  ((PwmArr[pk] >= 733) && (PwmArr[pk] <= 739)))) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: pwm period %0d = %0d, expect 437 or 736", pk, PwmArr[pk]);
            end
        end
        CheckCnt = CheckCnt + 1;
        if (PwmOther == 0) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: pwm never left the mid point, the synth is silent");
        end

        // 松开：包络两个样本到零，PWM 回到 50%
        $display("MIDI_top: releasing BTNC returns the pwm to 50%%");
        I_BtnC = 1'b0;
        repeat (20000) @(posedge I_Clk);
        measure_pwm(4);
        CheckCnt = CheckCnt + 1;
        if ((PwmMin != 512) || (PwmMax != 512)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: pwm after release = %0d..%0d, expect 512", PwmMin, PwmMax);
        end

        $display("MIDI_top: audio pwm is only ever 0 or high-Z");
        CheckCnt = CheckCnt + 1;
        for (pi = 0; pi < 2048; pi = pi + 1) begin
            @(posedge I_Clk);
            if ((O_AudPwm !== 1'b0) && (O_AudPwm !== 1'bz)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: audio pwm = %b", O_AudPwm);
                pi = 4096;
            end
        end

        $display("MIDI_top: no X on outputs at the end");
        CheckCnt = CheckCnt + 1;
        if ((^{O_Led, O_An, O_Seg, O_Dp, O_UartTx}) === 1'bx) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: X on outputs");
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #20000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
