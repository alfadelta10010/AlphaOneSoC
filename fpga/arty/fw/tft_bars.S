# Board-only: 1.8" 128x160 ST7735S TFT (SPI, RGB565), 8 vertical colour bars over the 128x160 window, kept lit.
# Pins (docs/pins-and-peripherals.md): uo_out[0] TFT CS#, [1] MOSI, [2] A0 (D/C), [3] SCK, [5] SD CS#, [6] TFT RESET.
# GPIO OUT bit 5 (SD CS#) stays 1 in EVERY write below: the SD socket on the same bus never sees TFT traffic.
# Bits: 0 CS#, 2 D/C, 3 SCK idle high (mode 3), 5 SD CS#, 6 RESET, 7 spare (kept 1).
#   0xE8 cmd (CS low, D/C low)   0xEC data (CS low, D/C high)   0xE9 / 0xED CS high   0xA9 RESET low, CS high
# Never writes MB_FINISH / syscon FINISH (that powers the chip off). Clock 52.63 MHz (1 mtime tick = 1 clock).
# SPI mode 3 (ST7735 samples on the rising edge), BAUD 4: SCK = clk/10 = 190 ns (tSCYCW >= 66 ns).
#   RESET low 530 clk (~10 us), after RESET high 6315600 (120 ms), SWRESET/SLPOUT 7894500 (150 ms), DISPON 5263000 (100 ms),
#   toggle 52630000 (1 s). Wraparound-safe wait (unsigned elapsed compare).
# Sequence: reset, 0x01, 0x11, 0x3A 05, 0x36 00, 0x2A 0000 007F, 0x2B 0000 009F, 0x2C + 128*160 px, 0x13, 0x29, MB_FRAME,
# then INVON 0x21 / INVOFF 0x20 once per second.
#include "periph.h"
#ifndef TFT_BAUD
#define TFT_BAUD 4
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
# command byte in register \reg: CS# low, D/C low, byte, wait, CS# high
.macro CMD reg
    BUSYW
    OUT  0xE8
    sw   \reg, S_TXDATA(s1)
    BUSYW
    OUT  0xE9
.endm
.macro CMDI c
    li   a2, \c
    CMD  a2
.endm
# command with n parameter bytes (up to 4, as immediates): one CS# low period, D/C high for the parameters
.macro CMDP c, p0, p1=-1, p2=-1, p3=-1
    BUSYW
    OUT  0xE8
    li   a2, \c
    sw   a2, S_TXDATA(s1)
    BUSYW
    OUT  0xEC
    li   a2, \p0
    sw   a2, S_TXDATA(s1)
.if \p1 >= 0
    li   a2, \p1
    sw   a2, S_TXDATA(s1)
.endif
.if \p2 >= 0
    li   a2, \p2
    sw   a2, S_TXDATA(s1)
.endif
.if \p3 >= 0
    li   a2, \p3
    sw   a2, S_TXDATA(s1)
.endif
    BUSYW
    OUT  0xED
.endm
    .section .text.init
    .globl _start
_start:
    li   s11, SYSCON
    MB_INIT
    li   s1, GPIO
    OUT  0xA9                    # RESET low, SD CS# high, TFT CS# high
    WAITC 530
    OUT  0xE9                    # RESET high
    WAITC 6315600
    li   t0, TFT_BAUD
    sw   t0, S_BAUD(s1)
    li   t0, 1
    sw   t0, G_CTRL(s1)
    CMDI 0x01                    # SWRESET
    WAITC 7894500
    CMDI 0x11                    # SLPOUT
    WAITC 7894500
    CMDP 0x3A, 0x05              # COLMOD RGB565
    CMDP 0x36, 0x00              # MADCTL
    CMDP 0x2A, 0, 0, 0, 127      # CASET 0..127 (this panel runs the 128x160 frame-memory mode: a 132-wide window slanted the bars)
    CMDP 0x2B, 0, 0, 0, 159      # RASET 0..159
    BUSYW
    OUT  0xE8
    li   a2, 0x2C                # RAMWR
    sw   a2, S_TXDATA(s1)
    BUSYW
    OUT  0xEC
    li   s2, 160                 # rows
2:  la   s3, cols
    li   s4, 8                   # bars per row
3:  lbu  t1, 0(s3)               # high byte
    lbu  t2, 1(s3)               # low byte
    lbu  s5, 2(s3)               # bar width in pixels
4:  sw   t1, S_TXDATA(s1)
    sw   t2, S_TXDATA(s1)
    addi s5, s5, -1
    bnez s5, 4b
    addi s3, s3, 4
    addi s4, s4, -1
    bnez s4, 3b
    addi s2, s2, -1              # 160 rows x 128 px
    bnez s2, 2b
    BUSYW
    OUT  0xED
    CMDI 0x13                    # NORON
    CMDI 0x29                    # DISPON
    WAITC 5263000
    li   a6, FINISH_PASS
    DRAIN
    MB_FRAME 0x13, a6            # progress only; no FINISH store
    li   s6, 0x21
5:  WAITC 52630000
    CMD  s6
    xori s6, s6, 1               # 0x21 INVON <-> 0x20 INVOFF
    j    5b

    .section .rodata
cols:                            # RGB565 high, low, width, pad: red green blue white yellow cyan magenta black (16 x 8 = 128)
    .byte 0xF8,0x00,16,0, 0x07,0xE0,16,0, 0x00,0x1F,16,0, 0xFF,0xFF,16,0
    .byte 0xFF,0xE0,16,0, 0x07,0xFF,16,0, 0xF8,0x1F,16,0, 0x00,0x00,16,0
