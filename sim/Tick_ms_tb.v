`timescale 1ns / 1ps

// SHYqwq 26.12.05
// Module Name: Tick_ms_tb
//
// tick -> ms 折算：96 tick @ 500000 us / 96 = 500 ms；876 tick @ 250000 us / 96 = 2281 ms（余数回代）。

module Tick_ms_tb;

    reg          I_Clk;
    reg          I_Rst;
    reg          I_Start;
    reg  [27:0]  I_DeltaTicks;
    reg  [15:0]  I_Division;
    reg          I_TempoSet;
    reg  [23:0]  I_Tempo;
    wire         O_Busy;
    wire         O_Done;
    wire [31:0]  O_Ms;
    wire         O_Err;

    integer CheckCnt;
    integer FailCnt;
    integer i;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Tick_ms u_dut (
        .I_Clk        (I_Clk),
        .I_Rst        (I_Rst),
        .I_Start      (I_Start),
        .I_DeltaTicks (I_DeltaTicks),
        .I_Division   (I_Division),
        .I_TempoSet   (I_TempoSet),
        .I_Tempo      (I_Tempo),
        .O_Busy       (O_Busy),
        .O_Done       (O_Done),
        .O_Ms         (O_Ms),
        .O_Err        (O_Err)
    );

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

    task step;
        input [27:0] d;
        input [15:0] div;
        input        tset;
        input [23:0] tempo;
        integer      n;
        begin
            @(posedge I_Clk);
            I_DeltaTicks <= d;
            I_Division   <= div;
            I_TempoSet   <= tset;
            I_Tempo      <= tempo;
            I_Start      <= 1'b1;
            @(posedge I_Clk);
            I_Start      <= 1'b0;
            n = 0;
            while ((O_Done !== 1'b1) && (n < 10000)) begin
                @(posedge I_Clk);
                n = n + 1;
            end
            #1;
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        I_Rst = 1'b1;
        I_Start = 1'b0;
        I_DeltaTicks = 28'd0;
        I_Division = 16'd96;
        I_TempoSet = 1'b0;
        I_Tempo = 24'd500000;

        #200;
        I_Rst = 1'b0;
        #200;

        $display("Tick_ms: 96 ticks at 500000 us / 96 = 500 ms");
        step(28'd96, 16'd96, 1'b0, 24'd500000);
        chk(O_Ms, 500);
        chk(O_Err, 0);

        $display("Tick_ms: another 96 ticks accumulates to 1000 ms");
        step(28'd96, 16'd96, 1'b0, 24'd500000);
        chk(O_Ms, 1000);

        $display("Tick_ms: 876 ticks at 250000 us / 96 = 2281 ms (remainder carried)");
        step(28'd876, 16'd96, 1'b1, 24'd250000);
        chk(O_Ms, 3281);

        $display("Tick_ms: next tick keeps the microsecond remainder");
        step(28'd96, 16'd96, 1'b0, 24'd250000);
        chk(O_Ms, 3531);

        // 与 sample.mid 前三个事件同口径：333333 us、delta 0 / 12 / 36
        $display("Tick_ms: sample tempo 333333 sequence");
        step(28'd0, 16'd96, 1'b1, 24'd333333);
        chk(O_Ms, 3531);
        step(28'd12, 16'd96, 1'b0, 24'd0);
        chk(O_Ms, 3572);
        step(28'd36, 16'd96, 1'b0, 24'd0);
        chk(O_Ms, 3697);
        step(28'd48, 16'd96, 1'b0, 24'd0);
        chk(O_Ms, 3864);

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

endmodule
