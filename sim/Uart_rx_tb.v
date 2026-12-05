`timescale 1ns / 1ps

// SHYqwq 26.12.03
// Module Name: Uart_rx_tb
//
// 输入两级同步 + 起始位半位复核 + 8 个中点采样 + 停止位校验：
// 比对 O_Data / O_Valid；毛刺被拒；停止位为 0 只报 O_FrameErr；未应答时第二字节记 O_Overrun；
// 背靠背两字节与 115200 各验一次。

module Uart_rx_tb;

    reg        I_Clk;
    reg        I_Rst;
    reg        I_Rx;
    reg        I_Ack;
    reg        I_Sel;
    wire       O_Sync;
    wire [7:0] O_Data;
    wire       O_Valid;
    wire       O_FrameErr;
    wire       O_Overrun;
    wire       O_BitTick;
    wire       O_MidTick;

    integer CheckCnt;
    integer FailCnt;
    integer ValidRise;
    integer FrameErrCnt;
    integer OverrunCnt;
    integer BitNs;
    integer t;
    reg     ValidD;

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

    Uart_rx u_dut (
        .I_Clk      (I_Clk),
        .I_Rst      (I_Rst),
        .I_Rx       (I_Rx),
        .I_MidTick  (O_MidTick),
        .O_Sync     (O_Sync),
        .O_Data     (O_Data),
        .O_Valid    (O_Valid),
        .I_Ack      (I_Ack),
        .O_FrameErr (O_FrameErr),
        .O_Overrun  (O_Overrun)
    );

    always @(posedge I_Clk) begin
        if (O_Valid && !ValidD) ValidRise = ValidRise + 1;
        ValidD <= O_Valid;
        if (O_FrameErr) FrameErrCnt = FrameErrCnt + 1;
        if (O_Overrun)  OverrunCnt  = OverrunCnt + 1;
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

    // 按 8N1 在引脚上逐位驱动一帧；stop 给停止位电平，0 用来造帧错误
    task send_byte;
        input [7:0] d;
        input integer div;
        input integer stop;
        integer i;
        begin
            BitNs = div * 10;
            I_Rx = 1'b0;
            #(BitNs);
            for (i = 0; i < 8; i = i + 1) begin
                I_Rx = d[i];
                #(BitNs);
            end
            I_Rx = (stop != 0) ? 1'b1 : 1'b0;
            #(BitNs);
            I_Rx = 1'b1;
        end
    endtask

    task do_ack;
        begin
            @(posedge I_Clk);
            #3 I_Ack = 1'b1;
            @(posedge I_Clk);
            #3 I_Ack = 1'b0;
        end
    endtask

    // 等 O_Valid 起来，最多等 2 个位周期
    task wait_valid;
        begin
            t = 0;
            while ((O_Valid !== 1'b1) && (t < (BitNs / 10) * 3)) begin
                @(posedge I_Clk);
                t = t + 1;
            end
        end
    endtask

    initial begin
        CheckCnt   = 0;
        FailCnt    = 0;
        ValidRise  = 0;
        FrameErrCnt = 0;
        OverrunCnt = 0;
        BitNs      = 32000;
        ValidD     = 1'b0;
        I_Sel      = 1'b0;
        I_Rx       = 1'b1;
        I_Ack      = 1'b0;
        I_Rst      = 1'b1;

        #200;
        I_Rst = 1'b0;
        #200;

        $display("Uart_rx: no valid byte after reset");
        chk(O_Valid, 0);

        // ---- 31250：0xA5，O_Valid 保持到应答 ----
        $display("Uart_rx: 31250 receives A5");
        send_byte(8'hA5, 3200, 1);
        wait_valid;
        chk(O_Valid, 1);
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'hA5) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect A5", O_Data);
        end
        $display("Uart_rx: O_Valid is held until I_Ack");
        repeat (2000) @(posedge I_Clk);
        chk(O_Valid, 1);
        do_ack;
        repeat (5) @(posedge I_Clk);
        chk(O_Valid, 0);

        // ---- 0x00 / 0xFF 两个边界图样 ----
        $display("Uart_rx: 31250 receives 00");
        send_byte(8'h00, 3200, 1);
        wait_valid;
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'h00) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect 00", O_Data);
        end
        do_ack;

        $display("Uart_rx: 31250 receives FF");
        send_byte(8'hFF, 3200, 1);
        wait_valid;
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'hFF) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect FF", O_Data);
        end
        do_ack;

        // ---- 背靠背两字节，各自应答 ----
        $display("Uart_rx: back-to-back 3C and 5A");
        send_byte(8'h3C, 3200, 1);
        wait_valid;
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'h3C) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect 3C", O_Data);
        end
        do_ack;
        send_byte(8'h5A, 3200, 1);
        wait_valid;
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'h5A) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect 5A", O_Data);
        end
        do_ack;

        // ---- 起始位毛刺：只有 100 ns，半位复核应该挡掉 ----
        $display("Uart_rx: 100 ns glitch on the start bit is rejected");
        t = ValidRise;
        I_Rx = 1'b0;
        #100;
        I_Rx = 1'b1;
        #(BitNs * 2);
        chk(ValidRise - t, 0);
        chk(FrameErrCnt, 0);

        // ---- 帧错误：停止位为 0 ----
        $display("Uart_rx: stop bit low raises O_FrameErr only");
        t = ValidRise;
        send_byte(8'h55, 3200, 0);
        #(BitNs * 2);
        chk(ValidRise - t, 0);
        chk(FrameErrCnt, 1);
        chk(O_Valid, 0);

        // ---- 溢出：上一字节没取走又收满一字节 ----
        $display("Uart_rx: overrun when the previous byte is not acked");
        send_byte(8'h11, 3200, 1);
        wait_valid;
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'h11) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect 11", O_Data);
        end
        send_byte(8'h22, 3200, 1);
        #100;
        chk(OverrunCnt, 1);
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'h11) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: overrun overwrote data with %02h", O_Data);
        end
        chk(O_Valid, 1);
        do_ack;
        repeat (5) @(posedge I_Clk);
        chk(O_Valid, 0);

        // ---- 115200：同样一字节 ----
        $display("Uart_rx: 115200 receives 81");
        I_Sel = 1'b1;
        #1000;
        send_byte(8'h81, 868, 1);
        wait_valid;
        CheckCnt = CheckCnt + 1;
        if (O_Data !== 8'h81) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: data = %02h, expect 81", O_Data);
        end
        do_ack;
        repeat (5) @(posedge I_Clk);

        $display("Uart_rx: O_Valid is low at the end");
        chk(O_Valid, 0);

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
