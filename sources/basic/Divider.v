// SHYqwq 26.11.16
// Module Name: Divider
//
// 分频器：输出占空比 50% 的方波，周期为 C_DIV_FACTOR 个输入时钟
//
// Re: 26.12.01 接口统一 I_/O_ 前缀，参数与内部寄存器按 C_/首字母大写命名

module Divider #(
    parameter [31:0] C_DIV_FACTOR = 32'd20   // 输出方波周期，单位输入时钟
)(
    input  I_Clk,      // 输入时钟，上升沿有效
    input  I_Rst,      // 同步复位，高有效
    output reg O_Clk   // 输出方波，先高后低
);

    localparam [31:0] C_HALF_PERIOD = C_DIV_FACTOR / 2;
    reg [31:0] Cnt;

    always @(posedge I_Clk) begin
        if (I_Rst) begin
            O_Clk <= 1'b0;
            Cnt   <= 32'd0;
        end else if (Cnt == C_HALF_PERIOD - 1) begin
            Cnt   <= 32'd0;
            O_Clk <= ~O_Clk;
        end else begin
            Cnt <= Cnt + 32'd1;
        end
    end

    initial begin
        O_Clk <= 1'b0;
    end

endmodule
