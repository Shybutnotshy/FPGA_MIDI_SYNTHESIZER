`timescale 1ns / 1ps

// SHYqwq 26.12.08
// Module Name: Pwm_dac_tb
//
// 10 bit PWM：载频 1024 拍（97.66 kHz）、有符号样本到占空比的映射、
// 静音中点 50%、两端 0% 与 99.9%、换样本只在载波边界生效

module Pwm_dac_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         I_SampleEn;
    reg  [9:0]  I_Sample;
    wire        O_PwmBit;

    integer CheckCnt;
    integer FailCnt;
    integer i;
    integer HiCnt;
    time    T0;
    time    T1;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Pwm_dac u_dut (
        .I_Clk      (I_Clk),
        .I_Rst      (I_Rst),
        .I_SampleEn (I_SampleEn),
        .I_Sample   (I_Sample),
        .O_PwmBit   (O_PwmBit)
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

    // 数接下来 n 拍里 O_PwmBit 为 1 的拍数
    task count_high;
        input integer n;
        begin
            HiCnt = 0;
            for (i = 0; i < n; i = i + 1) begin
                @(posedge I_Clk);
                if (O_PwmBit === 1'b1) HiCnt = HiCnt + 1;
            end
        end
    endtask

    // 送一个样本，并等到占空比已经整周期生效
    task send_sample;
        input [9:0] s;
        begin
            I_Sample   = s;
            I_SampleEn <= 1'b1;
            @(posedge I_Clk);
            I_SampleEn <= 1'b0;
            repeat (2100) @(posedge I_Clk);
        end
    endtask

    initial begin
        CheckCnt   = 0;
        FailCnt    = 0;
        I_Rst      = 1'b1;
        I_SampleEn = 1'b0;
        I_Sample   = 10'd0;
        HiCnt      = 0;

        repeat (5) @(posedge I_Clk);
        I_Rst <= 1'b0;
        repeat (10) @(posedge I_Clk);

        // ---------------- 载频 ----------------
        $display("Pwm_dac: carrier period is 1024 clocks (97.66 kHz)");
        @(posedge O_PwmBit);
        T0 = $time;
        @(posedge O_PwmBit);
        T1 = $time;
        CheckCnt = CheckCnt + 1;
        if ((T1 - T0) != 10240) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: carrier period = %0d ns, expect 10240", T1 - T0);
        end

        // ---------------- 复位后的中点 ----------------
        $display("Pwm_dac: mid scale from reset is 50%% duty (1024 of 2048 clocks)");
        count_high(2048);
        chk(HiCnt, 1024);

        // ---------------- 映射 ----------------
        $display("Pwm_dac: sample 511 (+32767) gives 99.9%% duty");
        send_sample(10'd511);
        count_high(2048);
        chk(HiCnt, 2046);

        $display("Pwm_dac: sample -512 (-32768) gives 0%% duty");
        send_sample(10'd512);
        count_high(2048);
        chk(HiCnt, 0);

        $display("Pwm_dac: sample 0 gives 50%% duty");
        send_sample(10'd0);
        count_high(2048);
        chk(HiCnt, 1024);

        $display("Pwm_dac: sample 1 (+64) gives duty 513");
        send_sample(10'd1);
        count_high(2048);
        chk(HiCnt, 1026);

        $display("Pwm_dac: sample 1023 (-64) gives duty 511");
        send_sample(10'd1023);
        count_high(2048);
        chk(HiCnt, 1022);

        $display("Pwm_dac: silence stays at 512 after a full scale excursion");
        send_sample(10'd0);
        count_high(2048);
        chk(HiCnt, 1024);

        $display("Pwm_dac: no X on the pwm bit");
        for (i = 0; i < 2000; i = i + 1) begin
            @(posedge I_Clk);
            if ((O_PwmBit !== 1'b0) && (O_PwmBit !== 1'b1)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: pwm bit = %b", O_PwmBit);
                i = 2000;
            end
        end
        CheckCnt = CheckCnt + 1;

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #5000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
