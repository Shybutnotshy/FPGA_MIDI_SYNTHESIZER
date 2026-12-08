// SHYqwq 26.11.16
// Module Name: Counter_8
//
// 模 8计数器
//

module Counter_8(
    input  I_Clk,       // 计数时钟，上升沿有效
    input  I_Rst_n,     // 异步复位，低有效
    output [2:0] O_Count // 计数值 0 ~ 7
);

    wire Q0, Q1, Q2;
    wire J0, K0, J1, K1, J2, K2;

    assign J0 = 1'b1;
    assign K0 = 1'b1;

    assign J1 = Q0;
    assign K1 = Q0;

    assign J2 = Q0 & Q1;
    assign K2 = Q0 & Q1;

    JK_FF u_ff0 (
        .I_Clk   (I_Clk),
        .I_J     (J0),
        .I_K     (K0),
        .I_Rst_n (I_Rst_n),
        .O_Q1    (Q0)
    );

    JK_FF u_ff1 (
        .I_Clk   (I_Clk),
        .I_J     (J1),
        .I_K     (K1),
        .I_Rst_n (I_Rst_n),
        .O_Q1    (Q1)
    );

    JK_FF u_ff2 (
        .I_Clk   (I_Clk),
        .I_J     (J2),
        .I_K     (K2),
        .I_Rst_n (I_Rst_n),
        .O_Q1    (Q2)
    );

    assign O_Count = {Q2, Q1, Q0};

endmodule
