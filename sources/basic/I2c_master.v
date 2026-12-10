// SHYqwq 26.12.09
// Module Name: I2c_master
//
// 单主 I2C 写主机：START -> 7 bit 地址 + W -> 两个数据字节 -> STOP
// WM8960 的寄存器是 9 bit，所以一次写两字节：Byte1 = {Reg[6:0], Data[8]}，Byte2 = Data[7:0]
// SCL/SDA 都是开漏：写 1'b0 拉低、写 1'bz 释放（模块上已有 10 k 上拉）
//
// 位时序（每个 SCL 周期 2 x C_HALF 拍，默认 100 kHz）：
//   高相位 C_HALF 拍 -> 拉低 SCL，SDA 保持
//   低相位前半 C_HOLD（= C_HALF/4）拍：SDA 仍保持，给下降沿留出时间
//   低相位后半 C_DATA（= C_HALF - C_HOLD）拍：这里才换 SDA，下一位在高相位前有 3/4 个
//   半周期（3.75 us）的建立时间
// 这一条是 WORKREPORT005_Q2 的根因修正：原来 SCL 下降和 SDA 换位写在同一个时钟沿，
// 两根线同时变，从机可能把 SDA 的跳变仍当成 SCL 高电平期间的 START/STOP，于是同一张表
// 忽而全 ACK、忽而全 NACK（表现为"按很多次复位才亮一次 LED13"）。
// 另外两条：ACK 在 SCL 高相位中点采样（原来在末尾采），STOP 之后保持 C_HALF 拍总线空闲
// 再允许下一次 START（tBUF >= 4.7 us）——原来 STOP 后 3 拍就发 START，从机也认不出。
//
// 总线恢复：起传输前若 SDA/SCL 不是双高，先放开 SDA、打 9 个 SCL 把从机没发完的字节读完，
// 再发 STOP，确认 SDA 真的回到高才重新 START；仍被按死就报 O_Err 交给上层重试。
// 超时：一次传输超过 C_TMO 拍就中止；SCL 释放后一个高相位内没有回读到高电平也立即中止，
// 不把"时钟被按死"误判成从机 NACK。
//
// Re: 26.12.09  WORKREPORT005：加总线恢复（SDA 被从机拉死时先 9 个 SCL + STOP 再起传输）
// Re: 26.12.10  WORKREPORT005_Q2：SCL 先降、SDA 延后 C_HOLD 拍换位；ACK 改中点采样；
//              STOP 后加 C_HALF 拍总线空闲；SCL 回读失败单独判错
//

module I2c_master #(
    parameter [15:0] C_HALF = 16'd500,        // SCL 半周期拍数，500 拍 = 5 us（100 kHz）
    parameter [31:0] C_TMO  = 32'd100000      // 单次传输超时拍数，默认 1 ms
)(
    input        I_Clk,
    input        I_Rst,        // 同步复位，高有效
    input        I_Start,      // 单拍启动，只在总线空闲时受理
    input  [6:0] I_Addr,       // 7 bit 从机地址
    input  [6:0] I_Reg,        // 7 bit 寄存器地址
    input  [8:0] I_Data,       // 9 bit 寄存器数据
    output       O_Busy,       // 传输中
    output       O_Done,       // 传输结束，单拍
    output       O_Ack,        // 三个应答位全 ACK 才为 1，与 O_Done 同拍有效
    output       O_Err,        // 超时 / 总线按死 / SCL 不回高，保持到下一次 I_Start
    inout        IO_Scl,
    inout        IO_Sda
);

    // 位序号：0..7 地址字节，8 应答；9..16 数据字节 1，17 应答；18..25 数据字节 2，26 应答
    localparam [4:0] C_LAST = 5'd26;

    localparam [3:0] S_IDLE  = 4'd0;
    localparam [3:0] S_START = 4'd1;   // SCL 高、SDA 低（START 条件）保持一个半周期
    localparam [3:0] S_HOLD  = 4'd2;   // SCL 低，SDA 保持，等 C_HOLD
    localparam [3:0] S_DATA  = 4'd3;   // SCL 低，SDA 已换好，等 C_DATA
    localparam [3:0] S_HIGH  = 4'd4;   // SCL 高，数据稳定，中点采 ACK
    localparam [3:0] S_STOP  = 4'd5;   // 4'd5 保留：STOP 的高相位现在由 S_HIGH + StopPend 走
    localparam [3:0] S_BUF   = 4'd6;   // 双高总线空闲，等 tBUF
    localparam [3:0] S_RECL  = 4'd7;   // 恢复：SCL 低相位
    localparam [3:0] S_RECH  = 4'd8;   // 恢复：SCL 高相位

    // 低相位拆成两段：前 1/4 不换 SDA，后 3/4 才换
    localparam [15:0] C_HOLD = C_HALF >> 2;
    localparam [15:0] C_DATA = C_HALF - C_HOLD;

    reg  [3:0]  State;
    reg  [4:0]  Idx;         // 当前发送的位序号
    reg  [23:0] Shift;       // {地址字节, 数据字节 1, 数据字节 2}
    reg  [15:0] Div;         // 当前相位内的拍数
    reg  [31:0] Tmo;
    reg  [3:0]  RecCnt;      // 恢复脉冲计数，0..8 共 9 个
    reg         StopPend;    // 1 = 这一轮结束后发 STOP
    reg         AftStop;     // 1 = STOP 之后接着重新发 START（恢复用）
    reg         SclO;        // 1 = 释放（高），0 = 拉低
    reg         SdaO;
    reg         DoneR;
    reg         AckR;
    reg         ErrR;

    reg  [1:0]  SdaSync;
    reg  [1:0]  SclSync;
    wire        W_Sda = SdaSync[1];
    wire        W_Scl = SclSync[1];

    wire W_Tick    = (Div == C_HALF  - 16'd1);   // 高相位满
    wire W_Quarter = (Div == C_HOLD  - 16'd1);   // 低相位前 1/4 满
    wire W_DataLen = (Div == C_DATA  - 16'd1);   // 低相位后 3/4 满
    wire W_AckMid  = (Div == (C_HALF >> 1) - 16'd1);
    wire W_AckBt   = (Idx == 5'd8) || (Idx == 5'd17) || (Idx == 5'd26);

    // SDA / SCL 两级同步：应答位与总线空闲判断都用同步后的值
    // 复位时先按"总线空闲"装载，避免复位后误判总线卡死
    always @(posedge I_Clk) begin
        if (I_Rst) begin
            SdaSync <= 2'b11;
            SclSync <= 2'b11;
        end else begin
            SdaSync <= {SdaSync[0], IO_Sda};
            SclSync <= {SclSync[0], IO_Scl};
        end
    end

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            State    <= S_IDLE;
            Idx      <= 5'd0;
            Shift    <= 24'd0;
            Div      <= 16'd0;
            Tmo      <= 32'd0;
            RecCnt   <= 4'd0;
            StopPend <= 1'b0;
            AftStop  <= 1'b0;
            SclO     <= 1'b1;
            SdaO     <= 1'b1;
            DoneR    <= 1'b0;
            AckR     <= 1'b1;
            ErrR     <= 1'b0;
        end else begin
            DoneR <= 1'b0;
            Div   <= Div + 16'd1;

            // 超时：只在传输中计时
            if (State == S_IDLE) Tmo <= 32'd0;
            else if (Tmo != C_TMO) Tmo <= Tmo + 32'd1;

            if ((State != S_IDLE) && (Tmo == C_TMO)) begin
                // 超时：放开两根线，报错回空闲
                State    <= S_IDLE;
                SclO     <= 1'b1;
                SdaO     <= 1'b1;
                DoneR    <= 1'b1;
                AckR     <= 1'b0;
                ErrR     <= 1'b1;
                StopPend <= 1'b0;
                AftStop  <= 1'b0;
            end else begin
                case (State)
                    S_IDLE: begin
                        SclO <= 1'b1;
                        SdaO <= 1'b1;
                        if (I_Start) begin
                            Shift    <= {I_Addr, 1'b0, I_Reg, I_Data};
                            Idx      <= 5'd0;
                            AckR     <= 1'b1;
                            ErrR     <= 1'b0;
                            Div      <= 16'd0;
                            Tmo      <= 32'd0;
                            StopPend <= 1'b0;
                            if (W_Sda && W_Scl) begin
                                SdaO  <= 1'b0;      // SCL 高时 SDA 下降 = START
                                State <= S_START;
                            end else begin
                                SdaO    <= 1'b1;    // 总线不空闲：先做恢复
                                SclO    <= 1'b1;
                                RecCnt  <= 4'd0;
                                AftStop <= 1'b1;
                                State   <= S_RECL;
                            end
                        end
                    end

                    // START 条件保持一个高半周期，然后 SCL 下降（SDA 不动）
                    S_START: if (W_Tick) begin
                        SclO  <= 1'b0;
                        Div   <= 16'd0;
                        State <= S_HOLD;
                    end

                    // SCL 低：前 1/4 拍两根线都不动，之后才换 SDA
                    S_HOLD: if (W_Quarter) begin
                        if (StopPend) SdaO <= 1'b0;       // STOP 准备：SCL 低时先拉低 SDA
                        else          SdaO <= W_AckBt ? 1'b1 : Shift[23];
                        Div   <= 16'd0;
                        State <= S_DATA;
                    end

                    // SCL 低：SDA 已经稳定，再等 3/4 个半周期才抬高 SCL
                    S_DATA: if (W_DataLen) begin
                        SclO  <= 1'b1;
                        Div   <= 16'd0;
                        State <= S_HIGH;
                    end

                    // SCL 高：数据稳定；应答位在正中间采样
                    S_HIGH: begin
                        if (StopPend) begin
                            // STOP：SCL 保持高，SDA 上升（这一拍绝不能同时降 SCL）
                            if (W_Tick) begin
                                SdaO     <= 1'b1;
                                StopPend <= 1'b0;
                                Div      <= 16'd0;
                                State    <= S_BUF;
                            end
                        end else begin
                            if (W_AckBt && W_AckMid) AckR <= AckR & ~W_Sda;
                            if (W_Tick) begin
                                SclO <= 1'b0;             // 先降 SCL，SDA 这一拍不动
                                Div  <= 16'd0;
                                if (!W_Scl) begin
                                    // 放开 SCL 一整段高相位还给不到高：时钟被按死，立即报错
                                    State    <= S_IDLE;
                                    SclO     <= 1'b1;
                                    SdaO     <= 1'b1;
                                    DoneR    <= 1'b1;
                                    AckR     <= 1'b0;
                                    ErrR     <= 1'b1;
                                    AftStop  <= 1'b0;
                                end else if (Idx == C_LAST) begin
                                    StopPend <= 1'b1;     // 最后一位收完，下一轮发 STOP
                                    State    <= S_HOLD;
                                end else begin
                                    if (!W_AckBt) Shift <= {Shift[22:0], 1'b0};
                                    Idx   <= Idx + 5'd1;
                                    State <= S_HOLD;
                                end
                            end
                        end
                    end

                    // STOP 之后的空闲：保持双高至少 C_HALF 拍（tBUF >= 4.7 us）
                    S_BUF: if (W_Tick) begin
                        Div <= 16'd0;
                        if (AftStop) begin
                            AftStop <= 1'b0;
                            if (W_Sda) begin
                                SdaO  <= 1'b0;            // 总线真的回到了高，重新 START
                                State <= S_START;
                            end else begin
                                // 恢复之后 SDA 还被按死：报错让上层重试
                                State <= S_IDLE;
                                SdaO  <= 1'b1;
                                DoneR <= 1'b1;
                                AckR  <= 1'b0;
                                ErrR  <= 1'b1;
                            end
                        end else begin
                            State <= S_IDLE;
                            DoneR <= 1'b1;
                        end
                    end

                    // ---------------- 总线恢复：9 个 SCL 脉冲 + STOP ----------------
                    S_RECL: begin
                        SclO <= 1'b0;
                        SdaO <= 1'b1;                     // 放开 SDA，让从机把字节吐完
                        if (W_Tick) begin
                            SclO  <= 1'b1;
                            Div   <= 16'd0;
                            State <= S_RECH;
                        end
                    end
                    S_RECH: if (W_Tick) begin
                        if (RecCnt == 4'd8) begin
                            SclO     <= 1'b0;             // 恢复完，准备发 STOP
                            StopPend <= 1'b1;
                            Div      <= 16'd0;
                            State    <= S_HOLD;
                        end else begin
                            RecCnt <= RecCnt + 4'd1;
                            SclO   <= 1'b0;
                            Div    <= 16'd0;
                            State  <= S_RECL;
                        end
                    end

                    default: State <= S_IDLE;
                endcase
            end
        end
    end

    assign IO_Scl = SclO ? 1'bz : 1'b0;
    assign IO_Sda = SdaO ? 1'bz : 1'b0;

    assign O_Busy = (State != S_IDLE);
    assign O_Done = DoneR;
    assign O_Ack  = AckR;
    assign O_Err  = ErrR;

endmodule
