// SHYqwq 26.10.19
// Module Name: Decoder_3_8
//
// 3-8 译码器，输出低有效
//

module Decoder_3_8(
    input  [2:0] I_Data,   // 待译码编号 0 ~ 7
    input        I_En,     // 译码使能，高有效
    output [7:0] O_Data    // 译码输出，低有效；使能无效时全 1
);

    assign O_Data = I_En ? ~(8'h01 << I_Data) : 8'hFF;

endmodule
