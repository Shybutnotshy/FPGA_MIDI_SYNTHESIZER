// SHYqwq 26.12.08
// Module Name: Env_ar
//
// AR 包络的次态逻辑（纯组合，状态放在 Synth_engine 的声部表里）
// 门控有效时每个样本加一次 Attack，门控无效时每个样本减一次 Release，满幅保持、无 decay/sustain
// 默认 A = 5 ms（步长 269，约 244 个样本）、R = 120 ms（步长 11，约 5 958 个样本），fs = 48.828 kHz
//

module Env_ar #(
    parameter [15:0] C_ATK_STEP = 16'd269,      // 起音每样本步长：65535/269 ≈ 244 样本 ≈ 5.0 ms
    parameter [15:0] C_REL_STEP = 16'd11,       // 释音每样本步长：65535/11 ≈ 5958 样本 ≈ 122 ms
    parameter [15:0] C_MAX      = 16'd65535     // 满幅
)(
    input  [15:0] I_Env,                          // 当前包络值
    input         I_Gate,                         // 1 = 按下（起音），0 = 松开（释音）
    output [15:0] O_Env                           // 下一个样本的包络值
);

    wire [16:0] W_Atk = {1'b0, I_Env} + {1'b0, C_ATK_STEP};

    assign O_Env = I_Gate ? ((W_Atk > {1'b0, C_MAX}) ? C_MAX : W_Atk[15:0])
                          : ((I_Env > C_REL_STEP) ? (I_Env - C_REL_STEP) : 16'd0);

endmodule
