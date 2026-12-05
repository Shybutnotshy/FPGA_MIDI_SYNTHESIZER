`timescale 1ns / 1ps

// SHYqwq 26.12.03
// Module Name: Uart_tx_tb
//
// 8N1 帧结构：起始位 0 + 8 个数据位（LSB 先出）+ 停止位 1，在每位中点采样逐位比对；
// O_Busy 覆盖起始位到停止位，O_Done 单周期；busy 期间的起帧脉冲被丢弃；背靠背两帧不错位。

module Uart_tx_tb;

    reg        I_Clk;
    reg        I_Rst;
    reg        I_Start;
    reg  [7:0] I_Data;
    reg        I_Sel;
    wire       O_Tx;
    wire       O_Busy;
    wire       O_Done;
    wire       O_Sync;
    wire       O_BitTick;
    wire       O_MidTick;

    integer CheckCnt;
    integer FailCnt;
    integer DoneCnt;
    integer BitNs;
    integer k;
    integer P;
    integer Got;
    integer DoneBase;

    reg [7:0] Pat [0:3];

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Baud_gen u_baud (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .I_Sel     (I_Sel),
        .I_Sync    (O_Sync),
        .O_BitTick (O_BitTick),
        .O_MidTick (O_MidTick)
    );

    Uart_tx u_dut (
        .I_Clk     (I_Clk),
        .I_Rst     (I_Rst),
        .I_Start   (I_Start),
        .I_Data    (I_Data),
        .I_BitTick (O_BitTick),
        .O_Tx      (O_Tx),
        .O_Busy    (O_Busy),
        .O_Done    (O_Done),
        .O_Sync    (O_Sync)
    );

    // O_Done 必须是单周期脉冲，这里统计次数
    always @(posedge I_Clk) begin
        if (O_Done) DoneCnt = DoneCnt + 1;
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

    // 起一帧并在每位中点采样，逐位比对 8N1 帧结构
    task run_frame;
        input [7:0] d;
        input integer div;
        begin
            BitNs = div * 10;
            @(posedge I_Clk);
            #3 I_Data = d;
            I_Start   = 1'b1;
            @(posedge I_Clk);
            #3 I_Start = 1'b0;

            // 起始位中点
            #(BitNs / 2 - 3);
            CheckCnt = CheckCnt + 1;
            if ((O_Tx !== 1'b0) || (O_Busy !== 1'b1)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: %02h start bit = %b, busy = %b", d, O_Tx, O_Busy);
            end

            // 8 个数据位中点，LSB 先出
            Got = 0;
            for (k = 0; k < 8; k = k + 1) begin
                #(BitNs);
                Got = Got | (O_Tx << k);
            end

            // 停止位中点
            #(BitNs);
            CheckCnt = CheckCnt + 1;
            if ((O_Tx !== 1'b1) || (O_Busy !== 1'b1)) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: %02h stop bit = %b, busy = %b", d, O_Tx, O_Busy);
            end

            CheckCnt = CheckCnt + 1;
            if (Got !== d) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: %02h data = %02h", d, Got);
            end

            // 停止位结束之后 busy 必须清掉
            #(BitNs / 2 + 3);
            CheckCnt = CheckCnt + 1;
            if (O_Busy !== 1'b0) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: %02h busy still high after stop bit", d);
            end
        end
    endtask

    initial begin
        CheckCnt  = 0;
        FailCnt   = 0;
        DoneCnt   = 0;
        DoneBase  = 0;
        BitNs     = 32000;
        I_Sel     = 1'b0;
        I_Start   = 1'b0;
        I_Data    = 8'h00;
        I_Rst     = 1'b1;

        Pat[0] = 8'h00;
        Pat[1] = 8'h55;
        Pat[2] = 8'hAA;
        Pat[3] = 8'hFF;

        #200;
        I_Rst = 1'b0;
        #200;

        $display("Uart_tx: idle line is high and not busy");
        chk(O_Tx, 1);
        chk(O_Busy, 0);

        // ---- 31250：四个图样逐位比对 ----
        for (P = 0; P < 4; P = P + 1) begin
            $display("Uart_tx: 31250 frame %02h", Pat[P]);
            run_frame(Pat[P], 3200);
        end
        $display("Uart_tx: one done pulse per frame");
        chk(DoneCnt, 4);

        // ---- busy 期间给起帧脉冲：丢弃，不产生第二帧 ----
        $display("Uart_tx: start pulse while busy is dropped");
        DoneBase = DoneCnt;
        @(posedge I_Clk);
        #3 I_Data = 8'h3C;
        I_Start   = 1'b1;
        @(posedge I_Clk);
        #3 I_Start = 1'b0;
        #(BitNs * 4);
        @(posedge I_Clk);
        #3 I_Start = 1'b1;
        @(posedge I_Clk);
        #3 I_Start = 1'b0;
        while (O_Busy !== 1'b0) @(posedge I_Clk);
        #(BitNs * 2);
        chk(DoneCnt - DoneBase, 1);

        // ---- 背靠背：上一帧结束后立刻起下一帧 ----
        $display("Uart_tx: back-to-back frames");
        DoneBase = DoneCnt;
        run_frame(8'hA5, 3200);
        run_frame(8'h5A, 3200);
        chk(DoneCnt - DoneBase, 2);

        // ---- 115200：帧结构不变，只是位周期变短 ----
        $display("Uart_tx: 115200 frame structure");
        I_Sel = 1'b1;
        #1000;
        run_frame(8'h81, 868);
        #(BitNs * 2);

        $display("Uart_tx: no X on the serial line at the end");
        CheckCnt = CheckCnt + 1;
        if (O_Tx === 1'bx) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: X on O_Tx");
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #20000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
