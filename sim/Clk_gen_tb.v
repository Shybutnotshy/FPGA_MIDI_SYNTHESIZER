`timescale 1ns / 1ps

// SHYqwq 26.12.01
// Module Name: Clk_gen_tb
//
// 检查四条时基的周期与单周期使能：MCLK 8、BCLK 32、LRCK 2048、1 ms 100000；
// 扫描时钟 100000 个 100 MHz 周期，高低电平各半。

module Clk_gen_tb;

    reg  I_Clk;
    reg  I_Rst;
    wire O_ScanClk;
    wire O_MclkEn;
    wire O_BclkEn;
    wire O_LrckEn;
    wire O_TickEn;

    integer Cyc;
    integer CheckCnt;
    integer FailCnt;

    integer MclkLast, BclkLast, LrckLast, TickLast;
    integer ScanRiseLast, ScanFallLast;
    integer MclkGap,  BclkGap,  LrckGap,  TickGap;
    integer ScanGap,  ScanHigh, ScanLow;

    reg MclkD, BclkD, LrckD, TickD, ScanD;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Clk_gen u_dut (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .O_ScanClk (O_ScanClk),
        .O_MclkEn  (O_MclkEn),
        .O_BclkEn  (O_BclkEn),
        .O_LrckEn  (O_LrckEn),
        .O_TickEn  (O_TickEn)
    );

    always @(posedge I_Clk) Cyc = Cyc + 1;

    // 等一个 delta 之后再采样，确保计数器和使能都已经稳定
    always @(posedge I_Clk) begin
        #1;
        // 使能只能是单周期脉冲
        if (O_MclkEn && MclkD) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: MCLK enable wider than 1 cycle at %0t", $time);
        end
        if (O_BclkEn && BclkD) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: BCLK enable wider than 1 cycle at %0t", $time);
        end
        if (O_LrckEn && LrckD) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: LRCK enable wider than 1 cycle at %0t", $time);
        end
        if (O_TickEn && TickD) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: TICK enable wider than 1 cycle at %0t", $time);
        end
        MclkD <= O_MclkEn;
        BclkD <= O_BclkEn;
        LrckD <= O_LrckEn;
        TickD <= O_TickEn;
        ScanD <= O_ScanClk;

        if (O_MclkEn) begin
            if (MclkLast >= 0) MclkGap = Cyc - MclkLast;
            MclkLast = Cyc;
        end
        if (O_BclkEn) begin
            if (BclkLast >= 0) BclkGap = Cyc - BclkLast;
            BclkLast = Cyc;
        end
        if (O_LrckEn) begin
            if (LrckLast >= 0) LrckGap = Cyc - LrckLast;
            LrckLast = Cyc;
        end
        if (O_TickEn) begin
            if (TickLast >= 0) TickGap = Cyc - TickLast;
            TickLast = Cyc;
        end

        // 扫描时钟是方波，按上升沿取周期，按两个沿取高电平宽度
        if (O_ScanClk && !ScanD) begin
            if (ScanRiseLast >= 0) ScanGap = Cyc - ScanRiseLast;
            if (ScanFallLast >= 0) ScanLow = Cyc - ScanFallLast;
            ScanRiseLast = Cyc;
        end
        if (!O_ScanClk && ScanD) begin
            if (ScanRiseLast >= 0) ScanHigh = Cyc - ScanRiseLast;
            ScanFallLast = Cyc;
        end
    end

    task chk;
        input integer got;
        input integer exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got != exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: expect %0d, got %0d", exp, got);
            end else begin
                $display("   PASS: %0d", got);
            end
        end
    endtask

    initial begin
        Cyc = 0;
        CheckCnt = 0;
        FailCnt = 0;
        MclkLast = -1; BclkLast = -1; LrckLast = -1; TickLast = -1;
        ScanRiseLast = -1; ScanFallLast = -1;
        MclkGap = -1; BclkGap = -1; LrckGap = -1; TickGap = -1;
        ScanGap = -1; ScanHigh = -1; ScanLow = -1;
        MclkD = 1'b0; BclkD = 1'b0; LrckD = 1'b0; TickD = 1'b0; ScanD = 1'b0;

        I_Rst = 1'b1;
        #200;
        I_Rst = 1'b0;

        // 观察 3 个 1 ms 节拍，保证每条时基都出现了足够多的边沿
        @(posedge O_TickEn);
        @(posedge O_TickEn);
        @(posedge O_TickEn);
        #100;

        $display("Clk_gen: MCLK enable period");
        chk(MclkGap, 8);
        $display("Clk_gen: BCLK enable period");
        chk(BclkGap, 32);
        $display("Clk_gen: LRCK enable period");
        chk(LrckGap, 2048);
        $display("Clk_gen: TICK enable period (1 ms)");
        chk(TickGap, 100000);
        $display("Clk_gen: scan clock period (1 kHz)");
        chk(ScanGap, 100000);
        $display("Clk_gen: scan clock high cycles");
        chk(ScanHigh, 50000);
        $display("Clk_gen: scan clock low cycles");
        chk(ScanLow, 50000);

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #40000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
