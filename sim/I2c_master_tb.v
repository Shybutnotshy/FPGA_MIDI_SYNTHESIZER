`timescale 1ns / 1ps

// SHYqwq 26.12.09
// Module Name: I2c_master_tb
//
// 100 kHz 单主 I2C 写：START/STOP、0x34 写地址、两字节顺序（Byte1 = {Reg, Data[8]}）、
// ACK/NACK、O_Done 单拍、SCL 周期 10 us、SCL/SDA 只出现 0 或高阻、传输结束后总线回到空闲。
// 从机 BFM 挂在开漏总线上（pull1 上拉 + 强 0），按位收三个字节并在第 9 个时钟拉低 SDA 应答。
//
// Re: 26.12.09  WORKREPORT005：加总线恢复用例——从机把 SDA 按死时，主机先打 9 个 SCL 再发 STOP，
//             然后才发 START，整次传输的 SCL 上升沿数 = 9（恢复）+ 27（三位）= 36
// Re: 26.12.10  WORKREPORT005_Q2：加三条时序不变量——SCL 高时 SDA 只在 START/STOP 变、
//             SCL 拉低后至少 1 us 才碰 SDA、STOP 到下一次 START 至少 4.7 us（tBUF）
//

module I2c_master_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         I_Start;
    reg  [6:0]  I_Addr;
    reg  [6:0]  I_Reg;
    reg  [8:0]  I_Data;
    wire        O_Busy;
    wire        O_Done;
    wire        O_Ack;
    wire        O_Err;
    wire        IO_Scl;
    wire        IO_Sda;

    integer CheckCnt;
    integer FailCnt;
    integer DoneCnt;
    integer BusySeen;
    integer BadLevel;
    integer bi;
    integer bk;      // 从机 BFM 自己的位计数，不能和 one_write 的 k 共用
    integer k;
    integer T1;
    integer T2;
    integer SclPeriod;
    integer SclHigh;
    integer RecPulse;
    time    TRise;
    time    THigh;

    reg [7:0] RxByte [0:2];
    reg [7:0] Sh;
    reg       SlaveAck;     // 1 = 应答复用；0 = 每个字节都 NACK
    reg       SlaveSda;

    // 总线恢复用例用：从机把 SDA 按在低电平（模拟上一次传输被复位打断）
    reg       JamSda;

    // WORKREPORT005_Q2 的时序不变量：直接看 DUT 的两个开漏寄存器
    time      T_FallM;      // 主机把 SCL 拉低的时刻
    time      T_Stop;       // 最近一次 STOP 的时刻
    time      GapBuf;
    time      MinGap;       // STOP -> 下一次 START 的最小间隔
    reg       SclOD;
    reg       SdaOD;
    integer   BadSdaHigh;   // SCL 高时 SDA 自己变（START/STOP 之外）
    integer   BadHd;        // SCL 拉低后不到 1 us 就换 SDA

    // 开漏总线：模块侧 10 k 上拉（这里用 pull1 模拟），从机只会拉低
    assign (pull1, pull0) IO_Scl = 1'b1;
    assign (pull1, pull0) IO_Sda = 1'b1;
    assign IO_Sda = (SlaveSda || JamSda) ? 1'b0 : 1'bz;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;



    I2c_master u_dut (
        .I_Clk  (I_Clk),
        .I_Rst  (I_Rst),
        .I_Start(I_Start),
        .I_Addr (I_Addr),
        .I_Reg  (I_Reg),
        .I_Data (I_Data),
        .O_Busy (O_Busy),
        .O_Done (O_Done),
        .O_Ack  (O_Ack),
        .O_Err  (O_Err),
        .IO_Scl (IO_Scl),
        .IO_Sda (IO_Sda)
    );

    // ---------------- 从机 BFM ----------------
    // 只在 SCL 高时看到 SDA 下降才认 START，随后 3 个字节各 8 位 + 1 个应答位
    // JamSda 期间总线是被按死的，这时出现的下降沿不是 START，跳过
    initial begin
        SlaveSda = 1'b0;
        SlaveAck = 1'b1;
        forever begin
            @(negedge IO_Sda);
            if ((IO_Scl === 1'b1) && (JamSda !== 1'b1)) begin
                for (bi = 0; bi < 3; bi = bi + 1) begin
                    Sh = 8'h00;
                    for (bk = 0; bk < 8; bk = bk + 1) begin
                        @(posedge IO_Scl);
                        if ((bi == 0) && (bk == 0)) T1 = $time;   // 地址字节第 1 个上升沿
                        if ((bi == 0) && (bk == 1)) T2 = $time;   // 第 2 个上升沿
                        #1 Sh = {Sh[6:0], IO_Sda};
                    end
                    @(negedge IO_Scl);                       // 应答位低相位：从机拉低
                    if (SlaveAck) SlaveSda = 1'b1;
                    @(negedge IO_Scl);                       // 应答位结束，放开
                    SlaveSda = 1'b0;
                    RxByte[bi] = Sh;
                end
                // STOP 之后总线回到双高；这里等双高就行（放开 SDA 与 STOP 之间可能有沿）
                wait ((IO_Sda === 1'b1) && (IO_Scl === 1'b1));
            end
        end
    end

    // 1) SCL 高时 SDA 只允许两种情况：START（1->0）和 STOP（0->1）
    // 2) SCL 拉低后至少 1000 ns 不碰 SDA（C_HOLD = 125 拍 = 1250 ns）
    // 3) STOP 到下一次 START 的间隔不小于 4700 ns（tBUF）
    always @(posedge I_Clk) begin
        if (!I_Rst) begin
            if (SclOD && !u_dut.SclO) T_FallM = $time;
            if (u_dut.SdaO !== SdaOD) begin
                if (u_dut.SclO === 1'b1) begin
                    if (SdaOD && !u_dut.SdaO) begin
                        if (T_Stop != 0) begin
                            GapBuf = $time - T_Stop;
                            if (GapBuf < MinGap) MinGap = GapBuf;
                        end
                    end else if (!SdaOD && u_dut.SdaO) begin
                        T_Stop = $time;
                    end else begin
                        BadSdaHigh = BadSdaHigh + 1;
                    end
                end else if (($time - T_FallM) < 1000) begin
                    BadHd = BadHd + 1;
                end
            end
        end
        SclOD <= u_dut.SclO;
        SdaOD <= u_dut.SdaO;
    end

    // 传输期间逐拍检查：开漏总线上不能出现 X（X = 主机与从机同时强驱动）
    always @(posedge I_Clk) begin
        if (!I_Rst) begin
            if ((IO_Scl === 1'bx) || (IO_Sda === 1'bx)) BadLevel = BadLevel + 1;
        end
        if (O_Busy) BusySeen = BusySeen + 1;
        if (O_Done) DoneCnt = DoneCnt + 1;
    end

    // SCL 高电平宽度：上升沿到下一个下降沿
    always @(posedge IO_Scl) TRise = $time;
    always @(negedge IO_Scl) THigh = $time - TRise;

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

    task do_reset;
        begin
            I_Rst = 1'b1;
            I_Start = 1'b0;
            repeat (4) @(posedge I_Clk);
            I_Rst = 1'b0;
            repeat (4) @(posedge I_Clk);
        end
    endtask

    // 发起一次写，等 O_Done；返回时 O_Ack 已经稳定
    task one_write;
        input [6:0] reg_a;
        input [8:0] dat;
        begin
            @(posedge I_Clk);
            I_Reg  = reg_a;
            I_Data = dat;
            I_Start = 1'b1;
            @(posedge I_Clk);
            I_Start = 1'b0;
            k = 0;
            while ((O_Done !== 1'b1) && (k < 200000)) begin
                @(posedge I_Clk);
                k = k + 1;
            end
            CheckCnt = CheckCnt + 1;
            if (k >= 200000) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: no O_Done within 2 ms");
            end
            repeat (2) @(posedge I_Clk);   // 等状态机真的回到 IDLE，O_Busy 才落
            #1;
        end
    endtask

    initial begin
        CheckCnt = 0;
        FailCnt  = 0;
        DoneCnt  = 0;
        BusySeen = 0;
        BadLevel = 0;
        I_Addr   = 7'h1A;
        I_Reg    = 7'h00;
        I_Data   = 9'h000;
        I_Rst    = 1'b1;
        I_Start  = 1'b0;
        SlaveAck = 1'b1;
        JamSda   = 1'b0;
        RecPulse = 0;
        T_FallM  = 0;
        T_Stop   = 0;
        MinGap   = 1000000;
        SclOD    = 1'b1;
        SdaOD    = 1'b1;
        BadSdaHigh = 0;
        BadHd    = 0;

        do_reset;
        #1000;

        $display("I2c_master: bus is idle high after reset");
        chk(IO_Scl, 1);
        chk(IO_Sda, 1);
        chk(O_Busy, 0);
        chk(O_Err, 0);

        // ---------------- 1. 一次正常写：R52 = 0x038 ----------------
        $display("I2c_master: writes R52 = 0x038 as 34 / 68 / 38 with ACKs");
        DoneCnt = 0;
        BusySeen = 0;
        one_write(7'h34, 9'h038);
        chk(RxByte[0], 8'h34);      // 写地址 0x34
        chk(RxByte[1], 8'h68);      // {Reg[6:0], Data[8]} = {0x34, 0}
        chk(RxByte[2], 8'h38);      // Data[7:0]
        chk(O_Ack, 1);
        chk(O_Err, 0);
        chk(DoneCnt, 1);            // O_Done 只有一拍
        CheckCnt = CheckCnt + 1;
        if (BusySeen < 100) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: O_Busy only seen %0d cycles", BusySeen);
        end
        $display("I2c_master: bus returns to idle after STOP");
        chk(IO_Scl, 1);
        chk(IO_Sda, 1);
        chk(O_Busy, 0);

        // ---------------- 2. 9 bit 数据的最高位走 Byte1 的最低位 ----------------
        $display("I2c_master: R26 = 0x1E1 splits into 35 / E1");
        one_write(7'h1A, 9'h1E1);
        chk(RxByte[0], 8'h34);
        chk(RxByte[1], 8'h35);      // {0x1A, 1}
        chk(RxByte[2], 8'hE1);
        chk(O_Ack, 1);

        // ---------------- 3. SCL 100 kHz ----------------
        SclPeriod = T2 - T1;
        SclHigh   = THigh;
        $display("I2c_master: SCL period = %0d ns, high = %0d ns", SclPeriod, SclHigh);
        chk(SclPeriod, 10000);      // C_HALF = 500 拍 = 5 us
        CheckCnt = CheckCnt + 1;
        if ((SclHigh < 4900) || (SclHigh > 5100)) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: SCL high = %0d ns, expect 5000", SclHigh);
        end

        // ---------------- 4. NACK ----------------
        $display("I2c_master: a NACKing slave makes O_Ack 0 but still finishes");
        SlaveAck = 1'b0;
        DoneCnt = 0;
        one_write(7'h1A, 9'h1E1);
        chk(O_Ack, 0);
        chk(O_Err, 0);
        chk(DoneCnt, 1);
        chk(IO_Scl, 1);
        chk(IO_Sda, 1);
        SlaveAck = 1'b1;

        // ---------------- 5. 连写两笔，Err 不残留 ----------------
        $display("I2c_master: two more writes after NACK keep O_Ack 1 and O_Err 0");
        one_write(7'h0F, 9'h000);
        chk(RxByte[1], 8'h1E);      // {0x0F, 0}
        chk(O_Ack, 1);
        one_write(7'h05, 9'h000);
        chk(RxByte[1], 8'h0A);      // {0x05, 0}
        chk(O_Ack, 1);
        chk(O_Err, 0);

        // ---------------- 6. 总线恢复：从机把 SDA 按死 ----------------
        // 主机应该先 9 个 SCL 把从机没发完的字节读完、发 STOP，然后才重新 START。
        // 从机 BFM 在 JamSda 撤掉时才认 START，所以这里还能验到三个字节收对了。
        $display("I2c_master: a stuck SDA costs 9 extra SCL pulses and the write still lands");
        JamSda   = 1'b1;
        RecPulse = 0;
        repeat (8) @(posedge I_Clk);          // 让 SDA 的同步链看到低电平
        chk(IO_Sda, 0);

        fork
            one_write(7'h22, 9'h100);
            begin
                while (RecPulse < 9) begin
                    @(posedge IO_Scl);
                    RecPulse = RecPulse + 1;
                end
                @(posedge I_Clk);
                JamSda = 1'b0;                // 第 9 个恢复脉冲之后放开 SDA
            end
        join


        chk(RecPulse, 9);                     // 恢复正好 9 个脉冲
        chk(RxByte[0], 8'h34);
        chk(RxByte[1], 8'h45);                // {0x22, 1}
        chk(RxByte[2], 8'h00);
        chk(O_Ack, 1);
        chk(IO_Scl, 1);
        chk(IO_Sda, 1);

        $display("I2c_master: SCL/SDA never show a strong 1 while driving");
        chk(BadLevel, 0);

        $display("I2c_master: SDA only moves while SCL is low, or as START/STOP");
        chk(BadSdaHigh, 0);
        $display("I2c_master: SDA keeps at least 1 us after SCL falls");
        chk(BadHd, 0);
        $display("I2c_master: STOP to next START gap = %0d ns (>= 4700)", MinGap);
        CheckCnt = CheckCnt + 1;
        if (MinGap < 4700) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: min STOP-START gap %0d ns", MinGap);
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #5000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
