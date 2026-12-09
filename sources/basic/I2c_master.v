// SHYqwq 26.12.09
// Module Name: I2c_master
//
// 单主 I2C 写主机：START -> 7 bit 地址 + W -> 两个数据字节 -> STOP
// WM8960 的寄存器是 9 bit，所以一次写两字节：Byte1 = {Reg[6:0], Data[8]}，Byte2 = Data[7:0]
// 一个 SCL 周期 = 2 * C_HALF 拍；默认 500 拍 -> SCL 100 kHz @ 100 MHz
// SCL/SDA 都是开漏：写 1'b0 拉低、写 1'bz 释放（模块上已有 10 k 上拉）
// 传输节奏（半周期为单位）：START 1 + 27 位 x 2 + STOP 3 = 58 个半周期，一次写约 290 us
// 超时：一次传输超过 C_TMO 拍就中止、报 O_Err，并放开总线
//
// 总线恢复：起传输前先看 SDA。上一次传输若被复位打断，从机会停在应答位把 SDA 按住不放，
// 这时再发 START 从机也认不出来（SDA 本来就是低的）。所以先放开 SDA、打 9 个 SCL 脉冲把
// 从机没发完的字节读完，再发一个 STOP 让它回空闲，然后重新发 START。
// 9 个脉冲 + STOP 约 11 k 拍，仍远小于 C_TMO（默认 100 k 拍）。
//
// Re: 26.12.09  WORKREPORT005：加总线恢复（SDA 被从机拉死时先 9 个 SCL + STOP 再起传输）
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
    output       O_Err,        // 超时中止，保持到下一次 I_Start
    inout        IO_Scl,
    inout        IO_Sda
);

    // 位序号：0..7 地址字节，8 应答；9..16 数据字节 1，17 应答；18..25 数据字节 2，26 应答
    localparam [4:0] C_LAST = 5'd26;

    localparam [3:0] S_IDLE  = 4'd0;
    localparam [3:0] S_START = 4'd1;
    localparam [3:0] S_LOW   = 4'd2;
    localparam [3:0] S_HIGH  = 4'd3;
    localparam [3:0] S_STOP0 = 4'd4;
    localparam [3:0] S_STOP1 = 4'd5;
    localparam [3:0] S_STOP2 = 4'd6;
    localparam [3:0] S_STOP3 = 4'd7;
    localparam [3:0] S_REC0  = 4'd8;     // 恢复：SCL 低相位
    localparam [3:0] S_REC1  = 4'd9;     // 恢复：SCL 高相位
    localparam [3:0] S_RECL  = 4'd10;    // 恢复结束前的最后一个低相位

    reg  [3:0]  State;
    reg  [4:0]  Idx;         // 当前发送的位序号
    reg  [23:0] Shift;       // {地址字节, 数据字节 1, 数据字节 2}
    reg  [15:0] Div;         // 半周期分频
    reg  [31:0] Tmo;
    reg  [3:0]  RecCnt;      // 恢复脉冲计数，0..8 共 9 个
    reg         AftStop;     // 1 = STOP 之后接着重新发 START（恢复用）
    reg         SclO;        // 1 = 释放（高），0 = 拉低
    reg         SdaO;
    reg         DoneR;
    reg         AckR;
    reg         ErrR;

    reg  [1:0]  SdaSync;
    wire        W_Sda = SdaSync[1];

    wire W_Tick  = (Div == C_HALF - 16'd1);           // 半周期到点，单拍
    wire W_AckBt = (Idx == 5'd8) || (Idx == 5'd17) || (Idx == 5'd26);
    wire W_Bit   = W_AckBt ? 1'b1 : Shift[23];        // 应答位期间释放 SDA

    wire [4:0] W_IdxN    = Idx + 5'd1;
    wire       W_AckN    = (W_IdxN == 5'd8) || (W_IdxN == 5'd17) || (W_IdxN == 5'd26);
    wire       W_DataNow = ~W_AckBt;
    // 应答位不移位，所以"下一位"可能是左移后的 bit22，也可能是原地不动的 bit23
    wire       W_BitN    = W_AckN ? 1'b1 : (W_DataNow ? Shift[22] : Shift[23]);

    // SDA 两级同步：应答位在 SCL 高电平末尾采样，用同步后的值
    // 复位时先按"总线空闲"装载，两拍后就被真实电平覆盖（避免复位后误判总线卡死）
    always @(posedge I_Clk) begin
        if (I_Rst) SdaSync <= 2'b11;
        else       SdaSync <= {SdaSync[0], IO_Sda};
    end

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            State   <= S_IDLE;
            Idx     <= 5'd0;
            Shift   <= 24'd0;
            Div     <= 16'd0;
            Tmo     <= 32'd0;
            RecCnt  <= 4'd0;
            AftStop <= 1'b0;
            SclO    <= 1'b1;
            SdaO    <= 1'b1;
            DoneR   <= 1'b0;
            AckR    <= 1'b1;
            ErrR    <= 1'b0;
        end else begin
            DoneR <= 1'b0;

            // 半周期分频
            if (W_Tick) Div <= 16'd0;
            else        Div <= Div + 16'd1;

            // 超时：只在传输中计时，1 ms 足够写完一整个寄存器（含总线恢复）
            if (State == S_IDLE) Tmo <= 32'd0;
            else if (Tmo != C_TMO) Tmo <= Tmo + 32'd1;

            if ((State != S_IDLE) && (Tmo == C_TMO)) begin
                // 总线卡住：放开两根线，报错回空闲
                State   <= S_IDLE;
                SclO    <= 1'b1;
                SdaO    <= 1'b1;
                DoneR   <= 1'b1;
                AckR    <= 1'b0;
                ErrR    <= 1'b1;
                AftStop <= 1'b0;
            end else begin
                case (State)
                    S_IDLE: begin
                        SclO <= 1'b1;
                        SdaO <= 1'b1;
                        if (I_Start) begin
                            Shift <= {I_Addr, 1'b0, I_Reg, I_Data};
                            Idx   <= 5'd0;
                            AckR  <= 1'b1;
                            ErrR  <= 1'b0;
                            Div   <= 16'd0;
                            Tmo   <= 32'd0;
                            SclO  <= 1'b1;
                            if (W_Sda) begin
                                SdaO    <= 1'b0;   // SCL 高时 SDA 下降 = START
                                AftStop <= 1'b0;
                                State   <= S_START;
                            end else begin
                                SdaO    <= 1'b1;   // 从机把 SDA 按死：先做总线恢复
                                RecCnt  <= 4'd0;
                                AftStop <= 1'b1;
                                State   <= S_REC0;
                            end
                        end
                    end

                    // ---------------- 总线恢复：9 个 SCL 脉冲 + STOP ----------------
                    S_REC0: begin
                        SclO <= 1'b0;
                        if (W_Tick) State <= S_REC1;
                    end
                    S_REC1: begin
                        SclO <= 1'b1;
                        if (W_Tick) begin
                            if (RecCnt == 4'd8) begin
                                State <= S_RECL;
                            end else begin
                                RecCnt <= RecCnt + 4'd1;
                                State  <= S_REC0;
                            end
                        end
                    end
                    S_RECL: begin
                        SclO <= 1'b0;
                        if (W_Tick) State <= S_STOP0;
                    end

                    // START 条件保持一个半周期，然后拉低 SCL 并放上地址最高位
                    S_START: if (W_Tick) begin
                        SclO  <= 1'b0;
                        SdaO  <= W_Bit;
                        State <= S_LOW;
                    end

                    // SCL 低：数据已经稳定
                    S_LOW: if (W_Tick) begin
                        SclO  <= 1'b1;
                        State <= S_HIGH;
                    end

                    // SCL 高：从机采样；应答位在末尾采 SDA
                    S_HIGH: if (W_Tick) begin
                        SclO <= 1'b0;
                        if (W_AckBt) AckR <= AckR & ~W_Sda;   // 应答 = 从机把 SDA 拉低
                        if (Idx == C_LAST) begin
                            State <= S_STOP0;
                        end else begin
                            Idx  <= W_IdxN;
                            if (W_DataNow) Shift <= {Shift[22:0], 1'b0};
                            SdaO <= W_BitN;
                            State <= S_LOW;
                        end
                    end

                    // STOP：SCL 低时先拉低 SDA，再抬 SCL，最后放 SDA
                    S_STOP0: if (W_Tick) begin
                        SclO  <= 1'b0;
                        SdaO  <= 1'b0;
                        State <= S_STOP1;
                    end
                    S_STOP1: if (W_Tick) begin
                        SclO  <= 1'b1;
                        State <= S_STOP2;
                    end
                    S_STOP2: if (W_Tick) begin
                        SdaO  <= 1'b1;   // SCL 高时 SDA 上升 = STOP
                        State <= S_STOP3;
                    end
                    S_STOP3: if (W_Tick) begin
                        if (AftStop) begin
                            AftStop <= 1'b0;
                            SdaO    <= 1'b0;   // 恢复完成，SCL 还高，再拉低 SDA = 重新 START
                            State   <= S_START;
                        end else begin
                            State <= S_IDLE;
                            DoneR <= 1'b1;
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
