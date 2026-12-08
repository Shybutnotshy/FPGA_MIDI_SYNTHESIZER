`timescale 1ns / 1ps

// SHYqwq 26.12.08
// Module Name: Env_ar_tb
//
// AR 包络次态：起音 244 步到满幅（5.00 ms）、释音 5958 步到零（122.0 ms）、
// 满幅保持、零保持、半途再起音。步长取整与 120 ms 口径的差别写在报告里。
// 每拍步进一次，与 Synth_engine 里"每样本更新一次"等价（fs = 48.828 kHz）。

module Env_ar_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         En;
    reg         Gate;
    reg  [15:0] EnvR;
    wire [15:0] EnvNext;

    integer CheckCnt;
    integer FailCnt;
    integer steps;

    Env_ar u_dut (
        .I_Env  (EnvR),
        .I_Gate (Gate),
        .O_Env  (EnvNext)
    );

    always @(posedge I_Clk) begin
        if (I_Rst)    EnvR <= 16'd0;
        else if (En)  EnvR <= EnvNext;
    end

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    task chk;
        input [15:0] got;
        input [15:0] exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: env = %0d, expect %0d", got, exp);
            end
        end
    endtask

    task step;
        begin
            @(posedge I_Clk);
            #1;
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        I_Rst    = 1'b1;
        En       = 1'b1;
        Gate     = 1'b0;
        EnvR     = 16'd0;
        steps    = 0;

        repeat (3) @(posedge I_Clk);
        I_Rst <= 1'b0;
        @(posedge I_Clk);

        // ---------------- 起音 ----------------
        $display("Env_ar: attack starts from 0 and adds 269 per sample");
        Gate <= 1'b1;
        step;
        chk(EnvR, 16'd269);
        step;
        chk(EnvR, 16'd538);

        $display("Env_ar: attack reaches full scale in 244 steps (5.00 ms)");
        steps = 2;
        while ((EnvR != 16'd65535) && (steps < 400)) begin
            step;
            steps = steps + 1;
        end
        CheckCnt = CheckCnt + 1;
        if (EnvR != 16'd65535) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: attack never reached full scale");
        end
        CheckCnt = CheckCnt + 1;
        if (steps != 244) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: attack took %0d steps, expect 244", steps);
        end

        $display("Env_ar: gate high keeps full scale");
        repeat (20) step;
        chk(EnvR, 16'd65535);

        // ---------------- 释音 ----------------
        $display("Env_ar: release subtracts 11 per sample");
        Gate <= 1'b0;
        step;
        chk(EnvR, 16'd65524);
        step;
        chk(EnvR, 16'd65513);

        $display("Env_ar: release reaches zero in 5958 steps (122.0 ms)");
        steps = 2;
        while ((EnvR != 16'd0) && (steps < 8000)) begin
            step;
            steps = steps + 1;
        end
        CheckCnt = CheckCnt + 1;
        if (EnvR != 16'd0) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: release never reached zero");
        end
        CheckCnt = CheckCnt + 1;
        if (steps != 5958) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: release took %0d steps, expect 5958", steps);
        end

        $display("Env_ar: gate low keeps zero");
        repeat (20) step;
        chk(EnvR, 16'd0);

        // ---------------- 半途再起音 ----------------
        $display("Env_ar: re-gate in the middle of release resumes from the current value");
        Gate <= 1'b1;
        steps = 0;
        while ((EnvR != 16'd65535) && (steps < 400)) begin
            step;
            steps = steps + 1;
        end
        Gate <= 1'b0;
        repeat (100) step;
        chk(EnvR, 16'd64435);          // 65535 - 11×100
        Gate <= 1'b1;
        step;
        chk(EnvR, 16'd64704);          // 64435 + 269

        $display("Env_ar: no X on the envelope");
        CheckCnt = CheckCnt + 1;
        if ((^EnvR) === 1'bx) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: X on envelope");
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #2000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
