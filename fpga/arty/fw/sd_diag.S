# Board-only SD diagnostic: what does MISO (ui_in[1]) do, and does the card answer CMD0 / CMD8? Never writes FINISH.
# Pins: uo_out[1] MOSI, [3] SCK, [5] SD CS#, [0] TFT CS# (kept high), [6] TFT RESET (kept high); ui_in[1] = SD MISO.
# OUT idle 0xE9 (bits 7,6,5,3,0 high); SD CS# low = 0xC9. SPI mode 3 (CONTROL 3) unless stated, BAUD 255 = SD_INIT_BAUD (103 kHz).
# Every report is a 0x11 frame (mbterm.py prints them in order as "values=[...]"), value = (step << 24) | data24:
#   step 01  GPIO IN x8, CS# high, SPI idle        data = (i << 8) | ui_in            (bit 1 = MISO)
#   step 02  GPIO IN once, CS# low                 data = ui_in
#   step 03  CS# low, 16 x 0xFF: RX bytes, 3 per frame (6 frames, byte 0 in bits 23:16, last frame zero padded)
#   step 04  after CS# high: the one 0xFF's RX byte, data = byte
#   step 10..15  CMD0 attempts 0..5 (mode 3, BAUD 255, 10 ms apart): 16 response bytes, 3 per frame as step 03
#   step 20  CMD0 in SPI mode 0 (CONTROL 0), BAUD 255
#   step 30  CMD0 mode 3 at BAUD 63 (4x FASTER: 255 is already the slowest the 8-bit BAUD allows)
#   step 40  CMD8 (0x48 0 0 1 0xAA 0x87), mode 3, BAUD 255
#   step FF  done (data = 0), then an infinite loop.
#include "periph.h"
#define IDLE   0xE9
#define SELECT 0xC9
.macro OUT v
    li   t0, \v
    sw   t0, G_OUT(s1)
.endm
# VAL step, reg: frame 0x11 with (step<<24)|reg's low 24 bits
.macro VAL step, r
    li   t1, \step
    slli t1, t1, 24
    slli t2, \r, 8
    srli t2, t2, 8
    or   a5, t1, t2
    MB_FRAME 0x11, a5
.endm
.macro WAITC n
    li   t6, MTIME
    lw   t5, 0(t6)
    li   t3, \n
89: lw   t4, 0(t6)
    sub  t4, t4, t5
    bltu t4, t3, 89b
.endm
    .section .text.init
    .globl _start
_start:
    li   s11, SYSCON
    MB_INIT
    li   s1, GPIO
    OUT  IDLE
    # 1: GPIO IN x8, idle
    li   s2, 0
1:  lw   a0, G_IN(s1)
    andi a0, a0, 0xFF
    slli t0, s2, 8
    or   a0, a0, t0
    VAL  0x01, a0
    addi s2, s2, 1
    li   t0, 8
    blt  s2, t0, 1b
    # 2: SPI on, mode 3, BAUD 255, 10 x 0xFF with CS# high
    li   a0, 255
    sw   a0, S_BAUD(s1)
    li   a0, 3
    sw   a0, S_CONTROL(s1)
    li   a0, 1
    sw   a0, G_CTRL(s1)
    jal  ra, dummy10
    OUT  SELECT
    lw   a0, G_IN(s1)
    andi a0, a0, 0xFF
    VAL  0x02, a0
    li   s9, 0x03
    jal  ra, rx16
    OUT  IDLE
    li   a0, 0xFF
    jal  ra, xfer
    VAL  0x04, a0
    # 3/4: CMD0 x6, 10 ms apart
    li   s8, 0
2:  WAITC 526316
    addi s9, s8, 0x10
    la   s7, cmd0
    jal  ra, cmd
    addi s8, s8, 1
    li   t0, 6
    blt  s8, t0, 2b
    # 5: mode 0, then BAUD 63 in mode 3
    OUT  IDLE
    li   a0, 0
    sw   a0, S_CONTROL(s1)
    jal  ra, dummy10
    li   s9, 0x20
    la   s7, cmd0
    jal  ra, cmd
    li   a0, 3
    sw   a0, S_CONTROL(s1)
    li   a0, 63
    sw   a0, S_BAUD(s1)
    jal  ra, dummy10
    li   s9, 0x30
    la   s7, cmd0
    jal  ra, cmd
    # 6: CMD8 at BAUD 255
    li   a0, 255
    sw   a0, S_BAUD(s1)
    jal  ra, dummy10
    li   s9, 0x40
    la   s7, cmd8
    jal  ra, cmd
    li   a0, 0
    VAL  0xFF, a0
9:  j    9b

# a0 = byte out; returns a0 = byte in (BUSY bit 8 of SPICTL clear = shifter and holding register idle)
xfer:
    sw   a0, S_TXDATA(s1)
1:  lw   t0, G_CTRL(s1)
    andi t0, t0, 0x100
    bnez t0, 1b
    lbu  a0, S_RXDATA(s1)
    ret
# 10 x 0xFF with CS# high (clobbers a0, s10)
dummy10:
    mv   s10, ra
    li   s3, 10
1:  li   a0, 0xFF
    jal  ra, xfer
    addi s3, s3, -1
    bnez s3, 1b
    jr   s10
# s7 = 7 command bytes: CS# low, send them, rx16 with tag s9, CS# high, one 0xFF
cmd:
    mv   s6, ra
    OUT  SELECT
    li   s4, 7
1:  lbu  a0, 0(s7)
    jal  ra, xfer
    addi s7, s7, 1
    addi s4, s4, -1
    bnez s4, 1b
    jal  ra, rx16
    OUT  IDLE
    li   a0, 0xFF
    jal  ra, xfer
    jr   s6
# 16 x 0xFF, RX bytes 3 per frame tagged s9 (clobbers s3-s5, s10, a0-a5)
rx16:
    mv   s5, ra
    li   s3, 0                   # bytes packed in a3
    li   a3, 0
    li   s4, 16
1:  li   a0, 0xFF
    jal  ra, xfer
    slli a3, a3, 8
    or   a3, a3, a0
    addi s3, s3, 1
    addi s4, s4, -1
    li   t0, 3
    bne  s3, t0, 2f
    jal  ra, emit
2:  bnez s4, 1b
    beqz s3, 3f                  # 16 = 5 x 3 + 1: pad the last frame with zero bytes
4:  slli a3, a3, 8
    addi s3, s3, 1
    li   t0, 3
    blt  s3, t0, 4b
    jal  ra, emit
3:  jr   s5
emit:                            # frame (s9 << 24) | a3, clears the pack
    mv   s10, ra
    slli t1, s9, 24
    slli t2, a3, 8
    srli t2, t2, 8
    or   a5, t1, t2
    MB_FRAME 0x11, a5
    li   a3, 0
    li   s3, 0
    jr   s10

    .section .rodata
cmd0: .byte 0xFF,0x40,0,0,0,0,0x95
cmd8: .byte 0xFF,0x48,0,0,1,0xAA,0x87
