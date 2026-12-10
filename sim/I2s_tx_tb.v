`timescale 1ns / 1ps

// SHYqwq 26.12.09
// Module Name: I2s_tx_tb
//
// I2S 从机发送：BCLK 3.125 MHz / LRCK 48.828 kHz（64 BCLK 一帧）的 BFM，
// 逐位比对 SDATA（MSB 在 LRCK 后第 2 个 BCLK 上升沿、16 bit 后补 0、左右声道同数据）、
// 每个整帧一次 O_SampleReq、乒乓交换、左右声道同一样本、无时钟静音与失锁清 Ready。
// 合成引擎用"66 拍后回一个样本"的模型顶替：样本值 = 0x1000 + 请求序号，逐帧可查。
// 26.12.10 WORKREPORT005_A4：LRCK 的翻转比 BCLK 下降沿早 C_SKEW_NS（模拟 codec 两根引脚
//   到 FPGA 的延迟差）。旧版 I2s_tx 对这个先后敏感（边界那一拍就装帧，整字右移一位），
//   这个偏置下所有样本都会读错；新版在位内 3/4 处采 LRCK，与沿的先后无关。
//
// 帧序号与数据的关系（真帧 = 两个 LRCK 半周期；下面是半帧序号）：
//   半帧 0/1（第一个整帧）：缓冲初值 0；帧首请求第 0 个样本，装帧早于样本回来，所以还是 0；
//   半帧 h（h >= 4）装的是第 (h/2 - 2) 次请求的样本 = 0x1000 + (h/2 - 2)，左右声道相同（帧首要样本、两帧后出声）
//

module I2s_tx_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         I_Bclk;
    reg         I_Lrck;
    reg         I_TickMs;
    reg  [15:0] I_Sample;
    reg         I_SampleValid;
    wire        O_SampleReq;
    wire        O_Sdata;
    wire        O_Ready;

    integer CheckCnt;
    integer FailCnt;
    integer FrameCnt;
    integer ReqCnt;
    integer BclkCnt;
    integer FrameIdx;
    integer Expected;
    integer t;

    reg [31:0] CapWord;
    reg        ChkEn;      // 1 = 本阶段的帧值参与比对
    reg        RunClk;

    // LRCK 相对 BCLK 下降沿的提前量（ns）：codec 两根引脚到 FPGA 的延迟差，几 ns 就够跨采样沿
    localparam integer C_SKEW_NS = 8;

    integer    DelayCnt;
    reg        Pend;
    reg [15:0] PendSample;   // 请求当时就把样本值锁下来，别在回样本时才读 ReqIdx
    integer    ReqIdx;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    // 1 ms 节拍（这里 500 ns 一个、只高 1 拍，只用于失锁检测，不代表真实毫秒）
    initial begin
        I_TickMs = 1'b0;
        forever begin
            #500 I_TickMs = 1'b1;
            #10  I_TickMs = 1'b0;
        end
    end

    I2s_tx u_dut (
        .I_Clk        (I_Clk),
        .I_Rst        (I_Rst),
        .I_Bclk       (I_Bclk),
        .I_Lrck       (I_Lrck),
        .I_TickMs     (I_TickMs),
        .I_Sample     (I_Sample),
        .I_SampleValid(I_SampleValid),
        .O_SampleReq  (O_SampleReq),
        .O_Sdata      (O_Sdata),
        .O_Ready      (O_Ready)
    );

    // ---------------- BCLK / LRCK BFM + 逐位捕获 ----------------
    // 一帧 64 个 BCLK：每 32 个翻转 LRCK；数据在 BCLK 下降沿换、上升沿被 codec 采
    initial begin
        I_Bclk   = 1'b0;
        I_Lrck   = 1'b0;
        BclkCnt  = 0;
        CapWord  = 32'd0;
        ChkEn    = 1'b0;
        FrameCnt = 0;
        FrameIdx = 0;
        RunClk   = 1'b0;
        forever begin
            if (!RunClk) begin
                #100;
            end else begin
                #160;                                  // 位边界：LRCK 在这一刻翻
                BclkCnt = BclkCnt + 1;
                if (BclkCnt == 32) begin
                    BclkCnt = 0;
                    I_Lrck  = ~I_Lrck;
                    FrameCnt = FrameCnt + 1;
                    if (ChkEn) begin
                        // 半帧收完：{1'b0, 样本, 15 个 0}
                        CheckCnt = CheckCnt + 1;
                        if (FrameIdx >= 1) begin
                            Expected = (FrameIdx < 4) ? 0 : (16'h1000 + ((FrameIdx >> 1) - 2));
                            if (CapWord[31] !== 1'b0) begin
                                FailCnt = FailCnt + 1;
                                $display("   FAIL: frame %0d bit31 = %b, expect 0", FrameIdx, CapWord[31]);
                            end
                            if (CapWord[14:0] !== 15'd0) begin
                                FailCnt = FailCnt + 1;
                                $display("   FAIL: frame %0d padding = %b, expect 0", FrameIdx, CapWord[14:0]);
                            end
                            if (CapWord[30:15] !== Expected[15:0]) begin
                                FailCnt = FailCnt + 1;
                                $display("   FAIL: frame %0d sample = %04h, expect %04h",
                                         FrameIdx, CapWord[30:15], Expected[15:0]);
                            end
                        end
                    end
                    CapWord  = 32'd0;
                    FrameIdx = FrameIdx + 1;
                end
                #C_SKEW_NS I_Bclk = 1'b0;                // BCLK 下降沿晚 C_SKEW_NS
                #(160 - C_SKEW_NS) I_Bclk = 1'b1;        // 一位仍是 320 ns
                CapWord = {CapWord[30:0], O_Sdata};
            end
        end
    end

    // ---------------- 合成引擎模型：请求后 66 拍回一个样本 ----------------
    always @(posedge I_Clk) begin
        I_SampleValid <= 1'b0;
        if (I_Rst) begin
            Pend       <= 1'b0;
            DelayCnt   <= 0;
            ReqIdx     <= 0;
            PendSample <= 16'd0;
            I_Sample   <= 16'd0;
        end else if (O_SampleReq) begin
            Pend       <= 1'b1;
            DelayCnt   <= 8'd66;
            PendSample <= 16'h1000 + ReqIdx[15:0];
            ReqIdx     <= ReqIdx + 1;
            ReqCnt     <= ReqCnt + 1;
        end else if (Pend) begin
            if (DelayCnt == 0) begin
                I_Sample      <= PendSample;
                I_SampleValid <= 1'b1;
                Pend          <= 1'b0;
            end else begin
                DelayCnt <= DelayCnt - 1;
            end
        end
    end

    task chk;
        input integer got;
        input integer exp;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: got %0d, expect %0d", got, exp);
            end
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        ReqCnt   = 0;
        I_Rst         = 1'b1;
        I_Sample      = 16'd0;
        I_SampleValid = 1'b0;
        Pend          = 1'b0;
        DelayCnt      = 0;
        ReqIdx        = 0;

        repeat (4) @(posedge I_Clk);
        I_Rst = 1'b0;
        repeat (4) @(posedge I_Clk);

        // ---------------- 1. 复位/无时钟：静音 ----------------
        $display("I2s_tx: no BCLK means not ready and a silent SDATA");
        chk(O_Ready, 0);
        chk(O_Sdata, 0);
        chk(O_SampleReq, 0);

        // ---------------- 2. 起时钟，收 20 帧 ----------------
        $display("I2s_tx: 3.125 MHz BCLK / 48.828 kHz LRCK makes it ready");
        RunClk = 1'b1;
        repeat (400) @(posedge I_Clk);      // 4 us，足够过一次 1 ms 节拍
        chk(O_Ready, 1);

        ChkEn = 1'b1;
        repeat (22000) @(posedge I_Clk);    // 220 us，约 21 个半帧
        ChkEn = 1'b0;
        CheckCnt = CheckCnt + 1;
        if (FrameCnt < 10) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: only %0d frames captured", FrameCnt);
        end
        $display("I2s_tx: one O_SampleReq per full frame (%0d half frames, %0d requests)",
                 FrameCnt, ReqCnt);
        CheckCnt = CheckCnt + 1;
        if ((ReqCnt < (FrameCnt / 2)) || (ReqCnt > ((FrameCnt / 2) + 1))) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: %0d requests for %0d half frames", ReqCnt, FrameCnt);
        end

        // ---------------- 3. 停时钟：失锁静音 ----------------
        $display("I2s_tx: stopping BCLK drops Ready and forces SDATA low");
        RunClk = 1'b0;
        repeat (2000) @(posedge I_Clk);     // 20 us，远超一个节拍
        chk(O_Ready, 0);
        chk(O_Sdata, 0);

        // ---------------- 4. 时钟回来，重新出帧 ----------------
        $display("I2s_tx: BCLK returning brings Ready back and frames resume");
        FrameCnt = 0;
        RunClk   = 1'b1;
        repeat (400) @(posedge I_Clk);
        chk(O_Ready, 1);
        repeat (12000) @(posedge I_Clk);
        CheckCnt = CheckCnt + 1;
        if (FrameCnt < 5) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: only %0d frames after restart", FrameCnt);
        end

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