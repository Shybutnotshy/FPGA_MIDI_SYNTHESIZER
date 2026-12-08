// SHYqwq 26.10.19
// Module Name: Encoder_8_3_Pri
//
// 8-3 优先级编码器
//

module Encoder_8_3_Pri(
    input  [7:0] I_Data,   // 待编码输入，低有效
    input        I_EI,     // 使能，高有效；无效时输出全 1
    output [2:0] O_Data    // 编号取反输出
);

    reg [2:0] DataR;

    always @(*) begin
        if (I_EI) begin
            DataR = 3'b111;
        end else if (I_Data == 8'hFF) begin
            DataR = 3'b111;
        end else if (!I_Data[7]) begin
            DataR = ~3'd7;
        end else if (!I_Data[6]) begin
            DataR = ~3'd6;
        end else if (!I_Data[5]) begin
            DataR = ~3'd5;
        end else if (!I_Data[4]) begin
            DataR = ~3'd4;
        end else if (!I_Data[3]) begin
            DataR = ~3'd3;
        end else if (!I_Data[2]) begin
            DataR = ~3'd2;
        end else if (!I_Data[1]) begin
            DataR = ~3'd1;
        end else begin
            DataR = ~3'd0;
        end
    end

    assign O_Data = DataR;

endmodule
