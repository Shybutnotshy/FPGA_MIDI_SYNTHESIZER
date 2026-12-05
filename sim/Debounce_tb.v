`timescale 1ns / 1ps

// SHYqwq 26.12.01
// Module Name: Debounce_tb
//
// 检查 10 ms 消抖：抖动期间不产生脉冲、稳定后只认一次、毛刺被吃掉、松开不产生脉冲。

module Debounce_tb;

    reg  I_Clk;
    reg  I_Rst;
    reg  I_Btn;
    wire O_Level;
    wire O_Press;

    integer PulseCnt;
    integer CheckCnt;
    integer FailCnt;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Debounce #(
        .C_CNT_MAX (20'd1000000)
    ) u_dut (
        .I_Clk   (I_Clk),
        .I_Rst   (I_Rst),
        .I_Btn   (I_Btn),
        .O_Level (O_Level),
        .O_Press (O_Press)
    );

    always @(posedge I_Clk) begin
        if (O_Press) PulseCnt = PulseCnt + 1;
    end

    // 20 次来回抖动，每次 1 us，最后停在高电平
    task bounce;
        integer i;
        begin
            for (i = 0; i < 20; i = i + 1) begin
                I_Btn = 1'b0;
                #1000;
                I_Btn = 1'b1;
                #1000;
            end
        end
    endtask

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
        PulseCnt = 0;
        CheckCnt = 0;
        FailCnt = 0;
        I_Btn = 1'b0;
        I_Rst = 1'b1;
        #200;
        I_Rst = 1'b0;
        #1000;

        $display("Debounce: idle level is 0");
        chk(O_Level, 0);

        // 1) 抖动后稳定按下
        bounce;
        #11000000;
        $display("Debounce: level after 10 ms stable press");
        chk(O_Level, 1);
        $display("Debounce: press pulse count after bouncing press");
        chk(PulseCnt, 1);

        // 2) 1 ms 毛刺不改变电平
        I_Btn = 1'b0;
        #1000000;
        I_Btn = 1'b1;
        #2000000;
        $display("Debounce: level kept after 1 ms glitch");
        chk(O_Level, 1);
        $display("Debounce: no extra pulse after glitch");
        chk(PulseCnt, 1);

        // 3) 松开
        I_Btn = 1'b0;
        #11000000;
        $display("Debounce: level after release");
        chk(O_Level, 0);
        $display("Debounce: release produces no press pulse");
        chk(PulseCnt, 1);

        // 4) 再按一次
        bounce;
        #11000000;
        $display("Debounce: level after second press");
        chk(O_Level, 1);
        $display("Debounce: press pulse count after second press");
        chk(PulseCnt, 2);

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #80000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
