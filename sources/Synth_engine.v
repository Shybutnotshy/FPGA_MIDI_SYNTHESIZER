// SHYqwq 26.12.08
// Module Name: Synth_engine
//
// 16 声部时分复用合成引擎：每样本 2048 拍里每个声部 4 拍，16 路共 64 拍（占 3%），余量充足
// 每声部：相位累加 -> 波形查表 -> 乘包络 -> 乘力度 -> 右移 C_MIX_SHIFT -> 求和 -> 钳位
// 定点口径：
//   波形 16 bit 有符号满幅约 ±32767；包络 16 bit（0 ~ 65535）；力度 7 bit（0 ~ 127）
//   C_MIX_SHIFT = 16（包络）+ 7（力度）+ 2（每声部 1/4 满幅）= 25
//   单声部满幅约 ±8127，16 路全开约 ±130 032，输出前钳位到 16 bit 有符号（饱和，不回绕）
//   钳位之后再乘输出增益 C_OUT_GAIN（默认 x3）并二次钳位：这一级是给耳机听的音量旋钮，
//   与混音预算解耦——混音仍按 16 声部满幅留余量，响度只由这一个参数决定
// 
//

module Synth_engine #(
    parameter [15:0] C_ATK_STEP   = 16'd269,    // 起音步长，5 ms
    parameter [15:0] C_REL_STEP   = 16'd11,     // 释音步长，120 ms
    parameter [4:0]  C_MIX_SHIFT  = 5'd25,      // 混音右移量：16 + 7 + 2
    parameter [3:0]  C_CRUSH_BITS = 4'd0,       // bitcrush 砍掉低 N 位，0 = 关
    parameter [1:0]  C_OUT_GAIN   = 2'd2        // 输出增益：0 = x1、1 = x2、2 = x3、3 = x4
)(
    input         I_Clk,
    input         I_Rst,         // 同步复位，高有效
    input         I_SampleEn,    // 音频样本使能（LRCK，48.828 kHz）
    // 控制写口（来自 Voice_alloc）
    input         I_CtrlWe,      // 写音高增量 / 力度 / 波形
    input         I_GateWe,      // 写 gate
    input  [3:0]  I_VoiceIdx,
    input  [31:0] I_Inc,
    input  [6:0]  I_Vel,
    input  [1:0]  I_Wave,
    input         I_Gate,
    // 观测与输出
    output reg [15:0] O_Busy,        // 声部占用图：gate 有效或包络未完
    output [15:0] O_Sample,          // 有符号 16 bit 音频样本（PWM 只用高 10 位）
    output        O_SampleValid      // 新样本单拍脉冲（T005 的 I2S 用）
);

    // 16 bit 直出是口径：PWM 只吃高 10 位、T005 的 I2S 要吃全部 16 位，所以两位保持不动
    (* keep = "true" *) reg [15:0] SampleR;
    (* keep = "true" *) reg        ValidR;

    localparam [2:0] S_IDLE = 3'd0;
    localparam [2:0] S_RD   = 3'd1;
    localparam [2:0] S_MUL  = 3'd2;
    localparam [2:0] S_MUL2 = 3'd3;
    localparam [2:0] S_ADD  = 3'd4;
    localparam [2:0] S_OUT  = 3'd5;

    localparam [15:0] C_CRUSH_MASK = (C_CRUSH_BITS == 4'd0) ? 16'hFFFF :
                                     ~((16'h0001 << C_CRUSH_BITS) - 16'h0001);

    // ---------------- 声部表 ----------------
    // 相位与包络由本模块每样本改写；增量 / 力度 / 波形 / gate 由分配器改写
    // 加 keep：T004 的事件源是 5 键演示键盘（力度固定 100、音高只有 5 个值），不加时综合会把
    // 恒定位整段剪掉并报 8-3332；保住表结构，资源数字才和 T006/T010 接上真实事件后一致
    (* ram_style = "registers", keep = "true" *) reg [31:0] R_Phase [0:15];
    (* ram_style = "registers", keep = "true" *) reg [15:0] R_Env   [0:15];
    (* ram_style = "registers", keep = "true" *) reg [31:0] R_Inc   [0:15];
    (* ram_style = "registers", keep = "true" *) reg [6:0]  R_Vel   [0:15];
    (* ram_style = "registers", keep = "true" *) reg [1:0]  R_Wave  [0:15];
    (* ram_style = "registers", keep = "true" *) reg        R_Gate  [0:15];

    reg  [3:0] R_Idx;      // 当前扫描的声部
    reg  [3:0] R_IdxP;     // 流水线里正在出结果的声部
    reg  [2:0] R_State;

    wire [31:0] W_PhaseRd = R_Phase[R_Idx];
    wire [15:0] W_EnvRd   = R_Env[R_Idx];
    wire [31:0] W_IncRd   = R_Inc[R_Idx];
    wire [6:0]  W_VelRd   = R_Vel[R_Idx];
    wire [1:0]  W_WaveRd  = R_Wave[R_Idx];
    wire        W_GateRd  = R_Gate[R_Idx];

    // ---------------- 波形与包络次态 ----------------
    wire [15:0] W_Wave;
    Wave_gen u_wave_gen (
        .I_P    (W_PhaseRd[31:16]),
        .I_Type (W_WaveRd),
        .O_Wave (W_Wave)
    );

    wire [15:0] W_EnvNext;
    Env_ar #(
        .C_ATK_STEP (C_ATK_STEP),
        .C_REL_STEP (C_REL_STEP)
    ) u_env_ar (
        .I_Env  (W_EnvRd),
        .I_Gate (W_GateRd),
        .O_Env  (W_EnvNext)
    );

    // ---------------- 流水线寄存器 ----------------
    reg signed [15:0] R_Wav;
    reg        [15:0] R_EnvP;
    reg        [6:0]  R_VelP;
    reg        [31:0] R_PhaseNext;
    reg        [15:0] R_EnvNextP;
    reg signed [23:0] R_G;      // 包络 × 力度
    reg signed [39:0] R_P;      // 波形 × 增益
    reg signed [19:0] R_Sum;

    // 乘 1：包络 × 力度（无符号 16 × 7 -> 23 bit，一个 DSP48）
    // 位宽写死成 16/7/23，综合才知道只要一个乘法器，而不是铺成 32 位
    wire [15:0] W_EnvU = R_EnvP;
    wire [6:0]  W_VelU = R_VelP;
    wire [22:0] W_G23  = W_EnvU * W_VelU;

    // 乘 2：波形 × 增益（有符号 16 × 24 -> 40 bit，还是一个 DSP48）
    wire signed [15:0] W_WavS = R_Wav;
    wire signed [23:0] W_GS   = R_G;
    wire signed [39:0] W_P40  = W_WavS * W_GS;
    // 累加要用打了一拍的乘积，否则乘法与加法挤在同一拍（第一次综合就是这么掉的 WNS）
    wire signed [39:0] W_Cont = R_P >>> C_MIX_SHIFT;

    // 饱和：16 路求和后钳位，不回绕
    wire signed [15:0] W_Sat = (R_Sum >  20'sd32767) ? 16'sh7FFF :
                               (R_Sum < -20'sd32768) ? 16'sh8000 :
                               R_Sum[15:0];

    // 输出增益：混音钳位之后再放大，串一次钳位防止回绕
    // T004 下板实测"五个键都响，但耳机音量很小"：混音按 16 声部各 1/4 满幅留了 12 dB 余量，
    // 单声部只有 0.19 满幅，PWM 占空比只摆到 ±75/1024。这一级把响度单独拧出来，
    // 默认 x3（+9.5 dB）：单声部 0.44 满幅，两键同按仍不削波，三键以上进饱和
    wire signed [17:0] W_Mix18 = {{2{W_Sat[15]}}, W_Sat};
    wire signed [17:0] W_Gain  = (C_OUT_GAIN == 2'd0) ? W_Mix18 :
                                 (C_OUT_GAIN == 2'd1) ? (W_Mix18 <<< 1) :
                                 (C_OUT_GAIN == 2'd2) ? ((W_Mix18 <<< 1) + W_Mix18) :
                                                        (W_Mix18 <<< 2);
    wire signed [15:0] W_Out   = (W_Gain >  18'sd32767) ? 16'sh7FFF :
                                 (W_Gain < -18'sd32768) ? 16'sh8000 :
                                 W_Gain[15:0];

    integer k;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            for (k = 0; k < 16; k = k + 1) begin
                R_Phase[k] <= 32'd0;
                R_Env[k]   <= 16'd0;
            end
            R_Idx       <= 4'd0;
            R_IdxP      <= 4'd0;
            R_State     <= S_IDLE;
            R_Sum       <= 20'sd0;
            R_G         <= 24'sd0;
            R_P         <= 40'sd0;
            R_Wav       <= 16'sd0;
            R_EnvP      <= 16'd0;
            R_VelP      <= 7'd0;
            R_PhaseNext <= 32'd0;
            R_EnvNextP  <= 16'd0;
            SampleR     <= 16'd0;
            ValidR      <= 1'b0;
        end else begin
            ValidR <= 1'b0;
            case (R_State)
                S_IDLE: begin
                    if (I_SampleEn) begin
                        R_Sum   <= 20'sd0;
                        R_Idx   <= 4'd0;
                        R_State <= S_RD;
                    end
                end

                // 读声部表，组合出波形与包络次态，打进流水线
                S_RD: begin
                    R_Wav       <= W_Wave;
                    R_EnvP      <= W_EnvRd;
                    R_VelP      <= W_VelRd;
                    R_IdxP      <= R_Idx;
                    R_PhaseNext <= W_PhaseRd + W_IncRd;
                    R_EnvNextP  <= W_EnvNext;
                    R_State     <= S_MUL;
                end

                S_MUL: begin
                    R_G     <= {1'b0, W_G23};
                    R_State <= S_MUL2;
                end

                S_MUL2: begin
                    R_P     <= W_P40;
                    R_State <= S_ADD;
                end

                // 累加、把相位与包络写回本声部
                S_ADD: begin
                    R_Sum <= R_Sum + W_Cont;
                    R_Phase[R_IdxP] <= R_PhaseNext;
                    R_Env[R_IdxP]   <= R_EnvNextP;
                    if (R_IdxP == 4'd15) begin
                        R_State <= S_OUT;
                    end else begin
                        R_Idx   <= R_IdxP + 4'd1;
                        R_State <= S_RD;
                    end
                end

                S_OUT: begin
                    SampleR <= W_Out & C_CRUSH_MASK;
                    ValidR  <= 1'b1;
                    R_State <= S_IDLE;
                end

                default: R_State <= S_IDLE;
            endcase
        end
    end

    // ---------------- 控制写口 ----------------
    always @(posedge I_Clk) begin
        if (I_Rst) begin
            for (k = 0; k < 16; k = k + 1) begin
                R_Inc[k]  <= 32'd0;
                R_Vel[k]  <= 7'd0;
                R_Wave[k] <= 2'd0;
                R_Gate[k] <= 1'b0;
            end
        end else begin
            if (I_CtrlWe) begin
                R_Inc[I_VoiceIdx]  <= I_Inc;
                R_Vel[I_VoiceIdx]  <= I_Vel;
                R_Wave[I_VoiceIdx] <= I_Wave;
            end
            if (I_GateWe) begin
                R_Gate[I_VoiceIdx] <= I_Gate;
            end
        end
    end

    assign O_Sample      = SampleR;
    assign O_SampleValid = ValidR;

    // ---------------- 占用图 ----------------
    // 打一拍给分配器用：路径从 16 个包络比较 + 优先级选择里挪出来
    integer j;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            O_Busy <= 16'd0;
        end else begin
            for (j = 0; j < 16; j = j + 1) begin
                O_Busy[j] <= R_Gate[j] | (R_Env[j] != 16'd0);
            end
        end
    end

endmodule
