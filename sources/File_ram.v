// SHYqwq 26.12.05
// Module Name: File_ram
//
// 64 KiB 字节缓冲，加载期由 UART 写入，预扫描期按字节读出。
// 读口寄存输出，读延迟 1 拍；推断为块 RAM（ram_style = "block"）。
//

module File_ram (
    input        I_Clk,
    input        I_WrEn,     // 写使能，单周期
    input  [15:0] I_WrAddr,  // 写地址 0 ~ 65535
    input  [7:0]  I_WrData,  // 写入字节
    input  [15:0] I_RdAddr,  // 读地址
    output [7:0]  O_RdData   // 读数据，落后地址 1 拍
);

    (* ram_style = "block" *) reg [7:0] Mem [0:65535];
    reg [7:0] RdData;

    always @(posedge I_Clk) begin
        if (I_WrEn) begin
            Mem[I_WrAddr] <= I_WrData;
        end
        RdData <= Mem[I_RdAddr];
    end

    assign O_RdData = RdData;

endmodule
