// SHYqwq 26.11.09
// Module Name: JK_FF
//
// 带异步复位的 JK 触发器：00 保持 / 01 清零 / 10 置一 / 11 翻转
//

module JK_FF(
    input  I_Clk,
    input  I_J,
    input  I_K,
    input  I_Rst_n,
    output reg O_Q1
);

    always @(posedge I_Clk or negedge I_Rst_n) begin
        if (!I_Rst_n) begin
            O_Q1 <= 1'b0;
        end else begin
            case ({I_J, I_K})
                2'b00: O_Q1 <= O_Q1;
                2'b01: O_Q1 <= 1'b0;
                2'b10: O_Q1 <= 1'b1;
                2'b11: O_Q1 <= ~O_Q1;
            endcase
        end
    end

endmodule
