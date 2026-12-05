`timescale 1ns / 1ps

// SHYqwq 26.12.03
// Module Name: Baud_gen_tb
//
// 位节拍与中点节拍：31250 下 3200 / 1600 拍、115200 下 868 / 434 拍，都只有 1 拍宽；
// I_Sync 后从 0 重新计数；中途切 I_Sel 时最迟一个位周期内跟上新速率。

module Baud_gen_tb;

    reg  I_Clk;
    reg  I_Rst;
    reg  I_Sel;
    reg  I_Sync;
    wire O_BitTick;
    wire O_MidTick;

    integer CheckCnt;
    integer FailCnt;
    integer t0, t1, t2, tMid, tSw;

    reg BitD, MidD;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Baud_gen u_dut (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .I_Sel     (I_Sel),
        .I_Sync    (I_Sync),
        .O_BitTick (O_BitTick),
        .O_MidTick (O_MidTick)
    );

    // 两个节拍都只能是单周期脉冲，且不能在同一拍同时出现
    always @(posedge I_Clk) begin
        #1;
        if (O_BitTick && BitD) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: bit tick wider than 1 cycle at %0t", $time);
        end
        if (O_MidTick && MidD) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: mid tick wider than 1 cycle at %0t", $time);
        end
        if (O_BitTick && O_MidTick) begin
            FailCnt = FailCnt + 1;
            $display("FAIL: bit tick and mid tick overlap at %0t", $time);
        end
        BitD <= O_BitTick;
        MidD <= O_MidTick;
    end

    task chk;
        input integer got;
        input integer exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got != exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: expect %0d, got %0d", exp, got);
            end
        end
    endtask

    task chk_le;
        input integer got;
        input integer lim;
        begin
            CheckCnt = CheckCnt + 1;
            if ((got <= 0) || (got > lim)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: expect 1..%0d, got %0d", lim, got);
            end
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        BitD     = 1'b0;
        MidD     = 1'b0;
        I_Sel    = 1'b0;
        I_Sync   = 1'b0;
        I_Rst    = 1'b1;

        #200;
        I_Rst = 1'b0;
        #200;

        // ---- 31250：位周期 3200 拍，中点在全位周期的正中间 ----
        $display("Baud_gen: 31250 bit tick period");
        @(posedge O_BitTick); t0 = $time;
        @(posedge O_MidTick); tMid = $time;
        @(posedge O_BitTick); t1 = $time;
        @(posedge O_BitTick); t2 = $time;
        chk((tMid - t0) / 10, 1600);
        chk((t1 - tMid) / 10, 1600);
        chk((t1 - t0) / 10, 3200);
        chk((t2 - t1) / 10, 3200);

        // ---- I_Sync：当拍把计数器清零，此后从 0 重新计数 ----
        // 位节拍是计数器的组合译码，清零那一拍之后要数满 3199 拍才再出一次节拍
        $display("Baud_gen: I_Sync restarts the counter");
        repeat (100) @(posedge I_Clk);
        #3 I_Sync = 1'b1;
        @(posedge I_Clk); t0 = $time;
        #3 I_Sync = 1'b0;
        @(posedge O_BitTick); t1 = $time;
        @(posedge O_BitTick); t2 = $time;
        chk((t1 - t0) / 10, 3199);
        chk((t2 - t1) / 10, 3200);

        // ---- 中途切到 115200：最迟一个位周期内出节拍，之后稳定 868 拍 ----
        $display("Baud_gen: switching I_Sel to 115200 mid-count");
        @(posedge O_BitTick);
        repeat (50) @(posedge I_Clk);
        #3 I_Sel = 1'b1; tSw = $time;
        @(posedge O_BitTick); t0 = $time;
        @(posedge O_BitTick); t1 = $time;
        chk_le((t0 - tSw) / 10, 868);
        chk((t1 - t0) / 10, 868);

        $display("Baud_gen: 115200 mid tick position");
        @(posedge O_BitTick); t0 = $time;
        @(posedge O_MidTick); tMid = $time;
        @(posedge O_BitTick); t1 = $time;
        chk((tMid - t0) / 10, 434);
        chk((t1 - tMid) / 10, 434);

        // ---- 切回 31250：同样最迟一个位周期内跟上 ----
        $display("Baud_gen: switching I_Sel back to 31250 mid-count");
        @(posedge O_BitTick);
        repeat (100) @(posedge I_Clk);
        #3 I_Sel = 1'b0; tSw = $time;
        @(posedge O_BitTick); t0 = $time;
        @(posedge O_BitTick); t1 = $time;
        chk_le((t0 - tSw) / 10, 3200);
        chk((t1 - t0) / 10, 3200);

        // ---- 复位：节拍不出现 ----
        $display("Baud_gen: reset holds both ticks low");
        I_Rst = 1'b1;
        #3;
        chk(O_BitTick, 0);
        chk(O_MidTick, 0);
        I_Rst = 1'b0;
        #200;

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #1000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
