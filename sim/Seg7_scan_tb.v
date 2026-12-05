`timescale 1ns / 1ps

// SHYqwq 26.12.01
// Module Name: Seg7_scan_tb
//
// 检查 8 位动态扫描：位选不重不漏、段码与字段对应、小数点跟随 I_DpOn。
// 扫描时钟用 1 us 周期代替真实的 1 ms，只验证逻辑。

module Seg7_scan_tb;

    reg  I_ScanClk;
    reg  I_ScanRst;
    reg  [20:0] I_DispData;
    reg  I_DpOn;
    wire [7:0]  O_An;
    wire [6:0]  O_Seg;
    wire O_Dp;

    integer CheckCnt;
    integer FailCnt;
    integer i, j, idx, ZeroCnt;
    reg [7:0] Seen;
    reg [3:0] ExpNibble;
    reg [2:0] DataMode;
    reg [2:0] DataErr;
    reg [3:0] DataPitchT, DataPitchU, DataMsT, DataMsU;

    initial I_ScanClk = 1'b0;
    always #500 I_ScanClk = ~I_ScanClk;

    Seg7_scan u_dut (
        .I_ScanClk  (I_ScanClk),
        .I_ScanRst  (I_ScanRst),
        .I_DispData (I_DispData),
        .I_DpOn     (I_DpOn),
        .O_An       (O_An),
        .O_Seg      (O_Seg),
        .O_Dp       (O_Dp)
    );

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
                default: seg_of = 7'b1111111;
            endcase
        end
    endfunction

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

    // 一帧 8 位逐个检查
    task scan_frame;
        begin
            Seen = 8'h00;
            for (i = 0; i < 8; i = i + 1) begin
                @(negedge I_ScanClk);

                ZeroCnt = 0;
                idx = -1;
                for (j = 0; j < 8; j = j + 1) begin
                    if (O_An[j] == 1'b0) begin
                        ZeroCnt = ZeroCnt + 1;
                        idx = j;
                    end
                end

                $display("Seg7_scan: step %0d one-hot an = %b", i, O_An);
                chk(ZeroCnt, 1);

                if (idx >= 0) begin
                    if (Seen[idx]) begin
                        FailCnt = FailCnt + 1;
                        $display("   FAIL: digit %0d selected twice", idx);
                    end
                    Seen[idx] = 1'b1;

                    case (idx)
                        0: ExpNibble = DataMsU;
                        1: ExpNibble = DataMsT;
                        2: ExpNibble = DataPitchU;
                        3: ExpNibble = DataPitchT;
                        4: ExpNibble = {1'b0, DataErr};
                        5: ExpNibble = 4'd0;
                        6: ExpNibble = {2'b00, DataMode};
                        7: ExpNibble = 4'd0;
                        default: ExpNibble = 4'hF;
                    endcase

                    $display("Seg7_scan: digit %0d segments", idx);
                    chk(O_Seg, seg_of(ExpNibble));
                end
            end
            $display("Seg7_scan: all 8 digits scanned once");
            chk(Seen, 8'hFF);
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt = 0;
        DataMode   = 3'd3;
        DataErr    = 3'd1;
        DataPitchT = 4'd1;
        DataPitchU = 4'd2;
        DataMsT    = 4'd3;
        DataMsU    = 4'd4;
        I_DispData = {DataMode, DataErr, DataPitchT, DataPitchU, DataMsT, DataMsU};
        I_DpOn = 1'b1;
        I_ScanRst = 1'b1;
        repeat (4) @(negedge I_ScanClk);
        I_ScanRst = 1'b0;

        // 等两级同步器把数据打进来
        repeat (4) @(negedge I_ScanClk);
        scan_frame;

        // 换一组字段，确认位置映射没有被写反
        DataMode   = 3'd0;
        DataErr    = 3'd0;
        DataPitchT = 4'd9;
        DataPitchU = 4'd8;
        DataMsT    = 4'd7;
        DataMsU    = 4'd6;
        I_DispData = {DataMode, DataErr, DataPitchT, DataPitchU, DataMsT, DataMsU};
        repeat (4) @(negedge I_ScanClk);
        scan_frame;

        $display("Seg7_scan: decimal point on");
        chk(O_Dp, 0);
        I_DpOn = 1'b0;
        repeat (2) @(negedge I_ScanClk);
        $display("Seg7_scan: decimal point off");
        chk(O_Dp, 1);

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
