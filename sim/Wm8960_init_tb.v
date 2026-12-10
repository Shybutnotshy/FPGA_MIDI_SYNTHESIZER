`timescale 1ns / 1ps

// SHYqwq 26.12.09
// Module Name: Wm8960_init_tb
//
// 初始化表逐条比对（18 条）：软复位、R25 VREF、R52-R55 PLL、R26 先开 PLL、R4/R8/R7/R9、
// R2/R3 音量、R34/R37 DAC 进输出混音、R47 输出混音器使能、R26 开 DAC/耳机、R5 解静音；
// PLL 等待按 1 ms 节拍数；NACK 先整表重来（最多 3 次），三次都失败才报 O_Err。
// I2C 主机用寄存器级 BFM 顶替：看到 O_Start 就收下 O_Reg/O_Data，几个周期后回 I_Done/I_Ack。
// 延时参数在这里改小（4 / 2 / 5 / 3 个节拍），节拍由 tb 自己灌，不真跑毫秒。
//
// Re: 26.12.10  WORKREPORT005_Q2：多一条 C_PWR_MS 上电等待，耳机音量 0x179 -> 0x170（-9 dB）
// Re: 26.12.10  WORKREPORT005_A4：音量按用户下板试听后定的档位改成 0x16A（-15 dB）；
//               本轮新增的 C_DAC_DIAG 默认 0，表值不变（诊断用的 1/2 档不在这里覆盖）
// Re: 26.12.09  WORKREPORT005：表从 15 条加到 18 条（补 R34/R37/R47），加"一次 NACK 重试能过"
//             与"连续 NACK 三次才报错"两个用例
//

module Wm8960_init_tb;

    reg        I_Clk;
    reg        I_Rst;
    reg        I_Start;
    reg        I_TickMs;
    wire       O_Busy;
    wire       O_Done;
    wire       O_Err;
    wire       O_Start;
    wire [6:0] O_Reg;
    wire [8:0] O_Data;
    reg        I_Done;
    reg        I_Ack;

    integer CheckCnt;
    integer FailCnt;
    integer Cnt;
    integer WaitTicks;
    integer i;
    integer t;

    reg [6:0] GotReg  [0:63];
    reg [8:0] GotData [0:63];
    reg [6:0] ExpReg  [0:31];
    reg [8:0] ExpData [0:31];
    reg [0:63] AckPlan;      // 每位写一次的应答计划，1 = ACK

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    // 1 ms 节拍：这里 500 ns 一个、只高 1 拍，只用来数延时，不代表真实毫秒
    initial begin
        I_TickMs = 1'b0;
        forever begin
            #500 I_TickMs = 1'b1;
            #10  I_TickMs = 1'b0;
        end
    end

    Wm8960_init #(
        .C_PWR_MS (8'd4),
        .C_RST_MS (8'd2),
        .C_PLL_MS (8'd5),
        .C_UNM_MS (8'd3),
        .C_RT_MS  (8'd2),
        .C_TRY    (3'd3)
    ) u_dut (
        .I_Clk   (I_Clk),
        .I_Rst   (I_Rst),
        .I_Start (I_Start),
        .I_TickMs(I_TickMs),
        .O_Busy  (O_Busy),
        .O_Done  (O_Done),
        .O_Err   (O_Err),
        .O_Start (O_Start),
        .O_Reg   (O_Reg),
        .O_Data  (O_Data),
        .I_Done  (I_Done),
        .I_Ack   (I_Ack)
    );

    // ---------------- I2C 主机 BFM ----------------
    reg [2:0] RspState;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            RspState <= 3'd0;
            I_Done   <= 1'b0;
            I_Ack    <= 1'b1;
            Cnt      <= 0;
        end else begin
            I_Done <= 1'b0;
            case (RspState)
                3'd0: if (O_Start === 1'b1) begin
                    GotReg[Cnt]  <= O_Reg;
                    GotData[Cnt] <= O_Data;
                    RspState     <= 3'd1;
                end
                3'd1: RspState <= 3'd2;
                3'd2: begin
                    I_Done   <= 1'b1;
                    I_Ack    <= AckPlan[Cnt];
                    RspState <= 3'd3;
                end
                default: begin
                    RspState <= 3'd0;
                    Cnt      <= Cnt + 1;
                end
            endcase
        end
    end

    // 只数真正被延时逻辑消耗掉的节拍（S_WAIT 且 Dly != 0），总数应等于三处延时之和
    always @(posedge I_Clk) begin
        if (!I_Rst && I_TickMs && (u_dut.State === 3'd1) && (u_dut.Dly != 8'd0)) WaitTicks <= WaitTicks + 1;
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

    task load_table;
        begin
            ExpReg[0]  = 7'h0F; ExpData[0]  = 9'h000;   // 软复位
            ExpReg[1]  = 7'h19; ExpData[1]  = 9'h1C0;   // R25 VREF + VMIDSEL
            ExpReg[2]  = 7'h34; ExpData[2]  = 9'h038;   // R52 SDM=1 / PRESCALE=1 / N=8
            ExpReg[3]  = 7'h35; ExpData[3]  = 9'h055;   // R53
            ExpReg[4]  = 7'h36; ExpData[4]  = 9'h055;   // R54
            ExpReg[5]  = 7'h37; ExpData[5]  = 9'h055;   // R55
            ExpReg[6]  = 7'h1A; ExpData[6]  = 9'h001;   // R26 PLL_EN
            ExpReg[7]  = 7'h04; ExpData[7]  = 9'h005;   // R4 CLKSEL=PLL / SYSCLKDIV=/2
            ExpReg[8]  = 7'h08; ExpData[8]  = 9'h1C4;   // R8 BCLKDIV=4
            ExpReg[9]  = 7'h07; ExpData[9]  = 9'h042;   // R7 master 16 bit I2S
            ExpReg[10] = 7'h09; ExpData[10] = 9'h040;   // R9 ALRCGPIO
            ExpReg[11] = 7'h02; ExpData[11] = 9'h16A;   // R2 -15 dB
            ExpReg[12] = 7'h03; ExpData[12] = 9'h16A;   // R3 -15 dB
            ExpReg[13] = 7'h22; ExpData[13] = 9'h100;   // R34 LD2LO：DAC 进左输出混音
            ExpReg[14] = 7'h25; ExpData[14] = 9'h100;   // R37 RD2RO：DAC 进右输出混音
            ExpReg[15] = 7'h2F; ExpData[15] = 9'h00C;   // R47 LOMIX + ROMIX
            ExpReg[16] = 7'h1A; ExpData[16] = 9'h1E1;   // R26 DAC/LOUT1/ROUT1
            ExpReg[17] = 7'h05; ExpData[17] = 9'h000;   // R5 解静音
        end
    endtask

    task do_reset;
        begin
            I_Rst   = 1'b1;
            I_Start = 1'b0;
            repeat (4) @(posedge I_Clk);
            I_Rst   = 1'b0;
            repeat (4) @(posedge I_Clk);
        end
    endtask

    // 启动一次初始化，等 Done 或 Err
    task run_init;
        input integer expect_err;
        begin
            @(posedge I_Clk);
            I_Start = 1'b1;
            t = 0;
            while ((O_Done !== 1'b1) && (O_Err !== 1'b1) && (t < 20000)) begin
                @(posedge I_Clk);
                t = t + 1;
            end
            CheckCnt = CheckCnt + 1;
            if (t >= 20000) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: init never finished");
            end
            I_Start = 1'b0;
            repeat (4) @(posedge I_Clk);
        end
    endtask

    // 把 Got[base .. base+17] 和期望表逐条比
    task cmp_table;
        input integer base;
        integer j;
        begin
            for (j = 0; j < 18; j = j + 1) begin
                CheckCnt = CheckCnt + 1;
                if ((GotReg[base + j] !== ExpReg[j]) || (GotData[base + j] !== ExpData[j])) begin
                    FailCnt = FailCnt + 1;
                    $display("   FAIL: write %0d = R%02h/%03h, expect R%02h/%03h",
                             base + j, GotReg[base + j], GotData[base + j], ExpReg[j], ExpData[j]);
                end
            end
        end
    endtask

    initial begin
        CheckCnt  = 0;
        FailCnt   = 0;
        Cnt       = 0;
        WaitTicks = 0;
        I_Rst     = 1'b1;
        I_Start   = 1'b0;
        I_Done    = 1'b0;
        I_Ack     = 1'b1;
        AckPlan   = {64{1'b1}};
        load_table;

        do_reset;

        $display("Wm8960_init: idle means no start, no done, no error");
        chk(O_Start, 0);
        chk(O_Done, 0);
        chk(O_Err, 0);
        chk(O_Busy, 0);

        // ---------------- 1. 正常走完整张表 ----------------
        $display("Wm8960_init: 18 register writes in order");
        Cnt       = 0;
        WaitTicks = 0;
        run_init(0);
        chk(O_Done, 1);
        chk(O_Err, 0);
        chk(O_Busy, 0);
        chk(Cnt, 18);
        // O_Done 是电平（保持到复位），多等几拍还在
        repeat (10) @(posedge I_Clk);
        chk(O_Done, 1);
        cmp_table(0);

        $display("Wm8960_init: the four delays consume 4 + 2 + 5 + 3 millisecond ticks");
        chk(WaitTicks, 14);

        // 关键寄存器单独再点一遍，失败时好定位
        $display("Wm8960_init: PLL is fractional mode with K = 1/3");
        chk(GotReg[2], 7'h34);  chk(GotData[2], 9'h038);
        chk(GotData[3], 9'h055); chk(GotData[4], 9'h055); chk(GotData[5], 9'h055);
        $display("Wm8960_init: ALRCGPIO is set so ADCLRC does not fight the WS line");
        chk(GotReg[10], 7'h09); chk(GotData[10], 9'h040);
        $display("Wm8960_init: DAC reaches the output mixers and both mixers are enabled");
        chk(GotReg[13], 7'h22); chk(GotData[13], 9'h100);
        chk(GotReg[14], 7'h25); chk(GotData[14], 9'h100);
        chk(GotReg[15], 7'h2F); chk(GotData[15], 9'h00C);
        $display("Wm8960_init: the last write unmutes the DAC");
        chk(GotReg[17], 7'h05); chk(GotData[17], 9'h000);

        // ---------------- 2. 中途 NACK：整表重来一次就过 ----------------
        $display("Wm8960_init: one NACK at write 9 restarts the whole table and still succeeds");
        do_reset;
        AckPlan   = {64{1'b1}};
        AckPlan[9] = 1'b0;        // R7 主机模式那条不应答
        Cnt       = 0;
        WaitTicks = 0;
        run_init(0);
        chk(O_Err, 0);
        chk(O_Done, 1);
        chk(Cnt, 28);             // 第一次 0..9 十次 + 重来 18 次
        cmp_table(10);            // 重来那一遍必须还是同一张表
        chk(WaitTicks, 25);       // 第一次 4+2+5，重来那一遍 4+2+5+3

        // ---------------- 3. 一直 NACK：三次之后才报错 ----------------
        $display("Wm8960_init: three failed attempts raise O_Err and stop");
        do_reset;
        AckPlan = {64{1'b0}};
        Cnt     = 0;
        run_init(1);
        chk(O_Err, 1);
        chk(O_Done, 0);
        chk(Cnt, 3);              // 每次都在第一条就失败
        $display("Wm8960_init: no further start after the error");
        t = 0;
        for (i = 0; i < 2000; i = i + 1) begin
            @(posedge I_Clk);
            if (O_Start === 1'b1) t = t + 1;
        end
        chk(t, 0);
        chk(O_Busy, 0);

        // ---------------- 4. 复位后可以重来 ----------------
        $display("Wm8960_init: reset clears the error and the table runs again");
        AckPlan = {64{1'b1}};
        do_reset;
        Cnt     = 0;
        WaitTicks = 0;
        run_init(0);
        chk(O_Done, 1);
        chk(O_Err, 0);
        chk(Cnt, 18);
        cmp_table(0);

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