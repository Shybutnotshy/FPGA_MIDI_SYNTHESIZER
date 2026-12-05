`timescale 1ns / 1ps

// SHYqwq 26.12.03
// Module Name: Fifo_8_16_tb
//
// 16 深首字直通 FIFO：空满标志、队首组合输出、写入顺序、满时写被忽略、
// 同拍读写计数不变、复位清空指针与标志。

module Fifo_8_16_tb;

    reg        I_Clk;
    reg        I_Rst;
    reg        I_WrEn;
    reg  [7:0] I_Data;
    reg        I_RdEn;
    wire       O_Full;
    wire       O_Empty;
    wire [7:0] O_Data;

    integer CheckCnt;
    integer FailCnt;
    integer i;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Fifo_8_16 u_dut (
        .I_Clk   (I_Clk),
        .I_Rst   (I_Rst),
        .I_WrEn  (I_WrEn),
        .I_Data  (I_Data),
        .O_Full  (O_Full),
        .I_RdEn  (I_RdEn),
        .O_Data  (O_Data),
        .O_Empty (O_Empty)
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

    task chk_byte;
        input [7:0] got;
        input [7:0] exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: data = %02h, expect %02h", got, exp);
            end
        end
    endtask

    task wr;
        input [7:0] d;
        begin
            @(posedge I_Clk);
            I_Data <= d;
            I_WrEn <= 1'b1;
            @(posedge I_Clk);
            I_WrEn <= 1'b0;
            #5;
        end
    endtask

    task rd;
        begin
            @(posedge I_Clk);
            I_RdEn <= 1'b1;
            @(posedge I_Clk);
            I_RdEn <= 1'b0;
            #5;
        end
    endtask

    task wr_rd;
        input [7:0] d;
        begin
            @(posedge I_Clk);
            I_Data <= d;
            I_WrEn <= 1'b1;
            I_RdEn <= 1'b1;
            @(posedge I_Clk);
            I_WrEn <= 1'b0;
            I_RdEn <= 1'b0;
            #5;
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        I_Rst    = 1'b1;
        I_WrEn   = 1'b0;
        I_RdEn   = 1'b0;
        I_Data   = 8'h00;

        #200;
        I_Rst = 1'b0;
        #200;

        $display("Fifo_8_16: empty and not full after reset");
        chk(O_Empty, 1);
        chk(O_Full, 0);

        // ---- 首字直通：写入后队首立刻可读 ----
        $display("Fifo_8_16: first word falls through");
        wr(8'h11);
        #10;
        chk(O_Empty, 0);
        chk_byte(O_Data, 8'h11);

        wr(8'h22);
        wr(8'h33);
        #10;
        chk_byte(O_Data, 8'h11);

        $display("Fifo_8_16: pops keep the write order");
        rd;
        #10;
        chk_byte(O_Data, 8'h22);
        rd;
        #10;
        chk_byte(O_Data, 8'h33);
        rd;
        #10;
        chk(O_Empty, 1);

        // ---- 写满 16 个：O_Full 置位，再写被忽略 ----
        $display("Fifo_8_16: full after 16 writes, extra write ignored");
        for (i = 0; i < 16; i = i + 1) begin
            wr(8'h40 + i);
        end
        #10;
        chk(O_Full, 1);
        chk(O_Empty, 0);
        chk_byte(O_Data, 8'h40);
        wr(8'h99);
        #10;
        chk(O_Full, 1);

        for (i = 0; i < 16; i = i + 1) begin
            chk_byte(O_Data, 8'h40 + i);
            rd;
            #10;
        end
        chk(O_Empty, 1);
        chk(O_Full, 0);

        // ---- 同拍读写：计数不变，顺序不乱 ----
        $display("Fifo_8_16: simultaneous write and read keeps the order");
        for (i = 0; i < 8; i = i + 1) begin
            wr(8'hA0 + i);
        end
        for (i = 0; i < 4; i = i + 1) begin
            chk_byte(O_Data, 8'hA0 + i);
            wr_rd(8'hB0 + i);
        end
        #10;
        for (i = 4; i < 8; i = i + 1) begin
            chk_byte(O_Data, 8'hA0 + i);
            rd;
            #10;
        end
        for (i = 0; i < 4; i = i + 1) begin
            chk_byte(O_Data, 8'hB0 + i);
            rd;
            #10;
        end
        chk(O_Empty, 1);

        // ---- 复位清空指针与标志 ----
        $display("Fifo_8_16: reset empties the fifo");
        for (i = 0; i < 5; i = i + 1) begin
            wr(8'hC0 + i);
        end
        #10;
        I_Rst = 1'b1;
        #20;
        I_Rst = 1'b0;
        #20;
        chk(O_Empty, 1);
        chk(O_Full, 0);
        wr(8'h5A);
        #10;
        chk_byte(O_Data, 8'h5A);
        rd;
        #10;
        chk(O_Empty, 1);

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #100000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
