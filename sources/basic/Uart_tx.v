// SHYqwq 26.12.02
// Module Name: Uart_tx
//
// UART 8N1 发送
//

module Uart_tx (
    input        I_Clk,
    input        I_Rst,      // 同步复位，高有效
    input        I_Start,    // 单周期起帧脉冲，busy 时忽略
    input  [7:0] I_Data,     // 待发字节，LSB 先出
    input        I_BitTick,  // 每位一个单周期脉冲
    output reg   O_Tx,       // 串行输出
    output       O_Busy,     // 正在发帧
    output       O_Done,     // 帧结束单周期脉冲
    output       O_Sync      // 起帧对齐脉冲，接 Baud_gen 的 I_Sync
);

    reg        Busy;
    reg  [3:0] BitIdx;    // 0~7 数据位，8 停止位，9 收尾
    reg  [7:0] Shifter;

    assign O_Busy = Busy;
    assign O_Sync = I_Start & ~Busy;
    assign O_Done = Busy & (BitIdx == 4'd9) & I_BitTick;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            Busy    <= 1'b0;
            BitIdx  <= 4'd0;
            Shifter <= 8'd0;
            O_Tx    <= 1'b1;
        end else if (!Busy) begin
            O_Tx <= 1'b1;
            if (I_Start) begin
                Busy    <= 1'b1;
                BitIdx  <= 4'd0;
                Shifter <= I_Data;
                O_Tx    <= 1'b0;          // 起始位
            end
        end else if (I_BitTick) begin
            if (BitIdx == 4'd9) begin
                Busy   <= 1'b0;           // 停止位已满一位
                BitIdx <= 4'd0;
            end else begin
                BitIdx <= BitIdx + 4'd1;
                case (BitIdx)
                    4'd0: O_Tx <= Shifter[0];
                    4'd1: O_Tx <= Shifter[1];
                    4'd2: O_Tx <= Shifter[2];
                    4'd3: O_Tx <= Shifter[3];
                    4'd4: O_Tx <= Shifter[4];
                    4'd5: O_Tx <= Shifter[5];
                    4'd6: O_Tx <= Shifter[6];
                    4'd7: O_Tx <= Shifter[7];
                    default: O_Tx <= 1'b1;    // 停止位
                endcase
            end
        end
    end

endmodule
