`timescale 1ns / 1ps

// SHYqwq 26.12.05
// Module Name: Smf_loader_tb
//
// 加载器：合法小文件、坏 MThd、MTrk 长度越界、半途停住超时。
// 超时参数改成 2 ms，避免仿真跑 1 s。

module Smf_loader_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         I_Start;
    reg         I_ByteValid;
    reg  [7:0]  I_Byte;
    reg         I_TickEn;
    wire        O_ByteAck;
    wire [15:0] O_Len;
    wire [15:0] O_Exp;
    wire [7:0]  O_TrackCount;
    wire [15:0] O_Division;
    wire        O_Busy;
    wire        O_Done;
    wire        O_Err;
    wire [2:0]  O_ErrCode;
    wire        O_RamWr;
    wire [15:0] O_RamAddr;
    wire [7:0]  O_RamData;

    integer CheckCnt;
    integer FailCnt;
    integer i;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Smf_loader #(
        .C_TIMEOUT_MS (16'd2)
    ) u_dut (
        .I_Clk        (I_Clk),
        .I_Rst        (I_Rst),
        .I_Start      (I_Start),
        .I_ByteValid  (I_ByteValid),
        .I_Byte       (I_Byte),
        .O_ByteAck    (O_ByteAck),
        .I_TickEn     (I_TickEn),
        .O_Len        (O_Len),
        .O_Exp        (O_Exp),
        .O_TrackCount (O_TrackCount),
        .O_Division   (O_Division),
        .O_Busy       (O_Busy),
        .O_Done       (O_Done),
        .O_Err        (O_Err),
        .O_ErrCode    (O_ErrCode),
        .O_RamWr      (O_RamWr),
        .O_RamAddr    (O_RamAddr),
        .O_RamData    (O_RamData)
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

    task sbyte;
        input [7:0] b;
        begin
            I_Byte      <= b;
            I_ByteValid <= 1'b1;
            @(posedge I_Clk);
            while (O_ByteAck !== 1'b1) @(posedge I_Clk);
            I_ByteValid <= 1'b0;
            @(posedge I_Clk);
        end
    endtask

    task tick;
        begin
            @(posedge I_Clk);
            I_TickEn <= 1'b1;
            @(posedge I_Clk);
            I_TickEn <= 1'b0;
        end
    endtask

    task do_reset;
        begin
            I_Rst       <= 1'b1;
            I_Start     <= 1'b0;
            I_ByteValid <= 1'b0;
            I_TickEn    <= 1'b0;
            I_Byte      <= 8'd0;
            #200;
            I_Rst <= 1'b0;
            #200;
        end
    endtask

    // 合法文件：MThd + 1 轨 4 字节 EOT，共 26 字节
    task send_good;
        begin
            sbyte(8'h4D); sbyte(8'h54); sbyte(8'h68); sbyte(8'h64);
            sbyte(8'h00); sbyte(8'h00); sbyte(8'h00); sbyte(8'h06);
            sbyte(8'h00); sbyte(8'h00); sbyte(8'h00); sbyte(8'h01);
            sbyte(8'h00); sbyte(8'h60);
            sbyte(8'h4D); sbyte(8'h54); sbyte(8'h72); sbyte(8'h6B);
            sbyte(8'h00); sbyte(8'h00); sbyte(8'h00); sbyte(8'h04);
            sbyte(8'h00); sbyte(8'hFF); sbyte(8'h2F); sbyte(8'h00);
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        I_Clk    = 1'b0;
        I_Rst    = 1'b0;

        // ---- 1. 合法文件 ----
        do_reset;
        I_Start <= 1'b1;
        @(posedge I_Clk);
        send_good;
        repeat (20) @(posedge I_Clk);
        $display("Smf_loader: good 26 byte file completes");
        chk(O_Done, 1);
        chk(O_Err, 0);
        chk(O_Len, 26);
        chk(O_Exp, 26);
        chk(O_TrackCount, 1);
        chk(O_Division, 96);

        // ---- 2. 坏 MThd ----
        do_reset;
        I_Start <= 1'b1;
        @(posedge I_Clk);
        sbyte(8'h00); sbyte(8'h54); sbyte(8'h68); sbyte(8'h64);
        repeat (10) @(posedge I_Clk);
        $display("Smf_loader: bad MThd reports error 1");
        chk(O_Err, 1);
        chk(O_ErrCode, 1);
        chk(O_Done, 0);

        // ---- 3. MTrk 长度超过 64 KiB ----
        do_reset;
        I_Start <= 1'b1;
        @(posedge I_Clk);
        sbyte(8'h4D); sbyte(8'h54); sbyte(8'h68); sbyte(8'h64);
        sbyte(8'h00); sbyte(8'h00); sbyte(8'h00); sbyte(8'h06);
        sbyte(8'h00); sbyte(8'h00); sbyte(8'h00); sbyte(8'h01);
        sbyte(8'h00); sbyte(8'h60);
        sbyte(8'h4D); sbyte(8'h54); sbyte(8'h72); sbyte(8'h6B);
        sbyte(8'h00); sbyte(8'h01); sbyte(8'h00); sbyte(8'h00);
        repeat (10) @(posedge I_Clk);
        $display("Smf_loader: MTrk length 65536 reports error 3");
        chk(O_Err, 1);
        chk(O_ErrCode, 3);

        // ---- 4. 半途停住，2 ms 超时 ----
        do_reset;
        I_Start <= 1'b1;
        @(posedge I_Clk);
        sbyte(8'h4D); sbyte(8'h54); sbyte(8'h68); sbyte(8'h64);
        sbyte(8'h00); sbyte(8'h00); sbyte(8'h00); sbyte(8'h06);
        sbyte(8'h00); sbyte(8'h00);
        tick;
        tick;
        repeat (10) @(posedge I_Clk);
        $display("Smf_loader: 2 idle ms report timeout error 4");
        chk(O_Err, 1);
        chk(O_ErrCode, 4);

        // ---- 5. 还没收到第一个字节时不计超时（下板暴露的问题）----
        // 旧的实现从 I_Start 起就数 1 s，mode3 刚拨过去、PC 还没发就报错误码 4 并锁死。
        do_reset;
        I_Start <= 1'b1;
        @(posedge I_Clk);
        repeat (5) tick;              // 5 ms > 参数化的 2 ms 超时
        repeat (10) @(posedge I_Clk);
        $display("Smf_loader: no byte yet does not time out");
        chk(O_Err, 0);
        chk(O_ErrCode, 0);
        chk(O_Busy, 1);
        chk(O_Done, 0);
        send_good;                    // 之后照常收完整个文件
        repeat (20) @(posedge I_Clk);
        $display("Smf_loader: file sent after a long idle still completes");
        chk(O_Done, 1);
        chk(O_Err, 0);
        chk(O_Len, 26);
        chk(O_Exp, 26);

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
