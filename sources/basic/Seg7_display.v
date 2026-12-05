// SHYqwq 26.10.19
// Module Name: Seg7_display
//
// 七段数码管显示
//
// Re: 26.12.02 补 A~F 十六进制段码

module Seg7_display(
    input  [3:0] I_Data,   // 待显示字节值0-F
    output [6:0] O_Seg     // 段码 {g,f,e,d,c,b,a}，低有效
);

    reg [6:0] SegR;

    always @(*) begin
        case (I_Data)
            4'd0:    SegR = 7'b1000000;
            4'd1:    SegR = 7'b1111001;
            4'd2:    SegR = 7'b0100100;
            4'd3:    SegR = 7'b0110000;
            4'd4:    SegR = 7'b0011001;
            4'd5:    SegR = 7'b0010010;
            4'd6:    SegR = 7'b0000010;
            4'd7:    SegR = 7'b1111000;
            4'd8:    SegR = 7'b0000000;
            4'd9:    SegR = 7'b0010000;
            4'hA:    SegR = 7'b0001000;
            4'hB:    SegR = 7'b0000011;
            4'hC:    SegR = 7'b1000110;
            4'hD:    SegR = 7'b0100001;
            4'hE:    SegR = 7'b0000110;
            4'hF:    SegR = 7'b0001110;
            default: SegR = 7'b1111111;
        endcase
    end

    assign O_Seg = SegR;

endmodule
