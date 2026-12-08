`timescale 1ns / 1ps

// SHYqwq 26.12.08
// Module Name: Voice_alloc_tb
//
// 声部分配：按到达顺序填空闲声部、同音同通道合并计数、note-off 找回声部、
// 满 16 路丢新音、忙声部（释音未完成）不复用、通道到波形的查表、音高增量表

module Voice_alloc_tb;

    reg         I_Clk;
    reg         I_Rst;
    reg         I_EvValid;
    reg         I_EvOn;
    reg  [6:0]  I_EvNote;
    reg  [6:0]  I_EvVel;
    reg  [3:0]  I_EvCh;
    wire        O_EvReady;
    reg  [15:0] I_Busy;
    wire        O_CtrlWe;
    wire        O_GateWe;
    wire [3:0]  O_VoiceIdx;
    wire [31:0] O_Inc;
    wire [6:0]  O_Vel;
    wire [1:0]  O_Wave;
    wire        O_Gate;

    integer CheckCnt;
    integer FailCnt;
    integer v;

    initial I_Clk = 1'b0;
    always #5 I_Clk = ~I_Clk;

    Voice_alloc u_dut (
        .I_Clk      (I_Clk),
        .I_Rst      (I_Rst),
        .I_EvValid  (I_EvValid),
        .I_EvOn     (I_EvOn),
        .I_EvNote   (I_EvNote),
        .I_EvVel    (I_EvVel),
        .I_EvCh     (I_EvCh),
        .O_EvReady  (O_EvReady),
        .I_Busy     (I_Busy),
        .O_CtrlWe   (O_CtrlWe),
        .O_GateWe   (O_GateWe),
        .O_VoiceIdx (O_VoiceIdx),
        .O_Inc      (O_Inc),
        .O_Vel      (O_Vel),
        .O_Wave     (O_Wave),
        .O_Gate     (O_Gate)
    );

    // 期望的相位增量（与 Voice_alloc 里的表同源，只列 tb 用到的音高）
    function [31:0] inc_of;
        input [6:0] n;
        begin
            case (n)
                7'd40: inc_of = 32'd7248587;
                7'd41: inc_of = 32'd7679610;
                7'd42: inc_of = 32'd8136263;
                7'd43: inc_of = 32'd8620071;
                7'd44: inc_of = 32'd9132647;
                7'd45: inc_of = 32'd9675702;
                7'd46: inc_of = 32'd10251050;
                7'd47: inc_of = 32'd10860609;
                7'd48: inc_of = 32'd11506414;
                7'd49: inc_of = 32'd12190621;
                7'd60: inc_of = 32'd23012828;
                7'd64: inc_of = 32'd28994347;
                7'd67: inc_of = 32'd34480283;
                7'd72: inc_of = 32'd46025656;
                7'd76: inc_of = 32'd57988693;
                7'd99: inc_of = 32'd218936151;
                7'd100: inc_of = 32'd231954772;
                default: inc_of = 32'd0;
            endcase
        end
    endfunction

    task chk32;
        input [31:0] got;
        input [31:0] exp;
        input [8*12-1:0] tag;
        begin
            CheckCnt = CheckCnt + 1;
            if (got !== exp) begin
                FailCnt = FailCnt + 1;
                $display("   FAIL: %0s = %0d, expect %0d", tag, got, exp);
            end
        end
    endtask

    // 打一个事件，并在同一拍比对分配器给出的组合输出
    task do_ev;
        input        on;
        input [6:0]  note;
        input [3:0]  ch;
        input        exp_ctrl;
        input        exp_gate_we;
        input        exp_gate;
        input [3:0]  exp_idx;
        input [1:0]  exp_wave;
        begin
            I_EvOn    = on;
            I_EvNote  = note;
            I_EvCh    = ch;
            I_EvVel   = 7'd100;
            I_EvValid = 1'b1;
            #1;
            chk32(O_CtrlWe,   {31'd0, exp_ctrl},    "ctrl_we");
            chk32(O_GateWe,   {31'd0, exp_gate_we}, "gate_we");
            chk32(O_Gate,     {31'd0, exp_gate},    "gate");
            chk32(O_VoiceIdx, {28'd0, exp_idx},     "voice");
            chk32(O_Inc,      inc_of(note),         "inc");
            chk32(O_Wave,     {30'd0, exp_wave},    "wave");
            chk32(O_Vel,      32'd100,              "vel");
            @(posedge I_Clk);
            I_EvValid <= 1'b0;
            @(posedge I_Clk);
        end
    endtask

    initial begin
        CheckCnt   = 0;
        FailCnt    = 0;
        I_Rst      = 1'b1;
        I_EvValid  = 1'b0;
        I_EvOn     = 1'b0;
        I_EvNote   = 7'd0;
        I_EvVel    = 7'd0;
        I_EvCh     = 4'd0;
        I_Busy     = 16'd0;

        repeat (3) @(posedge I_Clk);
        I_Rst <= 1'b0;
        @(posedge I_Clk);

        // ---------------- 基本分配 ----------------
        $display("Voice_alloc: first note-on takes voice 0, pulse wave on ch0");
        do_ev(1'b1, 7'd60, 4'd0, 1'b1, 1'b1, 1'b1, 4'd0, 2'd0);

        $display("Voice_alloc: second note-on takes voice 1, triangle on ch4");
        do_ev(1'b1, 7'd64, 4'd4, 1'b1, 1'b1, 1'b1, 4'd1, 2'd1);

        $display("Voice_alloc: same note and channel merges into voice 0 without a write");
        do_ev(1'b1, 7'd60, 4'd0, 1'b0, 1'b0, 1'b0, 4'd0, 2'd0);

        $display("Voice_alloc: first note-off only drops the reference count");
        do_ev(1'b0, 7'd60, 4'd0, 1'b0, 1'b0, 1'b0, 4'd0, 2'd0);

        $display("Voice_alloc: second note-off releases voice 0");
        do_ev(1'b0, 7'd60, 4'd0, 1'b0, 1'b1, 1'b0, 4'd0, 2'd0);

        $display("Voice_alloc: note-off for a note that is not playing writes nothing");
        do_ev(1'b0, 7'd99, 4'd0, 1'b0, 1'b0, 1'b0, 4'd0, 2'd0);

        $display("Voice_alloc: the freed voice 0 is taken again");
        do_ev(1'b1, 7'd60, 4'd0, 1'b1, 1'b1, 1'b1, 4'd0, 2'd0);

        // ---------------- 通道到波形 ----------------
        $display("Voice_alloc: ch10 maps to sawtooth on voice 2");
        do_ev(1'b1, 7'd67, 4'd10, 1'b1, 1'b1, 1'b1, 4'd2, 2'd2);

        $display("Voice_alloc: ch3 maps to pulse on voice 3");
        do_ev(1'b1, 7'd72, 4'd3, 1'b1, 1'b1, 1'b1, 4'd3, 2'd0);

        $display("Voice_alloc: ch9 maps to triangle on voice 4");
        do_ev(1'b1, 7'd76, 4'd9, 1'b1, 1'b1, 1'b1, 4'd4, 2'd1);

        // ---------------- 忙声部不复用 ----------------
        $display("Voice_alloc: a free but still releasing voice 5 is skipped");
        I_Busy = 16'h0020;
        do_ev(1'b1, 7'd48, 4'd1, 1'b1, 1'b1, 1'b1, 4'd6, 2'd0);

        $display("Voice_alloc: fill voices 7..14 with notes 40..47");
        for (v = 0; v < 8; v = v + 1) begin
            I_Busy = 16'h0020;
            do_ev(1'b1, 40 + v[6:0], 4'd1, 1'b1, 1'b1, 1'b1, 7 + v[3:0], 2'd0);
        end

        $display("Voice_alloc: the last free voice 15 takes note 49");
        I_Busy = 16'h0020;
        do_ev(1'b1, 7'd49, 4'd1, 1'b1, 1'b1, 1'b1, 4'd15, 2'd0);

        $display("Voice_alloc: a 17th note-on is dropped when all voices are taken");
        I_Busy = 16'h0020;
        do_ev(1'b1, 7'd100, 4'd0, 1'b0, 1'b0, 1'b0, 4'd0, 2'd0);

        // ---------------- 释音完成后可复用 ----------------
        $display("Voice_alloc: releasing voice 6 makes it available again");
        I_Busy = 16'h0020;
        do_ev(1'b0, 7'd48, 4'd1, 1'b0, 1'b1, 1'b0, 4'd6, 2'd0);

        $display("Voice_alloc: the released voice 6 takes the next note-on");
        I_Busy = 16'h0020;
        do_ev(1'b1, 7'd100, 4'd0, 1'b1, 1'b1, 1'b1, 4'd6, 2'd0);

        // ---------------- 复位 ----------------
        $display("Voice_alloc: reset frees every voice again");
        I_Rst <= 1'b1;
        repeat (3) @(posedge I_Clk);
        I_Rst <= 1'b0;
        @(posedge I_Clk);
        I_Busy = 16'd0;
        do_ev(1'b1, 7'd60, 4'd0, 1'b1, 1'b1, 1'b1, 4'd0, 2'd0);

        $display("Voice_alloc: ready is always high (single cycle allocate)");
        CheckCnt = CheckCnt + 1;
        if (O_EvReady !== 1'b1) begin
            FailCnt = FailCnt + 1;
            $display("   FAIL: ready = %b", O_EvReady);
        end

        if (FailCnt == 0) $display("TEST PASSED (%0d checks)", CheckCnt);
        else              $display("TEST FAILED (%0d of %0d checks)", FailCnt, CheckCnt);
        $finish;
    end

    initial begin
        #2000000;
        $display("TEST FAILED (timeout)");
        $finish;
    end

endmodule
