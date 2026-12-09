# SHYqwq 26.12.01
# File Name: MIDI_top_xdc.xdc
#
# Re: 26.12.02  补充 USB-UART 约束
# Re: 26.12.03  补 CFGBVS 与 CONFIG_VOLTAGE，消掉实现阶段的 DRC 23-20
# Re: 26.12.08  补板载单声道音频 A11（AUD_PWM，开漏）
# Re: 26.12.09  补 WM8960 模块：Pmod JC 上的 I2C（开漏）与 I2S 五根线
# Re: 26.12.09  WORK005_Q2：按现场接线改 JC 脚位（BCLK=JC1、LRCK=JC2、SDA=JC3、SCL=JC4）
# Re: 26.12.09  WORKREPORT005：按模块 P2 的物理顺序重排 JC1..JC7（LRCK/BCLK/SCL/SDA/SDATA）

## 配置存储体电压（Nexys4 DDR bank 0 为 3.3 V），不写会在 write_bitstream 时报 DRC 23-20
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]

## 100 MHz 系统时钟
set_property -dict { PACKAGE_PIN E3    IOSTANDARD LVCMOS33 } [get_ports I_Clk]
create_clock -add -name sys_clk -period 10.000 -waveform {0 5} [get_ports I_Clk]

## CPU 复位按键，低有效
set_property -dict { PACKAGE_PIN C12   IOSTANDARD LVCMOS33 } [get_ports I_Rst_n]

## 模式开关 SW2..SW0（one-hot）
set_property -dict { PACKAGE_PIN J15   IOSTANDARD LVCMOS33 } [get_ports {I_SwMode[0]}]
set_property -dict { PACKAGE_PIN L16   IOSTANDARD LVCMOS33 } [get_ports {I_SwMode[1]}]
set_property -dict { PACKAGE_PIN M13   IOSTANDARD LVCMOS33 } [get_ports {I_SwMode[2]}]

## 按键：中 / 上 / 下 / 左 / 右
set_property -dict { PACKAGE_PIN N17   IOSTANDARD LVCMOS33 } [get_ports I_BtnC]
set_property -dict { PACKAGE_PIN M18   IOSTANDARD LVCMOS33 } [get_ports I_BtnU]
set_property -dict { PACKAGE_PIN P18   IOSTANDARD LVCMOS33 } [get_ports I_BtnD]
set_property -dict { PACKAGE_PIN P17   IOSTANDARD LVCMOS33 } [get_ports I_BtnL]
set_property -dict { PACKAGE_PIN M17   IOSTANDARD LVCMOS33 } [get_ports I_BtnR]

## 16 位 LED，高电平点亮
set_property -dict { PACKAGE_PIN H17   IOSTANDARD LVCMOS33 } [get_ports {O_Led[0]}]
set_property -dict { PACKAGE_PIN K15   IOSTANDARD LVCMOS33 } [get_ports {O_Led[1]}]
set_property -dict { PACKAGE_PIN J13   IOSTANDARD LVCMOS33 } [get_ports {O_Led[2]}]
set_property -dict { PACKAGE_PIN N14   IOSTANDARD LVCMOS33 } [get_ports {O_Led[3]}]
set_property -dict { PACKAGE_PIN R18   IOSTANDARD LVCMOS33 } [get_ports {O_Led[4]}]
set_property -dict { PACKAGE_PIN V17   IOSTANDARD LVCMOS33 } [get_ports {O_Led[5]}]
set_property -dict { PACKAGE_PIN U17   IOSTANDARD LVCMOS33 } [get_ports {O_Led[6]}]
set_property -dict { PACKAGE_PIN U16   IOSTANDARD LVCMOS33 } [get_ports {O_Led[7]}]
set_property -dict { PACKAGE_PIN V16   IOSTANDARD LVCMOS33 } [get_ports {O_Led[8]}]
set_property -dict { PACKAGE_PIN T15   IOSTANDARD LVCMOS33 } [get_ports {O_Led[9]}]
set_property -dict { PACKAGE_PIN U14   IOSTANDARD LVCMOS33 } [get_ports {O_Led[10]}]
set_property -dict { PACKAGE_PIN T16   IOSTANDARD LVCMOS33 } [get_ports {O_Led[11]}]
set_property -dict { PACKAGE_PIN V15   IOSTANDARD LVCMOS33 } [get_ports {O_Led[12]}]
set_property -dict { PACKAGE_PIN V14   IOSTANDARD LVCMOS33 } [get_ports {O_Led[13]}]
set_property -dict { PACKAGE_PIN V12   IOSTANDARD LVCMOS33 } [get_ports {O_Led[14]}]
set_property -dict { PACKAGE_PIN V11   IOSTANDARD LVCMOS33 } [get_ports {O_Led[15]}]

## 数码管段码：O_Seg[0..6] = CA..CG，低有效
set_property -dict { PACKAGE_PIN T10   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[0]}]
set_property -dict { PACKAGE_PIN R10   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[1]}]
set_property -dict { PACKAGE_PIN K16   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[2]}]
set_property -dict { PACKAGE_PIN K13   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[3]}]
set_property -dict { PACKAGE_PIN P15   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[4]}]
set_property -dict { PACKAGE_PIN T11   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[5]}]
set_property -dict { PACKAGE_PIN L18   IOSTANDARD LVCMOS33 } [get_ports {O_Seg[6]}]
set_property -dict { PACKAGE_PIN H15   IOSTANDARD LVCMOS33 } [get_ports O_Dp]

## 数码管位选：AN0 为最右一位，低有效
set_property -dict { PACKAGE_PIN J17   IOSTANDARD LVCMOS33 } [get_ports {O_An[0]}]
set_property -dict { PACKAGE_PIN J18   IOSTANDARD LVCMOS33 } [get_ports {O_An[1]}]
set_property -dict { PACKAGE_PIN T9    IOSTANDARD LVCMOS33 } [get_ports {O_An[2]}]
set_property -dict { PACKAGE_PIN J14   IOSTANDARD LVCMOS33 } [get_ports {O_An[3]}]
set_property -dict { PACKAGE_PIN P14   IOSTANDARD LVCMOS33 } [get_ports {O_An[4]}]
set_property -dict { PACKAGE_PIN T14   IOSTANDARD LVCMOS33 } [get_ports {O_An[5]}]
set_property -dict { PACKAGE_PIN K2    IOSTANDARD LVCMOS33 } [get_ports {O_An[6]}]
set_property -dict { PACKAGE_PIN U13   IOSTANDARD LVCMOS33 } [get_ports {O_An[7]}]

## 板载 USB-UART（FT2232HQ 通道 B）：C4 收、D4 发
set_property -dict { PACKAGE_PIN C4    IOSTANDARD LVCMOS33 } [get_ports I_UartRx]
set_property -dict { PACKAGE_PIN D4    IOSTANDARD LVCMOS33 } [get_ports O_UartTx]

## 板载单声道音频：A11 = AUD_PWM，经 4 阶低通到 J8（MONO AUDIO OUTPUT）
## 开漏驱动（逻辑 1 = 高阻），板上已有上拉到模拟 3.3 V，内部上下拉都不加
set_property -dict { PACKAGE_PIN A11   IOSTANDARD LVCMOS33 } [get_ports O_AudPwm]

## WM8960 立体声编解码模块：Pmod JC（2x6 排针，JC5/JC11 = GND，JC6/JC12 = 3.3 V）
## 模块 P2 是 2x8 排针，用 8 根杜邦线接（26.12.09 WORKREPORT005 改线，按 P2 的物理顺序排）：
##   P2.11/12 LRCLK -> JC1 = K1   P2.9/10  CLK  -> JC2 = F6   P2.7 SCL -> JC3 = J2
##   P2.5    SDA   -> JC4 = G6    P2.13 DAC     -> JC7 = E7
##   P2.3/4  GND   -> JC5         P2.1/2  3.3 V -> JC6        P2.15/16 MCLK 不接
## I2C 是开漏：模块上已有 10 k 上拉，FPGA 侧只拉低/释放；XDC 再加 PULLUP 兜底，
## 不加 PULLDOWN（会把总线拉死）
set_property -dict { PACKAGE_PIN J2    IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports IO_I2cScl]
set_property -dict { PACKAGE_PIN G6    IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports IO_I2cSda]
## I2S：codec 是主机，BCLK/LRCK 是异步输入，板上没有源端匹配，直接进两级同步
set_property -dict { PACKAGE_PIN F6    IOSTANDARD LVCMOS33 } [get_ports I_I2sBclk]
set_property -dict { PACKAGE_PIN K1    IOSTANDARD LVCMOS33 } [get_ports I_I2sLrck]
set_property -dict { PACKAGE_PIN E7    IOSTANDARD LVCMOS33 } [get_ports O_I2sSdata]

## 数码管扫描时钟：由 Divider 从 100 MHz 分频得到，1 kHz（100000 分频）
## 只驱动扫描逻辑，扫描域与主时钟域异步，跨域数据在 Seg7_scan 里打两拍
create_generated_clock -name clk_scan -source [get_ports I_Clk] -divide_by 100000 \
    [get_pins u_clk_gen/u_divider/O_Clk_reg/Q]
set_clock_groups -asynchronous -group [get_clocks sys_clk] -group [get_clocks clk_scan]
