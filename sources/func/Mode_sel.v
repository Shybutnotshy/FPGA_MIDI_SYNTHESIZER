// SHYqwq 26.12.01
// Module Name: Mode_sel
//
// 模式选择
//   SW0 = 1 -> 键盘演奏
//   SW1 = 1 -> 录制存储
//   SW2 = 1 -> .mid读取
//   全 0    -> 待机
// 多位同时按下视为非法：模式保持上一次的有效值。
//

module Mode_sel(
    input  I_Clk,
    input  I_Rst,         // 同步复位，高有效
    input  [2:0] I_Sw,    // 模式开关 SW2..SW0
    output [1:0] O_Mode,  // 当前模式 0 ~ 3
    output O_Err,         // 非法开关态标志
    output [2:0] O_SwIdx  // 开关编号 0 ~ 2
);

    reg [1:0] ModeR;
    reg       ErrR;

    wire [7:0] W_EncIn  = {5'b11111, ~I_Sw}; // 输入信号扩展为8位
    wire [2:0] W_EncIdxN;                    // 编码器输出（低有效）
    wire [2:0] W_SwIdx  = ~W_EncIdxN;        // 编码器输出取反

    // 3 位开关里 1 的个数，0 个为待机，1 个为合法，2 个及以上为非法
    wire [1:0] W_SwCnt = {1'b0, I_Sw[2]} + {1'b0, I_Sw[1]} + {1'b0, I_Sw[0]};

    Encoder_8_3_Pri u_enc83 (
        .I_Data (W_EncIn),
        .I_EI   (1'b0),
        .O_Data (W_EncIdxN)
    );

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            ModeR <= 2'd0;
            ErrR  <= 1'b0;
        end else if (W_SwCnt == 2'd0) begin
            ModeR <= 2'd0;                       // 全部拨下：待机
            ErrR  <= 1'b0;
        end else if (W_SwCnt == 2'd1) begin
            ModeR <= W_SwIdx[1:0] + 2'd1;        // 编号 0/1/2 对应模式 1/2/3
            ErrR  <= 1'b0;
        end else begin
            ErrR  <= 1'b1;                       // 多位同时按下：模式保持不变
        end
    end

    assign O_Mode  = ModeR;
    assign O_Err   = ErrR;
    assign O_SwIdx = W_SwIdx;

endmodule
