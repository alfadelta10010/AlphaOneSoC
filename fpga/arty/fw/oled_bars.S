# Board-only: PmodOLEDrgb (SSD1331 96x64) full-screen 8 colour bars, kept lit.
# Never writes MB_FINISH / syscon FINISH (that powers the chip off and drops VCCEN/RES#).
# Clock 52.63 MHz (1 mtime tick = 1 clock). Delays in clocks:
#   RES# low        530 clk  (~10 us, >= 3 us)
#   after VCCEN   600000 clk (~11.4 ms, >= 10 ms)
#   before 0xAF  5300000 clk (~100.7 ms, >= 100 ms)
#   toggle      52630000 clk (~1.0 s)
# Wraparound-safe wait (unsigned elapsed compare), unlike periph.h DELAY.
#include "periph.h"
#ifndef OLED_BAUD
#define OLED_BAUD 4
#endif
.macro WAITC n
    li   t6, MTIME
    lw   t5, 0(t6)
    li   t3, \n
89: lw   t4, 0(t6)
    sub  t4, t4, t5
    bltu t4, t3, 89b
.endm
.macro BUSYW
89: lw   t0, G_CTRL(s1)
    andi t0, t0, 0x100
    bnez t0, 89b
.endm
.macro OUT v
    li   t0, \v
    sw   t0, G_OUT(s1)
.endm
# one command byte: CS# low cmd, byte, wait BUSY, CS# high
.macro CMD reg
    OUT  0xC8
    sw   \reg, S_TXDATA(s1)
    BUSYW
    OUT  0xCD
.endm
    .section .text.init
    .globl _start
_start:
    li   s11, SYSCON
    MB_INIT
    li   s1, GPIO
    WAITC 530
    OUT  0xC9
    WAITC 600000
    li   t0, OLED_BAUD
    sw   t0, S_BAUD(s1)
    li   t0, 1
    sw   t0, G_CTRL(s1)
    OUT  0xC8
    la   a0, init
    la   a1, init_end
1:  lbu  t0, 0(a0)
    sw   t0, S_TXDATA(s1)
    addi a0, a0, 1
    bltu a0, a1, 1b
    OUT  0xCC
    li   s2, 64                  # rows
2:  la   s3, cols
    li   s4, 8                   # bars per row
3:  lbu  t1, 0(s3)               # high byte
    lbu  t2, 1(s3)               # low byte
    li   s5, 12                  # 12 columns per bar
4:  sw   t1, S_TXDATA(s1)
    sw   t2, S_TXDATA(s1)
    addi s5, s5, -1
    bnez s5, 4b
    addi s3, s3, 2
    addi s4, s4, -1
    bnez s4, 3b
    addi s2, s2, -1              # 64 rows x 8 bars x 12 px = 6144 px = 12288 bytes
    bnez s2, 2b
    BUSYW
    OUT  0xCD
    WAITC 5300000
    li   a2, 0xAF
    CMD  a2
    li   a6, FINISH_PASS
    DRAIN
    MB_FRAME 0x13, a6            # progress only; no FINISH store
    li   s6, 0xA7
5:  WAITC 52630000
    CMD  s6
    xori s6, s6, 3               # 0xA7 (inverse) <-> 0xA4 (normal); SSD1331 0xA6 = all pixels off
    j    5b

    .section .rodata
cols:                            # RGB565 high, low: red green blue white yellow cyan magenta grey
    .byte 0xF8,0x00, 0x07,0xE0, 0x00,0x1F, 0xFF,0xFF, 0xFF,0xE0, 0x07,0xFF, 0xF8,0x1F, 0x84,0x10
init:
    .byte 0xAE
    .byte 0xA0, 0x72
    .byte 0xA1, 0x00
    .byte 0xA2, 0x00
    .byte 0xA4
    .byte 0xA8, 0x3F
    .byte 0xAD, 0x8E
    .byte 0xB0, 0x0B
    .byte 0xB1, 0x31
    .byte 0xB3, 0xF0
    .byte 0x8A, 0x64, 0x8B, 0x78, 0x8C, 0x64
    .byte 0xBB, 0x3A
    .byte 0xBE, 0x3E
    .byte 0x87, 0x06
    .byte 0x81, 0x91, 0x82, 0x50, 0x83, 0x7D
    .byte 0x2E
    .byte 0x25, 0x00, 0x00, 0x5F, 0x3F
    .byte 0x15, 0x00, 0x5F       # columns 0-95
    .byte 0x75, 0x00, 0x3F       # rows 0-63
init_end:
