`timescale 1ns / 1ps

// SHYqwq 26.12.03
// Module Name: Uart_loopback_tb
//
// 发送器串行输出直接接回接收器输入，两种波特率各灌 64 字节（含 00/FF/55/AA 与伪随机），
// 逐字节比对，统计误码；确认 O_FrameErr / O_Overrun 不出现。

module Uart_loopback_tb;

    reg        I_Clk;
    reg        I_Rst;
    reg        I_Sel;
    reg        I_Start;
    reg  [7:0] I_Data;

    wire       O_Tx;
    wire       O_TxBusy;
    wire       O_TxDone;
    wire       O_TxSync;
    wire       TxBitTick;
    wire       TxMidTick;

    wire       O_RxValid;
    wire       O_RxSync;
    wire       RxBitTick;
    wire       RxMidTick;
    wire [7:0] O_RxData;
    wire       O_RxFrameErr;
    wire       O_RxOverrun;

    wire       W_Ack;

    integer CheckCnt;
    integer FailCnt;
    integer RxIdx;
    integer RxCnt;
    integer ErrCnt;
    integer OverrunCnt;
    integer FrameErrCnt;
    integer i;
    integer t;
    integer N;

    reg [7:0] Exp [0:63];
    reg [7:0] Lfsr;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Baud_gen u_baud_tx (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .I_Sel     (I_Sel),
        .I_Sync    (O_TxSync),
        .O_BitTick (TxBitTick),
        .O_MidTick (TxMidTick)
    );

    Baud_gen u_baud_rx (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .I_Sel     (I_Sel),
        .I_Sync    (O_RxSync),
        .O_BitTick (RxBitTick),
        .O_MidTick (RxMidTick)
    );

    Uart_tx u_tx (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .I_Start   (I_Start),
        .I_Data    (I_Data),
        .I_BitTick (TxBitTick),
        .O_Tx      (O_Tx),
        .O_Busy    (O_TxBusy),
        .O_Done    (O_TxDone),
        .O_Sync    (O_TxSync)
    );

    Uart_rx u_rx (
        .I_Clk      (I_Clk),
        .I_Rst      (I_Rst),
        .I_Rx       (O_Tx),
        .I_MidTick  (RxMidTick),
        .O_Sync     (O_RxSync),
        .O_Data     (O_RxData),
        .O_Valid    (O_RxValid),
        .I_Ack      (W_Ack),
        .O_FrameErr (O_RxFrameErr),
        .O_Overrun  (O_RxOverrun)
    );

    // 收到就立刻取走，发送器空闲才应答——与顶层的流控口径一致
    assign W_Ack = O_RxValid & ~O_TxBusy;

    // 收端比对：按发送顺序取期望值
    always @(posedge I_Clk) begin
        if (O_RxValid && W_Ack) begin
            if (O_RxData !== Exp[RxIdx]) begin
                ErrCnt = ErrCnt + 1;
                $display("   FAIL: byte %0d got %02h expect %02h", RxIdx, O_RxData, Exp[RxIdx]);
            end
            RxIdx = RxIdx + 1;
            RxCnt = RxCnt + 1;
        end
        if (O_RxFrameErr) FrameErrCnt = FrameErrCnt + 1;
        if (O_RxOverrun)  OverrunCnt  = OverrunCnt + 1;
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

    // 造第 k 个图样：前四个用固定边界值，其余用 8 位 LFSR
    function [7:0] pattern;
        input integer k;
        begin
            if (k == 0)      pattern = 8'h00;
            else if (k == 1) pattern = 8'hFF;
            else if (k == 2) pattern = 8'h55;
            else if (k == 3) pattern = 8'hAA;
            else             pattern = Lfsr;
        end
    endfunction

    // 灌 N 个字节：上一帧发完立刻起下一帧，背靠背
    task blast;
        input integer n;
        input integer div;
        begin
            for (i = 0; i < n; i = i + 1) begin
                Lfsr = {Lfsr[6:0], Lfsr[7] ^ Lfsr[5] ^ Lfsr[4] ^ Lfsr[3]};
                Exp[i] = pattern(i);
                @(posedge I_Clk);
                I_Data  <= Exp[i];
                I_Start <= 1'b1;
                @(posedge I_Clk);
                I_Start <= 1'b0;
                t = 0;
                while (!O_TxBusy && (t < div * 2)) begin
                    @(posedge I_Clk);
                    t = t + 1;
                end
                while (O_TxBusy && (t < div * 20)) begin
                    @(posedge I_Clk);
                    t = t + 1;
                end
            end
        end
    endtask

    initial begin
        CheckCnt    = 0;
        FailCnt     = 0;
        RxIdx       = 0;
        RxCnt       = 0;
        ErrCnt      = 0;
        OverrunCnt  = 0;
        FrameErrCnt = 0;
        N           = 64;
        Lfsr        = 8'h5A;
        I_Sel       = 1'b0;
        I_Start     = 1'b0;
        I_Data      = 8'h00;
        I_Rst       = 1'b1;

        #200;
        I_Rst = 1'b0;
        #200;

        // ---- 31250 ----
        $display("Uart_loopback: 64 bytes at 31250");
        blast(N, 3200);
        t = 0;
        while ((RxIdx < N) && (t < 32000)) begin
            @(posedge I_Clk);
            t = t + 1;
        end
        #2000;
        chk(RxCnt, N);
        chk(ErrCnt, 0);
        chk(FrameErrCnt, 0);
        chk(OverrunCnt, 0);

        // ---- 115200 ----
        $display("Uart_loopback: 64 bytes at 115200");
        RxIdx = 0;
        RxCnt = 0;
        ErrCnt = 0;
        FrameErrCnt = 0;
        OverrunCnt = 0;
        Lfsr  = 8'hA5;
        I_Sel = 1'b1;
        #1000;
        blast(N, 868);
        t = 0;
        while ((RxIdx < N) && (t < 32000)) begin
            @(posedge I_Clk);
            t = t + 1;
        end
        #2000;
        chk(RxCnt, N);
        chk(ErrCnt, 0);
        chk(FrameErrCnt, 0);
        chk(OverrunCnt, 0);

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
