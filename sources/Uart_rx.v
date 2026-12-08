// SHYqwq 26.12.02
// Module Name: Uart_rx
//
// UART 8N1 接收：输入两级同步 -> 起始位下降沿 -> 半位后复核 -> 8 个中点采样 -> 停止位校验
// 收满一字节置 O_Valid 并保持，I_Ack 取走后清；未取走又收满记 O_Overrun
//

module Uart_rx (
    input        I_Clk,
    input        I_Rst,       // 同步复位，高有效
    input        I_Rx,        // 串行输入（异步）
    input        I_MidTick,   // 位中点单周期脉冲
    output       O_Sync,      // 起始位对齐脉冲，接 Baud_gen 的 I_Sync
    output [7:0] O_Data,      // 收到的字节
    output       O_Valid,     // 有新字节，保持到 I_Ack
    input        I_Ack,       // 取走数据
    output       O_FrameErr,  // 停止位为 0，单周期
    output       O_Overrun    // 上一字节未取走又收满，单周期
);

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    reg [1:0] St;
    reg [1:0] SyncR;      // 异步输入同步
    reg       RxD;        // 上一拍同步值，用来取下降沿
    reg [2:0] BitIdx;
    reg [7:0] Shifter;
    reg [7:0] DataR;
    reg       ValidR;
    reg       SyncRq;
    reg       FrameErrR;
    reg       OverrunR;

    wire W_Rx = SyncR[1];

    assign O_Sync     = SyncRq;
    assign O_Data     = DataR;
    assign O_Valid    = ValidR;
    assign O_FrameErr = FrameErrR;
    assign O_Overrun  = OverrunR;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            SyncR     <= 2'b11;
            RxD       <= 1'b1;
            St        <= S_IDLE;
            BitIdx    <= 3'd0;
            Shifter   <= 8'd0;
            DataR     <= 8'd0;
            ValidR    <= 1'b0;
            SyncRq    <= 1'b0;
            FrameErrR <= 1'b0;
            OverrunR  <= 1'b0;
        end else begin
            SyncR     <= {SyncR[0], I_Rx};
            RxD       <= W_Rx;
            SyncRq    <= 1'b0;
            FrameErrR <= 1'b0;
            OverrunR  <= 1'b0;
            if (ValidR && I_Ack) ValidR <= 1'b0;

            case (St)
                S_IDLE: begin
                    if (RxD && !W_Rx) begin      // 起始位下降沿
                        St     <= S_START;
                        BitIdx <= 3'd0;          // 每帧从第 0 位重新数，不然下一帧会把 BitIdx=7 当成结束
                        SyncRq <= 1'b1;
                    end
                end
                S_START: begin
                    if (I_MidTick) begin
                        if (!W_Rx) St <= S_DATA; // 半位后仍为低，确认起始位
                        else       St <= S_IDLE;
                    end
                end
                S_DATA: begin
                    if (I_MidTick) begin
                        Shifter[BitIdx] <= W_Rx;
                        if (BitIdx == 3'd7) St <= S_STOP;
                        else                BitIdx <= BitIdx + 3'd1;
                    end
                end
                S_STOP: begin
                    if (I_MidTick) begin
                        if (W_Rx) begin
                            if (ValidR) OverrunR <= 1'b1;
                            else begin
                                DataR  <= Shifter;
                                ValidR <= 1'b1;
                            end
                        end else begin
                            FrameErrR <= 1'b1;
                        end
                        St <= S_IDLE;
                    end
                end
                default: St <= S_IDLE;
            endcase
        end
    end

endmodule
