# FPGA_MIDI_SYNTHESIZER
使用FPGA开发板及pyseria串口通信实现的MIDI转8bit风WAV合成器

项目说明：
器件 xc7a100tcsg324-1
1. 键盘演奏：USB 键盘经板载 USB Host -> PIC24 -> PS/2 送入 FPGA，映射为音符并发声
2. 录制存储：演奏事件按 16 分音符量化后编码成 SMF 字节流，经 UART 发给 PC.
3. 回放读取：PC 端脚本把 .mid 经同一路 UART 送入 FPGA，解析后发声
板载 USB-UART：演奏模式 31250 8N1，文件模式 115200 8N1

- .mid 文件规范：https://docs.lchzh.net/learning/midi/smf1.1-cn#bm2-2
- 合成器逻辑：https://github.com/cosyfluf/8BIT-studio

写模式默认：4/4 拍、120 BPM、division = 500（1 tick = 1 ms，16 分音符 = 125 ticks）

合成：16 声部 pulse 25% / tri / saw + AR 包络，fs = 48.828 kHz

已例化：
- Clk_gen 时基 / Debounce 按键消抖 / Mode_sel 模式判读 / Seg7_scan 数码管扫描
- UART 字节通道（Baud_gen + Uart_tx + Uart_rx + Fifo_8_16）：模式 1 走 31250，其余走 115200
- 文件模式通路（File_ram + Smf_loader + Smf_prescan + Event_ram）
- 16 声部合成引擎（Voice_alloc + Synth_engine + Wave_gen + Env_ar + Pwm_dac）
- WM8960 音频通路（I2c_master + Wm8960_init + I2s_tx），模块走 Pmod JC

待加入：PS/2 接收、录制与主控 FSM

项目文件编码：GBK
目录：
- /sources *设计文件*
  - /basic *基础模块*
  - /func  *功能模块*
  - /main  *顶层模块*
- /sim     *仿真文件*
- /constrs *约束文件*
- /scripts *测试脚本*


| 编号 | 任务 | 依赖 | 需要外围模块 | 状态 |
| --- | --- | --- | --- | --- |
| T001 | 工程骨架、时钟分频、数码管与 LED 显示 | 无 | 否 | 完成 12-01（含下板验收） |
| T002 | UART 字节通道 + PC 端字节管道脚本 | T001 | 否（只要 USB 线） | 完成 12-03（含下板验收） |
| T003 | 文件缓冲 + SMF 解析与预扫描 | T002 | 否 | 完成 12-05（含下板验收） |
| T004 | 16 声部合成引擎 + 板载 PWM 出声 | T001 | 否 | 完成 12-08（含下板验收） |
| T005 | I2S 发送 + I2C 主机 + WM8960 初始化 | T001 | 仿真否，实测是 | 待开工 |
| T006 | PS/2 接收 + 25 键映射（C4–C6）+ 事件总线 | T001 | 仿真否，实测是 | 待开工 |
| T007 | 录制、16 分音符量化、SMF 编码与 UART 输出 | T002 T006 | 否 | 待开工 |
| T008 | 主控 FSM、模式切换、错误与状态显示 | T001 | 否 | 待开工 |
| T009 | 联调：键盘 → 16 声部 → I2S 出声 | T004 T005 T006 T008 | 是 | 待开工 |
| T010 | 联调：UART 收 sample.mid → 解析 → 回放出声 | T003 T005 T008 | 是 | 待开工 |

