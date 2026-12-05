// SHYqwq 26.12.05
// Module Name: Event_ram
//
// 16 384 x 32 bit 事件表，预扫描写入，回放（T010）按 1 ms tick 顺序读出。
// 表项编码 {delta[15:0], note[6:0], vel[6:0], type[1:0]}；
// type 0 note-off、1 note-on、2 结束。读口寄存输出，读延迟 1 拍。
//

module Event_ram (
    input         I_Clk,
    input         I_WrEn,     // 写使能，单周期
    input  [13:0] I_WrAddr,   // 写地址 0 ~ 16383
    input  [31:0] I_WrData,   // 写入表项
    input  [13:0] I_RdAddr,   // 读地址
    output [31:0] O_RdData    // 读数据，落后地址 1 拍
);

    (* ram_style = "block" *) reg [31:0] Mem [0:16383];
    reg [31:0] RdData;

    always @(posedge I_Clk) begin
        if (I_WrEn) begin
            Mem[I_WrAddr] <= I_WrData;
        end
        RdData <= Mem[I_RdAddr];
    end

    assign O_RdData = RdData;

endmodule
