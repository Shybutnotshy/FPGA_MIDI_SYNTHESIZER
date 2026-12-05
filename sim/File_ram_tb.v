`timescale 1ns / 1ps

// SHYqwq 26.12.05
// Module Name: File_ram_tb
//
// 64 KiB ×Ö½Ú»º³å£ºÐ´ºó¶ÁÒ»ÖÂ¡¢¶ÁÑÓ³Ù 1 ÅÄ¡¢¿çÒ³ÓëÄ©µØÖ·¡¢Í¬Ö·¸²¸Ç¡£

module File_ram_tb;

    reg         I_Clk;
    reg         I_WrEn;
    reg  [15:0] I_WrAddr;
    reg  [7:0]  I_WrData;
    reg  [15:0] I_RdAddr;
    wire [7:0]  O_RdData;

    integer CheckCnt;
    integer FailCnt;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    File_ram u_dut (
        .I_Clk    (I_Clk),
        .I_WrEn   (I_WrEn),
        .I_WrAddr (I_WrAddr),
        .I_WrData (I_WrData),
        .I_RdAddr (I_RdAddr),
        .O_RdData (O_RdData)
    );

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
        input [15:0] a;
        input [7:0]  d;
        begin
            @(posedge I_Clk);
            I_WrAddr <= a;
            I_WrData <= d;
            I_WrEn   <= 1'b1;
            @(posedge I_Clk);
            I_WrEn   <= 1'b0;
            #1;
        end
    endtask

    task rd;
        input [15:0] a;
        input [7:0]  exp;
        begin
            I_RdAddr <= a;
            @(posedge I_Clk);
            #1;
            chk_byte(O_RdData, exp);
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        I_WrEn   = 1'b0;
        I_WrAddr = 16'd0;
        I_WrData = 8'd0;
        I_RdAddr = 16'd0;

        #100;

        $display("File_ram: read after write at page boundaries");
        wr(16'h0000, 8'hA5);
        wr(16'h0001, 8'h5A);
        wr(16'h00FF, 8'h3C);
        wr(16'h0100, 8'hC3);
        wr(16'h7FFF, 8'h11);
        wr(16'hFFFF, 8'hEE);

        rd(16'h0000, 8'hA5);
        rd(16'h0001, 8'h5A);
        rd(16'h00FF, 8'h3C);
        rd(16'h0100, 8'hC3);
        rd(16'h7FFF, 8'h11);
        rd(16'hFFFF, 8'hEE);

        $display("File_ram: same address overwrite wins");
        wr(16'h0100, 8'h77);
        rd(16'h0100, 8'h77);
        rd(16'h00FF, 8'h3C);

        $display("File_ram: read data lags address by one cycle");
        I_RdAddr <= 16'h0000;
        @(posedge I_Clk);
        I_RdAddr <= 16'h0001;
        #1;
        chk_byte(O_RdData, 8'hA5);
        @(posedge I_Clk);
        #1;
        chk_byte(O_RdData, 8'h5A);

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

endmodule
