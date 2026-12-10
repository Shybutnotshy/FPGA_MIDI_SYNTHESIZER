// SHYqwq 26.12.01
// Module Name: MIDI_top
//
// 项目说明：
// 数字逻辑大作业：MIDI 解析与合成器（工程 012_bighw_midi，器件 xc7a100tcsg324-1）
// 1. 键盘演奏：USB 键盘经板载 USB Host -> PIC24 -> PS/2 送入 FPGA，13 键（C4-C5）映射为音符并发声
// 2. 录制存储：演奏事件按 16 分音符量化后编码成 SMF 字节流，经 UART 发给 PC.
// 3. 回放读取：PC 端脚本把 .mid 经同一路 UART 送入 FPGA，解析后发声
// 板载 USB-UART：演奏模式 31250 8N1，文件模式 115200 8N1
//
// .mid 文件规范：https://docs.lchzh.net/learning/midi/smf1.1-cn#bm2-2
// 写模式默认：4/4 拍、120 BPM、division = 500（1 tick = 1 ms，16 分音符 = 125 ticks）
// 合成：16 声部 pulse/tri/saw + AR 包络，fs = 48.828 kHz，板载 A11 单声道 PWM 出声
//
// 预计使用外围模块：
// 键盘/ WM8960 立体声编解码模块
//
// 本文件说明：
// RTL 顶层，只做实例化与引脚映射，不含功能逻辑。
// 已例化：Clk_gen 时基 / Debounce 按键消抖 / Mode_sel 模式判读 / Seg7_scan 数码管扫描
//         UART 字节通道（Baud_gen + Uart_tx + Uart_rx + Fifo_8_16）：模式 1 走 31250，其余走 115200
//         文件模式通路（File_ram + Smf_loader + Smf_prescan + Event_ram）
//         合成引擎（Voice_alloc + Synth_engine + Wave_gen + Env_ar + Pwm_dac）
//         WM8960 音频通路（I2c_master + Wm8960_init + I2s_tx），模块走 Pmod JC
// 待加入：PS/2 接收、录制、事件回放与主控 FSM
//
// Re: 26.12.02 添加 UART 通信以及丢包自检
// Re: 26.12.03 回环通路加 16 字节发送 FIFO，长突发不再丢字节
// Re: 26.12.05 mode3接入 File_ram + Smf_loader + Smf_prescan，加载完自动预扫描
// Re: 26.12.08 添加 16 声部合成引擎
// Re: 26.12.09 添加 WM8960：I2C 初始化 + I2S 从机发送；I2S 模式下合成引擎改由 LRCK 打拍
// Re: 26.12.09 WORKREPORT005：JC 脚位按模块 P2 的物理顺序重排；模式 2/3 的 LED10 改成 I2S 时钟就绪
// Re: 26.12.10 WORKREPORT005_Q2：加 C_INIT_PWR_MS（I2C 首条写入前的上电等待）
// Re: 26.12.10 WORKREPORT005_A4：I2S 帧边界改在位内 3/4 处取（见 I2s_tx 头注释）；
//         加 C_DAC_DIAG，把左右声道分开静音，用来把"右声道杂音"分成数据侧与模块侧

module MIDI_top #(
    parameter [19:0] C_DB_CNT     = 20'd1000000,  // 按键消抖计数，10 ms
    parameter [31:0] C_SCAN_DIV   = 32'd100000,   // 数码管扫描分频，1 kHz
    parameter [15:0] C_ATK_STEP   = 16'd269,      // AR 包络起音步长，约 5 ms
    parameter [15:0] C_REL_STEP   = 16'd11,       // AR 包络释音步长，约 120 ms
    parameter [3:0]  C_CRUSH_BITS = 4'd0,         // bitcrush 砍掉低 N 位，0 = 关
    parameter [1:0]  C_OUT_GAIN   = 2'd2,         // 输出增益：0 = x1、1 = x2、2 = x3、3 = x4
    parameter [15:0] C_I2C_HALF   = 16'd500,      // I2C SCL 半周期拍数，500 拍 = 100 kHz
    parameter [7:0]  C_INIT_PWR_MS = 8'd20,       // WM8960 上电到首条软复位的等待
    parameter [7:0]  C_INIT_RST_MS = 8'd5,        // WM8960 软复位寄存器后的等待
    parameter [7:0]  C_INIT_PLL_MS = 8'd10,       // PLL 使能后的等待
    parameter [7:0]  C_INIT_UNM_MS = 8'd2,        // DAC 上电到解静音的等待
    parameter [1:0]  C_DAC_DIAG   = 2'd0          // WM8960 声道诊断：0 = 正常、1 = 右静音、2 = 左静音
)(
    input         I_Clk,     // 100 MHz 板载时钟
    input         I_Rst_n,   // CPU_RESETN，低有效
    input  [2:0]  I_SwMode,  // 模式开关 SW2..SW0（one-hot）
    input         I_BtnC,    // 中键：1 ms 计数清零
    input         I_BtnU,    // 上键：运行/暂停
    input         I_BtnD,    // 下键：音高占位归零
    input         I_BtnL,    // 左键：音高占位减一
    input         I_BtnR,    // 右键：音高占位加一
    input         I_UartRx,  // 板载 USB-UART 收（C4，PC 的 TXD）
    output        O_UartTx,  // 板载 USB-UART 发（D4，PC 的 RXD）
    output        O_AudPwm,  // 板载单声道音频 PWM（A11 的 AUD_PWM，开漏：1 = 高阻）
    // WM8960 音频模块（Pmod JC）：I2C 控制 + I2S 从机发送
    inout         IO_I2cScl, // I2C 时钟（JC3 = J2，开漏）
    inout         IO_I2cSda, // I2C 数据（JC4 = G6，开漏）
    input         I_I2sBclk, // codec 的 BCLK（JC2 = F6，3.125 MHz）
    input         I_I2sLrck, // codec 的 LRCK（JC1 = K1，48.828 kHz）
    output        O_I2sSdata,// I2S 数据进 codec（JC7 = E7）
    output [15:0] O_Led,     // 16 位 LED
    output [7:0]  O_An,      // 数码管位选，低有效
    output [6:0]  O_Seg,     // 数码管段码，低有效
    output        O_Dp       // 数码管小数点，低有效
);

    // ---------------- 复位与时钟 ----------------
    reg [1:0] RstSync;

    always @(posedge I_Clk or negedge I_Rst_n) begin
        if (!I_Rst_n) begin
            RstSync <= 2'b11;
        end else begin
            RstSync <= {RstSync[0], 1'b0};
        end
    end

    wire W_Rst = RstSync[1];

    wire W_ScanClk;
    wire W_MclkEn;
    wire W_BclkEn;
    wire W_LrckEn;
    wire W_TickEn;

    Clk_gen #(
        .C_SCAN_DIV (C_SCAN_DIV)
    ) u_clk_gen (
        .I_Clk     (I_Clk),
        .I_Rst     (W_Rst),
        .O_ScanClk (W_ScanClk),
        .O_MclkEn  (W_MclkEn),
        .O_BclkEn  (W_BclkEn),
        .O_LrckEn  (W_LrckEn),
        .O_TickEn  (W_TickEn)
    );

    // ---------------- 按键消抖 ----------------
    wire W_PressC;
    wire W_PressU;
    wire W_PressD;
    wire W_PressL;
    wire W_PressR;
    wire W_LevC;
    wire W_LevU;
    wire W_LevD;
    wire W_LevL;
    wire W_LevR;

    Debounce #(.C_CNT_MAX (C_DB_CNT)) u_db_c (
        .I_Clk (I_Clk), .I_Rst (W_Rst), .I_Btn (I_BtnC), .O_Level (W_LevC), .O_Press (W_PressC)
    );
    Debounce #(.C_CNT_MAX (C_DB_CNT)) u_db_u (
        .I_Clk (I_Clk), .I_Rst (W_Rst), .I_Btn (I_BtnU), .O_Level (W_LevU), .O_Press (W_PressU)
    );
    Debounce #(.C_CNT_MAX (C_DB_CNT)) u_db_d (
        .I_Clk (I_Clk), .I_Rst (W_Rst), .I_Btn (I_BtnD), .O_Level (W_LevD), .O_Press (W_PressD)
    );
    Debounce #(.C_CNT_MAX (C_DB_CNT)) u_db_l (
        .I_Clk (I_Clk), .I_Rst (W_Rst), .I_Btn (I_BtnL), .O_Level (W_LevL), .O_Press (W_PressL)
    );
    Debounce #(.C_CNT_MAX (C_DB_CNT)) u_db_r (
        .I_Clk (I_Clk), .I_Rst (W_Rst), .I_Btn (I_BtnR), .O_Level (W_LevR), .O_Press (W_PressR)
    );

    // ---------------- 模式选择 ----------------
    wire [1:0] W_Mode;
    wire       W_Err;
    wire [2:0] W_SwIdx;

    Mode_sel u_mode_sel (
        .I_Clk   (I_Clk),
        .I_Rst   (W_Rst),
        .I_Sw    (I_SwMode),
        .O_Mode  (W_Mode),
        .O_Err   (W_Err),
        .O_SwIdx (W_SwIdx)
    );

    // ---------------- UART 收发通道 ----------------
    // 模式 1（演奏）走 31250，其余走 115200；自检：收到的字节原样发回
    // 收 -> 16 字节 FIFO -> 发，FIFO 吸收 Valid 与 Busy 的相位差
    wire W_UartFast = ~(W_Mode == 2'd1);

    wire W_TxBitTick;
    wire W_TxMidTick;
    wire W_RxBitTick;
    wire W_RxMidTick;
    wire W_TxSync;
    wire W_RxSync;
    wire W_TxBusy;
    wire W_TxDone;
    wire W_RxValid;
    wire W_RxAck;
    wire W_RxFrameErr;
    wire W_RxOverrun;
    wire [7:0] W_RxData;
    wire       W_FifoWr;
    wire       W_FifoRd;
    wire       W_FifoFull;
    wire       W_FifoEmpty;
    wire [7:0] W_FifoData;

    Baud_gen u_baud_tx (
        .I_Clk     (I_Clk),
        .I_Rst     (W_Rst),
        .I_Sel     (W_UartFast),
        .I_Sync    (W_TxSync),
        .O_BitTick (W_TxBitTick),
        .O_MidTick (W_TxMidTick)
    );

    Baud_gen u_baud_rx (
        .I_Clk     (I_Clk),
        .I_Rst     (W_Rst),
        .I_Sel     (W_UartFast),
        .I_Sync    (W_RxSync),
        .O_BitTick (W_RxBitTick),
        .O_MidTick (W_RxMidTick)
    );

    Uart_tx u_uart_tx (
        .I_Clk     (I_Clk),
        .I_Rst     (W_Rst),
        .I_Start   (W_FifoRd),
        .I_Data    (W_FifoData),
        .I_BitTick (W_TxBitTick),
        .O_Tx      (O_UartTx),
        .O_Busy    (W_TxBusy),
        .O_Done    (W_TxDone),
        .O_Sync    (W_TxSync)
    );

    Uart_rx u_uart_rx (
        .I_Clk      (I_Clk),
        .I_Rst      (W_Rst),
        .I_Rx       (I_UartRx),
        .I_MidTick  (W_RxMidTick),
        .O_Sync     (W_RxSync),
        .O_Data     (W_RxData),
        .O_Valid    (W_RxValid),
        .I_Ack      (W_RxAck),
        .O_FrameErr (W_RxFrameErr),
        .O_Overrun  (W_RxOverrun)
    );

    // ---------------- 文件模式：File_ram + Smf_loader + Smf_prescan ----------------
    // mode3 进入文件接收：UART 字节 -> 64 KiB File_ram -> 预扫描 -> 事件表
    wire W_IsFile  = (W_Mode == 2'd3);
    wire W_FileRst = W_Rst | ~W_IsFile;

    wire        W_LoadAck;
    wire [15:0] W_LoadLen;
    wire [7:0]  W_LoadTrk;
    wire [15:0] W_LoadDiv;
    wire        W_LoadBusy;
    wire        W_LoadDone;
    wire        W_LoadErr;
    wire [2:0]  W_LoadErrCode;
    wire        W_LoadRamWr;
    wire [15:0] W_LoadRamAddr;
    wire [7:0]  W_LoadRamData;

    wire [15:0] W_FileAddr;
    wire [7:0]  W_FileData;

    wire        W_EvWr;
    wire [13:0] W_EvAddr;
    wire [31:0] W_EvData;
    wire [13:0] W_EvRdAddr;
    wire [31:0] W_EvRdData;
    wire        W_EvEndOk;
    wire        W_ScanDone;
    wire        W_ScanErr;
    wire [2:0]  W_ScanErrCode;
    wire [14:0] W_EvCount;

    File_ram u_file_ram (
        .I_Clk    (I_Clk),
        .I_WrEn   (W_LoadRamWr),
        .I_WrAddr (W_LoadRamAddr),
        .I_WrData (W_LoadRamData),
        .I_RdAddr (W_FileAddr),
        .O_RdData (W_FileData)
    );

    Event_ram u_event_ram (
        .I_Clk    (I_Clk),
        .I_WrEn   (W_EvWr),
        .I_WrAddr (W_EvAddr),
        .I_WrData (W_EvData),
        .I_RdAddr (W_EvRdAddr),
        .O_RdData (W_EvRdData)
    );

    // 回读表尾：表尾必须是 type=2 结束记录，用来常读事件表
    wire [14:0] W_EvLast = (W_EvCount == 15'd0) ? 15'd0 : (W_EvCount - 15'd1);
    assign W_EvRdAddr = W_EvLast[13:0];
    assign W_EvEndOk  = (W_EvRdData == 32'h0000_0002);

    Smf_loader u_smf_loader (
        .I_Clk        (I_Clk),
        .I_Rst        (W_FileRst),
        .I_Start      (W_IsFile),
        .I_ByteValid  (W_RxValid),
        .I_Byte       (W_RxData),
        .O_ByteAck    (W_LoadAck),
        .I_TickEn     (W_TickEn),
        .O_Len        (W_LoadLen),
        .O_Exp        (),
        .O_TrackCount (W_LoadTrk),
        .O_Division   (W_LoadDiv),
        .O_Busy       (W_LoadBusy),
        .O_Done       (W_LoadDone),
        .O_Err        (W_LoadErr),
        .O_ErrCode    (W_LoadErrCode),
        .O_RamWr      (W_LoadRamWr),
        .O_RamAddr    (W_LoadRamAddr),
        .O_RamData    (W_LoadRamData)
    );

    Smf_prescan u_smf_prescan (
        .I_Clk       (I_Clk),
        .I_Rst       (W_FileRst),
        .I_Start     (W_LoadDone),
        .I_TrackNum  (W_LoadTrk),
        .I_Division  (W_LoadDiv),
        .O_FileAddr  (W_FileAddr),
        .I_FileData  (W_FileData),
        .O_EvWr      (W_EvWr),
        .O_EvAddr    (W_EvAddr),
        .O_EvData    (W_EvData),
        .O_Busy      (),
        .O_Done      (W_ScanDone),
        .O_Err       (W_ScanErr),
        .O_ErrCode   (W_ScanErrCode),
        .O_Count     (W_EvCount)
    );

    // 收字节入队：FIFO 满时不应答，Uart_rx 的 O_Valid 一直保持到有位置
    // 文件模式（mode3）下改由 Smf_loader 取走字节，回环通路整段旁路
    assign W_FifoWr = ~W_IsFile & W_RxValid & ~W_FifoFull;
    assign W_RxAck  = W_IsFile ? W_LoadAck : W_FifoWr;

    // 发送器空闲且队列非空时起帧；首字直通，队首在起帧同一拍被锁进发送器
    assign W_FifoRd = ~W_FifoEmpty & ~W_TxBusy;

    Fifo_8_16 u_tx_fifo (
        .I_Clk   (I_Clk),
        .I_Rst   (W_Rst),
        .I_WrEn  (W_FifoWr),
        .I_Data  (W_RxData),
        .O_Full  (W_FifoFull),
        .I_RdEn  (W_FifoRd),
        .O_Data  (W_FifoData),
        .O_Empty (W_FifoEmpty)
    );

    // ---------------- WM8960 音频模块：I2C 初始化 + I2S 从机发送 ----------------
    // 模块自带 24 MHz 晶振硬连 codec MCLK，所以 codec 做 I2S 主机，FPGA 只做从机发送
    wire        W_I2cGo;        // 初始化表请求一次写
    wire [6:0]  W_I2cReg;
    wire [8:0]  W_I2cData;
    wire        W_I2cDone;
    wire        W_I2cAck;
    wire        W_I2cErr;
    wire        W_I2cBusy;
    wire        W_InitDone;
    wire        W_InitErr;

    I2c_master #(
        .C_HALF (C_I2C_HALF)
    ) u_i2c_master (
        .I_Clk   (I_Clk),
        .I_Rst   (W_Rst),
        .I_Start (W_I2cGo),
        .I_Addr  (7'h1A),          // WM8960 7 bit 地址 0x1A，写地址 0x34
        .I_Reg   (W_I2cReg),
        .I_Data  (W_I2cData),
        .O_Busy  (W_I2cBusy),
        .O_Done  (W_I2cDone),
        .O_Ack   (W_I2cAck),
        .O_Err   (W_I2cErr),
        .IO_Scl  (IO_I2cScl),
        .IO_Sda  (IO_I2cSda)
    );

    // 上电自动跑一遍初始化表；出错后不再重来，等复位
    wire W_InitStart = ~W_InitDone & ~W_InitErr;

    Wm8960_init #(
        .C_PWR_MS (C_INIT_PWR_MS),
        .C_RST_MS (C_INIT_RST_MS),
        .C_PLL_MS (C_INIT_PLL_MS),
        .C_UNM_MS (C_INIT_UNM_MS),
        .C_DAC_DIAG (C_DAC_DIAG)
    ) u_wm8960_init (
        .I_Clk    (I_Clk),
        .I_Rst    (W_Rst),
        .I_Start  (W_InitStart),
        .I_TickMs (W_TickEn),
        .O_Busy   (),
        .O_Done   (W_InitDone),
        .O_Err    (W_InitErr),
        .O_Start  (W_I2cGo),
        .O_Reg    (W_I2cReg),
        .O_Data   (W_I2cData),
        .I_Done   (W_I2cDone),
        .I_Ack    (W_I2cAck)
    );

    // I2S 从机发送：每帧向合成引擎要一个样本，左/右声道写同一样本（单声道）
    wire [15:0] W_Sample;
    wire        W_SampleValid;
    wire        W_SampleReq;
    wire        W_I2sReady;

    I2s_tx u_i2s_tx (
        .I_Clk         (I_Clk),
        .I_Rst         (W_Rst),
        .I_Bclk        (I_I2sBclk),
        .I_Lrck        (I_I2sLrck),
        .I_TickMs      (W_TickEn),
        .I_Sample      (W_Sample),
        .I_SampleValid (W_SampleValid),
        .O_SampleReq   (W_SampleReq),
        .O_Sdata       (O_I2sSdata),
        .O_Ready       (W_I2sReady)
    );

    // ---------------- 合成引擎 ----------------
    // 事件源：5 个按键临时当 5 键演示键盘，按住发声、松开释放（T006 换成 PS/2）
    // 音色按通道查表：BTNC / BTNR 走 ch0（脉冲 25%）、BTNU 走 ch9、BTND 走 ch4（三角）、
    // BTNL 走 ch10（锯齿）；力度固定 100
    wire [4:0] W_DemoLev = {W_LevC, W_LevD, W_LevL, W_LevR, W_LevU};

    reg  [4:0] DemoRep;   // 已经上报过的按键电平
    reg  [2:0] DemoIdx;   // 本拍要上报的键号：0 = U，1 = R，2 = L，3 = D，4 = C
    reg        DemoAny;
    integer    di;

    // 每拍只上报一个变化键（取编号最小者），其余变化等下一拍，避免同一拍挤两个事件
    always @(*) begin
        DemoAny = 1'b0;
        DemoIdx = 3'd0;
        for (di = 4; di >= 0; di = di - 1) begin
            if (W_DemoLev[di] ^ DemoRep[di]) begin
                DemoAny = 1'b1;
                DemoIdx = di[2:0];
            end
        end
    end

    always @(posedge I_Clk) begin
        if (W_Rst)        DemoRep <= 5'd0;
        else if (DemoAny) DemoRep[DemoIdx] <= W_DemoLev[DemoIdx];
    end

    reg [6:0] DemoNote;
    reg [3:0] DemoCh;

    always @(*) begin
        case (DemoIdx)
            3'd0:    begin DemoNote = 7'd76; DemoCh = 4'd9;  end   // E5，三角
            3'd1:    begin DemoNote = 7'd72; DemoCh = 4'd0;  end   // C5，脉冲 25%
            3'd2:    begin DemoNote = 7'd67; DemoCh = 4'd10; end   // G4，锯齿
            3'd3:    begin DemoNote = 7'd64; DemoCh = 4'd4;  end   // E4，三角
            default: begin DemoNote = 7'd60; DemoCh = 4'd0;  end   // C4，脉冲 25%
        endcase
    end

    // 事件先打一拍再送分配器（T004 笔记里记的改法）：把"消抖 -> 优先级选择"和
    // "分配器内部 16 路匹配 -> 引用计数"两段分开；T004 综合/实现里 WNS 最差的那条
    // 路径（u_db_l/Stable -> u_voice_alloc/R_Ref）就是这两段串在一起
    reg        EvValidR;
    reg        EvOnR;
    reg [6:0]  EvNoteR;
    reg [3:0]  EvChR;

    always @(posedge I_Clk) begin
        if (W_Rst) begin
            EvValidR <= 1'b0;
            EvOnR    <= 1'b0;
            EvNoteR  <= 7'd0;
            EvChR    <= 4'd0;
        end else begin
            EvValidR <= DemoAny;
            EvOnR    <= W_DemoLev[DemoIdx];
            EvNoteR  <= DemoNote;
            EvChR    <= DemoCh;
        end
    end

    wire        W_VoiceCtrlWe;
    wire        W_VoiceGateWe;
    wire [3:0]  W_VoiceIdx;
    wire [31:0] W_VoiceInc;
    wire [6:0]  W_VoiceVel;
    wire [1:0]  W_VoiceWave;
    wire        W_VoiceGate;
    wire [15:0] W_VoiceBusy;

    // 采样节拍：模式 2/3 走 I2S，合成引擎由 LRCK 打拍（100 MHz 与模块 24 MHz 不同源，
    // 自由跑会每 0.4 s 滑一帧）；codec 还没起时钟时退回 2048 tick，PWM 出口照样出声
    wire W_IsI2s   = (W_Mode >= 2'd2);
    wire W_SynthEn = (W_IsI2s & W_I2sReady) ? W_SampleReq : W_LrckEn;

    Voice_alloc u_voice_alloc (
        .I_Clk      (I_Clk),
        .I_Rst      (W_Rst),
        .I_EvValid  (EvValidR),
        .I_EvOn     (EvOnR),
        .I_EvNote   (EvNoteR),
        .I_EvVel    (7'd100),
        .I_EvCh     (EvChR),
        .O_EvReady  (),
        .I_Busy     (W_VoiceBusy),
        .O_CtrlWe   (W_VoiceCtrlWe),
        .O_GateWe   (W_VoiceGateWe),
        .O_VoiceIdx (W_VoiceIdx),
        .O_Inc      (W_VoiceInc),
        .O_Vel      (W_VoiceVel),
        .O_Wave     (W_VoiceWave),
        .O_Gate     (W_VoiceGate)
    );

    Synth_engine #(
        .C_ATK_STEP   (C_ATK_STEP),
        .C_REL_STEP   (C_REL_STEP),
        .C_CRUSH_BITS (C_CRUSH_BITS),
        .C_OUT_GAIN   (C_OUT_GAIN)
    ) u_synth_engine (
        .I_Clk         (I_Clk),
        .I_Rst         (W_Rst),
        .I_SampleEn    (W_SynthEn),
        .I_CtrlWe      (W_VoiceCtrlWe),
        .I_GateWe      (W_VoiceGateWe),
        .I_VoiceIdx    (W_VoiceIdx),
        .I_Inc         (W_VoiceInc),
        .I_Vel         (W_VoiceVel),
        .I_Wave        (W_VoiceWave),
        .I_Gate        (W_VoiceGate),
        .O_Busy        (W_VoiceBusy),
        .O_Sample      (W_Sample),
        .O_SampleValid (W_SampleValid)
    );

    // 板载单声道音频：PWM 从 A11（AUD_PWM）出，开漏驱动，板上已有上拉到模拟 3.3 V
    // 1 = 高阻（释放），0 = 拉低；静音给 50% 占空（中点），不是 0%
    wire W_PwmBit;

    Pwm_dac u_pwm_dac (
        .I_Clk      (I_Clk),
        .I_Rst      (W_Rst),
        .I_SampleEn (W_LrckEn),
        .I_Sample   (W_Sample[15:6]),
        .O_PwmBit   (W_PwmBit)
    );

    assign O_AudPwm = W_PwmBit ? 1'bz : 1'b0;


    // ---------------- 自检计数与显示内容 DEBUG ----------------
    reg        RunEn;        // 自检计数运行标志
    reg [3:0]  MsTens;       // 1 ms 计数十位
    reg [3:0]  MsUnits;      // 1 ms 计数个位
    reg [3:0]  PitchTens;    // 音高占位十位
    reg [3:0]  PitchUnits;   // 音高占位个位
    reg [8:0]  HbCnt;        // 500 ms 心跳分频
    reg        Hb;           // 心跳灯
    reg [2:0]  BtnCode;      // 最近按下的按键编号

    // BTNU 切换运行/暂停
    always @(posedge I_Clk) begin
        if (W_Rst) begin
            RunEn <= 1'b1;
        end else if (W_PressU) begin 
            RunEn <= ~RunEn;
        end
    end

    // 1 ms 两位十进制计数，BTNC 清零
    always @(posedge I_Clk) begin
        if (W_Rst) begin
            MsTens  <= 4'd0;
            MsUnits <= 4'd0;
        end else if (W_PressC) begin
            MsTens  <= 4'd0;
            MsUnits <= 4'd0;
        end else if (W_TickEn && RunEn) begin
            if (MsUnits == 4'd9) begin
                MsUnits <= 4'd0;
                MsTens  <= (MsTens == 4'd9) ? 4'd0 : MsTens + 4'd1;
            end else begin
                MsUnits <= MsUnits + 4'd1;
            end
        end
    end

    // 音高占位 0 ~ 99：BTNR 加一，BTNL 减一，BTND 归零
    always @(posedge I_Clk) begin
        if (W_Rst || W_PressD) begin
            PitchTens  <= 4'd0;
            PitchUnits <= 4'd0;
        end else if (W_PressR) begin
            if (PitchUnits == 4'd9) begin
                PitchUnits <= 4'd0;
                PitchTens  <= (PitchTens == 4'd9) ? 4'd0 : PitchTens + 4'd1;
            end else begin
                PitchUnits <= PitchUnits + 4'd1;
            end
        end else if (W_PressL) begin
            if (PitchUnits == 4'd0) begin
                PitchUnits <= 4'd9;
                PitchTens  <= (PitchTens == 4'd0) ? 4'd9 : PitchTens - 4'd1;
            end else begin
                PitchUnits <= PitchUnits - 4'd1;
            end
        end
    end

    // 心跳灯：500 ms 翻转一次
    always @(posedge I_Clk) begin
        if (W_Rst) begin
            HbCnt <= 9'd0;
            Hb    <= 1'b0;
        end else if (W_TickEn) begin
            if (HbCnt == 9'd499) begin
                HbCnt <= 9'd0;
                Hb    <= ~Hb;
            end else begin
                HbCnt <= HbCnt + 9'd1;
            end
        end
    end

    // UART 收发活动指示
    reg LedRx;
    reg LedTx;

    always @(posedge I_Clk) begin
        if (W_Rst)          LedRx <= 1'b0;
        else if (W_RxValid) LedRx <= ~LedRx;
        else if (W_RxFrameErr | W_RxOverrun) LedRx <= ~LedRx;
    end

    always @(posedge I_Clk) begin
        if (W_Rst)        LedTx <= 1'b0;
        else if (W_FifoRd) LedTx <= ~LedTx;
    end

    // 最近按键编号 1 ~ 5
    always @(posedge I_Clk) begin
        if (W_Rst)         BtnCode <= 3'd0;
        else if (W_PressC) BtnCode <= 3'd1;
        else if (W_PressU) BtnCode <= 3'd2;
        else if (W_PressD) BtnCode <= 3'd3;
        else if (W_PressL) BtnCode <= 3'd4;
        else if (W_PressR) BtnCode <= 3'd5;
    end

    // 最近收到的 UART 字节：模式 0/1 时在数码管第 4、5 位显示十六进制
    reg [7:0] UartByte;

    always @(posedge I_Clk) begin
        if (W_Rst)          UartByte <= 8'd0;
        else if (W_RxValid) UartByte <= W_RxData;
    end

    wire       W_ShowByte = (W_Mode <= 2'd1);
    wire [3:0] W_ByteHi   = UartByte[7:4];
    wire [3:0] W_ByteLo   = UartByte[3:0];

    // mode3 的临时观测：最低 4 位显示 O_Len 的十六进制，第 5 位显示错误码
    wire [2:0] W_FileErr = W_LoadErr ? W_LoadErrCode :
                           W_ScanErr ? W_ScanErrCode : {2'b00, W_Err};

    // 显示字段：模式、错误、高/低半字节、计数十位、计数个位
    wire [3:0] W_DispHi = W_IsFile ? W_LoadLen[15:12] : (W_ShowByte ? W_ByteHi : PitchTens);
    wire [3:0] W_DispLo = W_IsFile ? W_LoadLen[11:8]  : (W_ShowByte ? W_ByteLo : PitchUnits);
    wire [3:0] W_DispTe = W_IsFile ? W_LoadLen[7:4]   : MsTens;
    wire [3:0] W_DispUn = W_IsFile ? W_LoadLen[3:0]   : MsUnits;

    wire [2:0] W_DispErr = W_IsFile ? W_FileErr : {2'b00, W_Err};

    wire [20:0] W_DispData = {
        W_Mode, W_DispErr,
        W_DispHi, W_DispLo, W_DispTe, W_DispUn
    };

    Seg7_scan u_seg7_scan (
        .I_ScanClk  (W_ScanClk),
        .I_ScanRst  (W_Rst),
        .I_DispData (W_DispData),
        .I_DpOn     (RunEn),
        .O_An       (O_An),
        .O_Seg      (O_Seg),
        .O_Dp       (O_Dp)
    );

    // LED 分配：
    //   LED1-0   模式号
    //   LED2     非法开关态
    //   LED3     500 ms 心跳
    //   LED4     自检运行（mode3：文件接收中）
    //   LED5     mode3：加载完成
    //   LED6     mode3：加载/预扫描错误
    //   LED7-5   最近按键编号
    //   LED11-8  消抖后按键电平 {U,D,L,R}（T005 起 LED12 改作 WM8960 错误指示；
    //            模式 2/3 时 LED10 改作 I2S 时钟就绪：BCLK 在跑就亮，没有示波器也能判断）
    //   LED12    WM8960 初始化出错（三次重试后仍有 NACK 或 I2C 超时，亮住）
    //   LED13    WM8960 初始化完成（I2C 表跑完，亮住；T005 之前是 MCLK 使能）
    //   LED14    UART 收字节活动（每收一个字节或一次帧错/溢出翻转一次）
    //   LED15    UART 发字节活动（每发一帧翻转一次，队首出队即翻）
    reg [15:0] LedR;

    always @(*) begin
        LedR = {
            LedTx, LedRx, W_InitDone,
            (W_InitErr | W_I2cErr), W_LevU, W_LevD, W_LevL, W_LevR,
            BtnCode,
            RunEn,
            Hb,
            W_Err,
            W_Mode
        };
        if (W_IsFile) begin
            LedR[4] = W_LoadBusy;
            LedR[5] = W_LoadDone;
            LedR[6] = W_LoadErr | W_ScanErr;
            LedR[7] = W_EvEndOk;
        end
        // 模式 2/3 走 I2S：LED10（原 BTND 电平）改作"codec 时钟在跑"指示。
        // W_I2sReady 由 I2s_tx 数 BCLK 边沿得到：1 ms 内没边沿就清掉，
        // 所以 PLL 没锁 / LRCK 被拉死时这个灯不会亮，比示波器好使
        if (W_IsI2s) begin
            LedR[10] = W_I2sReady;
        end
    end

    assign O_Led = LedR;

endmodule