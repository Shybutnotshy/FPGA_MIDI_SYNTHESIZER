`timescale 1ns / 1ps

// SHYqwq 26.12.01
// Module Name: Mode_sel_tb
//
// 检查 one-hot 判读：001/010/100 → 模式 1/2/3，全 0 → 模式 0，多位同按置错误位并保持模式。

module Mode_sel_tb;

    reg  I_Clk;
    reg  I_Rst;
    reg  [2:0] I_Sw;
    wire [1:0] O_Mode;
    wire O_Err;
    wire [2:0] O_SwIdx;

    integer CheckCnt;
    integer FailCnt;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Mode_sel u_dut (
        .I_Clk   (I_Clk),
        .I_Rst   (I_Rst),
        .I_Sw    (I_Sw),
        .O_Mode  (O_Mode),
        .O_Err   (O_Err),
        .O_SwIdx (O_SwIdx)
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

    initial begin
        CheckCnt = 0;
        FailCnt = 0;
        I_Sw = 3'b000;
        I_Rst = 1'b1;
        #100;
        I_Rst = 1'b0;
        #100;

        $display("Mode_sel: reset state mode 0");
        chk(O_Mode, 0);
        $display("Mode_sel: reset state no error");
        chk(O_Err, 0);

        @(negedge I_Clk); I_Sw = 3'b001; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: SW0 -> mode 1");
        chk(O_Mode, 1);
        $display("Mode_sel: SW0 -> sw index 0");
        chk(O_SwIdx, 0);

        @(negedge I_Clk); I_Sw = 3'b010; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: SW1 -> mode 2");
        chk(O_Mode, 2);
        $display("Mode_sel: SW1 -> sw index 1");
        chk(O_SwIdx, 1);

        @(negedge I_Clk); I_Sw = 3'b100; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: SW2 -> mode 3");
        chk(O_Mode, 3);
        $display("Mode_sel: SW2 -> sw index 2");
        chk(O_SwIdx, 2);

        @(negedge I_Clk); I_Sw = 3'b011; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: multi switch keeps mode 3");
        chk(O_Mode, 3);
        $display("Mode_sel: multi switch sets error");
        chk(O_Err, 1);

        @(negedge I_Clk); I_Sw = 3'b101; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: multi switch 101 keeps mode 3");
        chk(O_Mode, 3);
        $display("Mode_sel: multi switch 101 still error");
        chk(O_Err, 1);

        @(negedge I_Clk); I_Sw = 3'b110; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: multi switch 110 keeps mode 3");
        chk(O_Mode, 3);

        @(negedge I_Clk); I_Sw = 3'b111; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: multi switch 111 keeps mode 3");
        chk(O_Mode, 3);

        @(negedge I_Clk); I_Sw = 3'b000; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: all off -> mode 0");
        chk(O_Mode, 0);
        $display("Mode_sel: all off clears error");
        chk(O_Err, 0);

        @(negedge I_Clk); I_Sw = 3'b001; repeat (3) @(negedge I_Clk);
        $display("Mode_sel: back to SW0 -> mode 1");
        chk(O_Mode, 1);
        $display("Mode_sel: back to SW0 clears error");
        chk(O_Err, 0);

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
