// SHYqwq 26.12.03
// Module Name: Fifo_8_16
//
// 8 位宽、16 深的循环FIFO
//

module Fifo_8_16 (
    input        I_Clk,
    input        I_Rst,      // 同步复位，高有效
    input        I_WrEn,     // 写入使能，单周期，满时忽略
    input  [7:0] I_Data,     // 写入字节
    output       O_Full,     // 满
    input        I_RdEn,     // 弹出队首，单周期，空时忽略
    output [7:0] O_Data,     // 队首字节（组合输出，空时内容无意义）
    output       O_Empty     // 空
);

    (* ram_style = "registers" *) reg [7:0] Mem [0:15];
    reg [3:0] WrPtr;
    reg [3:0] RdPtr;
    reg [4:0] Count;

    wire W_DoWr = I_WrEn & ~O_Full;
    wire W_DoRd = I_RdEn & ~O_Empty;

    assign O_Full  = (Count == 5'd16);
    assign O_Empty = (Count == 5'd0);
    assign O_Data  = Mem[RdPtr];

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            WrPtr <= 4'd0;
            RdPtr <= 4'd0;
            Count <= 5'd0;
        end else begin
            if (W_DoWr) begin
                Mem[WrPtr] <= I_Data;
                WrPtr      <= WrPtr + 4'd1;
            end
            if (W_DoRd) begin
                RdPtr      <= RdPtr + 4'd1;
            end
            case ({W_DoWr, W_DoRd})
                2'b10:   Count <= Count + 5'd1;
                2'b01:   Count <= Count - 5'd1;
                default: Count <= Count;
            endcase
        end
    end

endmodule
