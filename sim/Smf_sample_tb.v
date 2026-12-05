`timescale 1ns / 1ps

// SHYqwq 26.12.05
// Module Name: Smf_sample_tb
//
// sample.mid 全量回归：绕开 UART，把 41 585 字节直接灌进 File_ram，从预扫描开始跑，
// 与 smf_golden.py 生成的 9 611 条期望事件表逐条比对，并把整张表回读再比一遍。

module Smf_sample_tb;

    localparam integer C_BYTES   = 41585;
    localparam integer C_ENTRIES = 9611;

    reg          I_Clk;
    reg          I_Rst;
    reg          I_Start;
    wire  [15:0] O_FileAddr;
    wire  [7:0]  O_FileData;
    wire         O_EvWr;
    wire  [13:0] O_EvAddr;
    wire  [31:0] O_EvData;
    wire         O_Busy;
    wire         O_Done;
    wire         O_Err;
    wire  [2:0]  O_ErrCode;
    wire  [14:0] O_Count;

    reg          I_FileWrEn;
    reg  [15:0]  I_FileWrAddr;
    reg  [7:0]   I_FileWrData;
    reg  [13:0]  I_EvRdAddr;
    wire [31:0]  O_EvRdData;

    reg  [7:0]   B [0:65535];
    reg  [31:0]  Exp [0:16383];

    integer CheckCnt;
    integer FailCnt;
    integer WrIdx;
    integer i;
    integer WaitCnt;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    File_ram u_file (
        .I_Clk    (I_Clk),
        .I_WrEn   (I_FileWrEn),
        .I_WrAddr (I_FileWrAddr),
        .I_WrData (I_FileWrData),
        .I_RdAddr (O_FileAddr),
        .O_RdData (O_FileData)
    );

    Event_ram u_event (
        .I_Clk    (I_Clk),
        .I_WrEn   (O_EvWr),
        .I_WrAddr (O_EvAddr),
        .I_WrData (O_EvData),
        .I_RdAddr (I_EvRdAddr),
        .O_RdData (O_EvRdData)
    );

    Smf_prescan u_dut (
        .I_Clk       (I_Clk),
        .I_Rst       (I_Rst),
        .I_Start     (I_Start),
        .I_TrackNum  (8'd19),
        .I_Division  (16'd96),
        .O_FileAddr  (O_FileAddr),
        .I_FileData  (O_FileData),
        .O_EvWr      (O_EvWr),
        .O_EvAddr    (O_EvAddr),
        .O_EvData    (O_EvData),
        .O_Busy      (O_Busy),
        .O_Done      (O_Done),
        .O_Err       (O_Err),
        .O_ErrCode   (O_ErrCode),
        .O_Count     (O_Count)
    );

    task chk32;
        input [31:0] got;
        input [31:0] exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                if (FailCnt < 20) begin
                    $display("   FAIL: entry %0d = %08h, expect %08h", WrIdx, got, exp);
                end
            end
        end
    endtask

    always @(posedge I_Clk) begin
        if (O_EvWr) begin
            if (WrIdx < C_ENTRIES) chk32(O_EvData, Exp[WrIdx]);
            WrIdx = WrIdx + 1;
        end
    end

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        WrIdx    = 0;
        WaitCnt  = 0;
        I_Rst    = 1'b1;
        I_Start  = 1'b0;
        I_FileWrEn   = 1'b0;
        I_FileWrAddr = 16'd0;
        I_FileWrData = 8'd0;
        I_EvRdAddr   = 14'd0;

        $readmemh("../../build/t003_sample_bytes.hex", B);
        $readmemh("../../build/t003_expected.hex", Exp);

        repeat (5) @(posedge I_Clk);
        I_Rst <= 1'b0;
        repeat (5) @(posedge I_Clk);

        $display("Smf_sample: load %0d bytes into File_ram", C_BYTES);
        for (i = 0; i < C_BYTES; i = i + 1) begin
            I_FileWrEn   <= 1'b1;
            I_FileWrAddr <= i[15:0];
            I_FileWrData <= B[i];
            @(posedge I_Clk);
        end
        I_FileWrEn <= 1'b0;
        @(posedge I_Clk);

        $display("Smf_sample: start prescan");
        I_Start <= 1'b1;
        @(posedge I_Clk);
        I_Start <= 1'b0;

        while ((O_Done !== 1'b1) && (O_Err !== 1'b1) && (WaitCnt < 20000000)) begin
            @(posedge I_Clk);
            WaitCnt = WaitCnt + 1;
        end

        $display("Smf_sample: prescan finished in %0d cycles", WaitCnt);
        CheckCnt = CheckCnt + 1;
        if (O_Err !== 1'b0) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: error %0d", O_ErrCode);
        end
        CheckCnt = CheckCnt + 1;
        if (O_Done !== 1'b1) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: prescan did not finish");
        end
        CheckCnt = CheckCnt + 1;
        if (O_Count !== 15'd9611) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: O_Count = %0d, expect 9611", O_Count);
        end
        CheckCnt = CheckCnt + 1;
        if (WrIdx != C_ENTRIES) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: %0d writes, expect %0d", WrIdx, C_ENTRIES);
        end

        $display("Smf_sample: read the whole table back from Event_ram");
        WrIdx = 0;
        for (i = 0; i < C_ENTRIES; i = i + 1) begin
            I_EvRdAddr <= i[13:0];
            WrIdx = i;
            @(posedge I_Clk);
            #1;
            chk32(O_EvRdData, Exp[i]);
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #200000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
