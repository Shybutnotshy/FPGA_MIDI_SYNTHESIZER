`timescale 1ns / 1ps

// SHYqwq 26.12.08
// Module Name: Wave_gen_tb
//
// 三种波形的形状、占空比、直流与边界值，逐相位点比对（纯组合逻辑，不需要时钟）

module Wave_gen_tb;

    reg  [15:0] I_P;
    reg  [1:0]  I_Type;
    wire [15:0] O_Wave;

    integer CheckCnt;
    integer FailCnt;
    integer i;
    integer HiCnt;
    integer Sum;

    Wave_gen u_dut (
        .I_P    (I_P),
        .I_Type (I_Type),
        .O_Wave (O_Wave)
    );

    task chk;
        input [15:0] got;
        input [15:0] exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: type %0d phase %h got %0d, expect %0d",
                         I_Type, I_P, $signed(got), $signed(exp));
            end
        end
    endtask

    // 波形索引就是相位累加器的高 16 位
    task set_p;
        input [15:0] p;
        begin
            I_P = p;
            #1;
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        I_P      = 16'd0;
        I_Type   = 2'd0;
        #1;

        // ---------------- 25% 脉冲：+24575 / -8192 ----------------
        $display("Wave_gen: 25%% pulse is +24575 in the first quarter, -8192 elsewhere");
        I_Type = 2'd0;
        set_p(16'h0000); chk(O_Wave, 16'h5FFF);
        set_p(16'h3FFF); chk(O_Wave, 16'h5FFF);
        set_p(16'h4000); chk(O_Wave, 16'hE000);
        set_p(16'h7FFF); chk(O_Wave, 16'hE000);
        set_p(16'h8000); chk(O_Wave, 16'hE000);
        set_p(16'hFFFF); chk(O_Wave, 16'hE000);

        $display("Wave_gen: 25%% pulse duty is exactly 64 of 256 phases");
        HiCnt = 0;
        Sum   = 0;
        for (i = 0; i < 256; i = i + 1) begin
            set_p(i[15:0] * 16'd256);
            if (O_Wave == 16'h5FFF) HiCnt = HiCnt + 1;
            Sum = Sum + $signed(O_Wave);
        end
        CheckCnt = CheckCnt + 1;
        if (HiCnt != 64) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: pulse high phases = %0d, expect 64", HiCnt);
        end
        $display("Wave_gen: 25%% pulse carries no DC (256-phase sum = -64)");
        CheckCnt = CheckCnt + 1;
        if (Sum != -64) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: pulse sum = %0d, expect -64", Sum);
        end

        // ---------------- 三角 ----------------
        $display("Wave_gen: triangle hits -32768, 0, +32766, +32767, -1, -32767");
        I_Type = 2'd1;
        set_p(16'h0000); chk(O_Wave, 16'h8000);
        set_p(16'h4000); chk(O_Wave, 16'h0000);
        set_p(16'h7FFF); chk(O_Wave, 16'h7FFE);
        set_p(16'h8000); chk(O_Wave, 16'h7FFF);
        set_p(16'hC000); chk(O_Wave, 16'hFFFF);
        set_p(16'hFFFF); chk(O_Wave, 16'h8001);

        $display("Wave_gen: triangle rises over the first half and falls over the second");
        for (i = 0; i < 128; i = i + 1) begin
            CheckCnt = CheckCnt + 1;
            set_p(i[15:0] * 16'd256);
            Sum = $signed(O_Wave);
            set_p((i[15:0] + 16'd1) * 16'd256);
            if ($signed(O_Wave) <= Sum) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: triangle not rising at phase %0d", i * 256);
            end
        end
        for (i = 0; i < 127; i = i + 1) begin
            CheckCnt = CheckCnt + 1;
            set_p(16'h8000 + i[15:0] * 16'd256);
            Sum = $signed(O_Wave);
            set_p(16'h8000 + (i[15:0] + 16'd1) * 16'd256);
            if ($signed(O_Wave) >= Sum) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: triangle not falling at phase %0d", 32768 + i * 256);
            end
        end

        // ---------------- 锯齿 ----------------
        $display("Wave_gen: sawtooth ramps from -32768 to +32767, step 1 per phase");
        I_Type = 2'd2;
        set_p(16'h0000); chk(O_Wave, 16'h8000);
        set_p(16'h0001); chk(O_Wave, 16'h8001);
        set_p(16'h4000); chk(O_Wave, 16'hC000);
        set_p(16'h8000); chk(O_Wave, 16'h0000);
        set_p(16'h8001); chk(O_Wave, 16'h0001);
        set_p(16'hFFFF); chk(O_Wave, 16'h7FFF);

        for (i = 0; i < 128; i = i + 1) begin
            CheckCnt = CheckCnt + 1;
            set_p(i[15:0] * 16'd256);
            Sum = $signed(O_Wave);
            set_p(i[15:0] * 16'd256 + 16'd1);
            if ($signed(O_Wave) != (Sum + 1)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: sawtooth step at phase %0d", i * 256);
            end
        end

        // ---------------- 保留码与无 X ----------------
        $display("Wave_gen: type 3 falls back to the 25%% pulse");
        I_Type = 2'd3;
        set_p(16'h0000); chk(O_Wave, 16'h5FFF);
        set_p(16'h4000); chk(O_Wave, 16'hE000);

        $display("Wave_gen: no X on any type code");
        for (i = 0; i < 4; i = i + 1) begin
            I_Type = i[1:0];
            set_p(16'h1234);
            CheckCnt = CheckCnt + 1;
            if ((^O_Wave) === 1'bx) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: X on wave, type %0d", i);
            end
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

endmodule
