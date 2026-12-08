`timescale 1ns / 1ps

// SHYqwq 26.12.08
// Module Name: Synth_engine_tb
//
// 16 声部时分复用合成引擎：静音、单声部电平与周期、AR 起落时间、
// 多声部求和、16 路饱和（两端钳位）、无 X。
// 每"样本"用 72 拍喂一次 I_SampleEn（引擎实际要 64 拍），所以仿真时间可控。

module Synth_engine_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         I_SampleEn;
    reg         I_CtrlWe;
    reg         I_GateWe;
    reg  [3:0]  I_VoiceIdx;
    reg  [31:0] I_Inc;
    reg  [6:0]  I_Vel;
    reg  [1:0]  I_Wave;
    reg         I_Gate;
    wire [15:0] O_Busy;
    wire [15:0] O_Sample;
    wire        O_SampleValid;
    wire [15:0] O_SampleG;     // 第二份例化：不覆盖 C_OUT_GAIN，验默认增益与钳位

    wire signed [15:0] SampS = O_Sample;
    wire signed [15:0] SampG = O_SampleG;

    integer CheckCnt;
    integer FailCnt;
    integer ValidCnt;
    integer n;
    integer HiPulse;
    integer MaxVal;
    integer MinVal;
    integer Pos1;
    integer Pos2;
    integer Guard;
    reg signed [15:0] LastS;
    reg signed [15:0] PrevS;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    always @(posedge I_Clk) begin
        if (O_SampleValid) ValidCnt = ValidCnt + 1;
    end

    // 主例化固定在 x1：这一份专门验混音算术（+6095 / -2032 / 12190 这些口径值）
    Synth_engine #(
        .C_OUT_GAIN    (2'd0)
    ) u_dut (
        .I_Clk         (I_Clk),
        .I_Rst         (I_Rst),
        .I_SampleEn    (I_SampleEn),
        .I_CtrlWe      (I_CtrlWe),
        .I_GateWe      (I_GateWe),
        .I_VoiceIdx    (I_VoiceIdx),
        .I_Inc         (I_Inc),
        .I_Vel         (I_Vel),
        .I_Wave        (I_Wave),
        .I_Gate        (I_Gate),
        .O_Busy        (O_Busy),
        .O_Sample      (O_Sample),
        .O_SampleValid (O_SampleValid)
    );

    // 第二份例化不覆盖 C_OUT_GAIN：验的就是默认 x3 与它的饱和钳位
    Synth_engine u_dut_g (
        .I_Clk         (I_Clk),
        .I_Rst         (I_Rst),
        .I_SampleEn    (I_SampleEn),
        .I_CtrlWe      (I_CtrlWe),
        .I_GateWe      (I_GateWe),
        .I_VoiceIdx    (I_VoiceIdx),
        .I_Inc         (I_Inc),
        .I_Vel         (I_Vel),
        .I_Wave        (I_Wave),
        .I_Gate        (I_Gate),
        .O_Busy        (),
        .O_Sample      (O_SampleG),
        .O_SampleValid ()
    );

    task chk;
        input integer got;
        input integer exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: got %0d, expect %0d", got, exp);
            end
        end
    endtask

    task chk_range;
        input integer got;
        input integer lo;
        input integer hi;
        begin
            CheckCnt = CheckCnt + 1;
            if ((got < lo) || (got > hi)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: got %0d, expect %0d..%0d", got, lo, hi);
            end
        end
    endtask

    // 一个音频样本：拉一拍 I_SampleEn，等引擎跑完 64 拍再取值
    task one_step;
        begin
            @(posedge I_Clk);
            I_SampleEn <= 1'b1;
            @(posedge I_Clk);
            I_SampleEn <= 1'b0;
            repeat (70) @(posedge I_Clk);
            #1;
            LastS = SampS;
        end
    endtask

    task note_on;
        input [3:0]  idx;
        input [31:0] inc;
        input [1:0]  wav;
        input [6:0]  vel;
        begin
            I_VoiceIdx = idx;
            I_Inc      = inc;
            I_Wave     = wav;
            I_Vel      = vel;
            I_Gate     = 1'b1;
            I_CtrlWe  <= 1'b1;
            I_GateWe  <= 1'b1;
            @(posedge I_Clk);
            I_CtrlWe  <= 1'b0;
            I_GateWe  <= 1'b0;
            @(posedge I_Clk);
        end
    endtask

    task note_off;
        input [3:0] idx;
        begin
            I_VoiceIdx = idx;
            I_Gate    <= 1'b0;
            I_GateWe  <= 1'b1;
            @(posedge I_Clk);
            I_GateWe  <= 1'b0;
            @(posedge I_Clk);
        end
    endtask

    task do_reset;
        begin
            I_Rst <= 1'b1;
            repeat (4) @(posedge I_Clk);
            I_Rst <= 1'b0;
            repeat (2) @(posedge I_Clk);
        end
    endtask

    initial begin
        CheckCnt   = 0;
        FailCnt    = 0;
        ValidCnt   = 0;
        I_Rst      = 1'b1;
        I_SampleEn = 1'b0;
        I_CtrlWe   = 1'b0;
        I_GateWe   = 1'b0;
        I_VoiceIdx = 4'd0;
        I_Inc      = 32'd0;
        I_Vel      = 7'd0;
        I_Wave     = 2'd0;
        I_Gate     = 1'b0;
        LastS      = 16'sd0;

        repeat (4) @(posedge I_Clk);
        I_Rst <= 1'b0;
        repeat (2) @(posedge I_Clk);

        // ---------------- 1. 静音 ----------------
        $display("Synth_engine: no voice means a silent sample and no X");
        ValidCnt = 0;
        for (n = 0; n < 32; n = n + 1) begin
            one_step;
            chk(LastS, 0);
        end
        chk(ValidCnt, 32);
        chk(O_Busy, 16'd0);

        // ---------------- 2. 单声部：25% 脉冲 ----------------
        $display("Synth_engine: one 25%% pulse voice gives +6095 / -2032 at full envelope");
        note_on(4'd0, 32'd23012828, 2'd0, 7'd127);
        for (n = 0; n < 250; n = n + 1) one_step;

        HiPulse = 0;
        for (n = 0; n < 256; n = n + 1) begin   // 一个周期 186 样本，256 样本里高低两段都会出现
            one_step;
            CheckCnt = CheckCnt + 1;
            if (LastS === 16'sd6095) begin
                HiPulse = HiPulse + 1;
            end else if (LastS !== -16'sd2032) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: pulse sample = %0d, expect 6095 or -2032", LastS);
            end
        end
        CheckCnt = CheckCnt + 1;
        if ((HiPulse == 0) || (HiPulse == 256)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: pulse never toggled (%0d of 256 high)", HiPulse);
        end
        CheckCnt = CheckCnt + 1;
        if (O_Busy !== 16'h0001) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: busy = %h, expect 0001", O_Busy);
        end

        $display("Synth_engine: note 60 period is 186 or 187 samples at 48.828 kHz");
        Pos1 = 0;
        Pos2 = 0;
        Guard = 0;
        PrevS = SampS;
        while ((Pos2 == 0) && (Guard < 4000)) begin
            one_step;
            Guard = Guard + 1;
            if ((PrevS === -16'sd2032) && (SampS === 16'sd6095)) begin
                if (Pos1 == 0) Pos1 = Guard;
                else           Pos2 = Guard;
            end
            PrevS = SampS;
        end
        CheckCnt = CheckCnt + 1;
        if ((Pos2 == 0) || ((Pos2 - Pos1) < 185) || ((Pos2 - Pos1) > 188)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: period = %0d samples, expect 186 or 187", Pos2 - Pos1);
        end

        // ---------------- 3. 起音时间 ----------------
        $display("Synth_engine: attack reaches full scale on sample 245 (5 ms)");
        do_reset;
        note_on(4'd0, 32'd0, 2'd0, 7'd127);   // 增量 0：波形恒为 +24575，样本值与包络成正比
        n = 0;
        while ((SampS !== 16'sd6095) && (n < 400)) begin
            one_step;
            n = n + 1;
        end
        chk(n, 245);

        // 输出增益默认 x3：6095 x3 = 18285，未到钳位
        $display("Synth_engine: the default output gain (x3) turns 6095 into 18285");
        chk(SampG, 18285);

        // ---------------- 4. 释音时间 ----------------
        $display("Synth_engine: release reaches zero after 5958 samples (122 ms)");
        note_off(4'd0);
        n = 0;
        while ((SampS !== 16'sd0) && (n < 8000)) begin
            one_step;
            n = n + 1;
        end
        chk(n, 5958);
        one_step;
        chk(O_Busy, 16'd0);

        // ---------------- 5. 三角满幅 ----------------
        $display("Synth_engine: a triangle voice spans about +-8100 at full envelope");
        do_reset;
        note_on(4'd0, 32'd4194304, 2'd1, 7'd127);   // 1024 样本一个周期，步进细一些才看得到尖顶
        for (n = 0; n < 250; n = n + 1) one_step;
        MaxVal = -40000;
        MinVal =  40000;
        for (n = 0; n < 2048; n = n + 1) begin
            one_step;
            if (LastS > MaxVal) MaxVal = LastS;
            if (LastS < MinVal) MinVal = LastS;
        end
        chk_range(MaxVal, 8100, 8127);
        chk_range(MinVal, -8128, -8100);

        // ---------------- 6. 两声部求和 ----------------
        $display("Synth_engine: two pulse voices sum to 12190");
        do_reset;
        note_on(4'd0, 32'd0, 2'd0, 7'd127);
        note_on(4'd1, 32'd0, 2'd0, 7'd127);
        for (n = 0; n < 250; n = n + 1) one_step;
        for (n = 0; n < 16; n = n + 1) begin
            one_step;
            chk(LastS, 12190);
        end

        // 12190 x3 = 36570 越过 16 bit 正满幅，输出增益这一级把它钳回 +32767
        $display("Synth_engine: the output gain clamps a two voice sum at +32767");
        chk(SampG, 32767);

        // ---------------- 7. 16 路饱和（正） ----------------
        $display("Synth_engine: sixteen pulse voices saturate to +32767");
        do_reset;
        for (n = 0; n < 16; n = n + 1) begin
            note_on(n[3:0], 32'd0, 2'd0, 7'd127);
        end
        for (n = 0; n < 250; n = n + 1) one_step;
        for (n = 0; n < 16; n = n + 1) begin
            one_step;
            chk(LastS, 32767);
        end
        chk(O_Busy, 16'hFFFF);

        // ---------------- 8. 16 路饱和（负） ----------------
        $display("Synth_engine: sixteen triangle voices saturate to -32768");
        do_reset;
        for (n = 0; n < 16; n = n + 1) begin
            note_on(n[3:0], 32'd0, 2'd1, 7'd127);
        end
        for (n = 0; n < 250; n = n + 1) one_step;
        for (n = 0; n < 16; n = n + 1) begin
            one_step;
            chk(LastS, -32768);
        end
        chk(SampG, -32768);

        $display("Synth_engine: no X on the sample output");
        CheckCnt = CheckCnt + 1;
        if ((^O_Sample) === 1'bx) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: X on sample");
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
