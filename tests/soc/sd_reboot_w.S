# A reboot in the middle of a CMD25 (multiple-block write); built as sd_reboot_wa.S (RB_W=1) and
# sd_reboot_wb.S (RB_W=2). Boot 1 initialises the card and sends CMD25 to block 12288 (past the Arty card's
# FAT16 image, blocks 2048 to 10239; the only block written), then, with RB_W=1, the token 0xFC and 100
# bytes of the first block (the card is left receiving data), or, with RB_W=2, one whole block (token, 512
# bytes, CRC16, data response 05, busy: the card is left waiting for the next token), and reboots (FINISH
# 0x7777) with the card still selected. The second boot checks RESET_CAUSE (PIN | SOFT) and OUT = 0xB9,
# clears SOFT, sends EVENT 0x42 (from here the bench checks the card's protocol again) and initialises the
# card again: the first CMD0 goes unanswered, and SD_CARD_INIT's drain completes the cut block (RB_W=1, so
# block 12288 is written with the drain's bytes as its tail) and sends the stop tran token 0xFD that ends
# the CMD25, so the next CMD0 is answered. Then block 5 (untouched) and, with RB_W=2, block 12288 (written
# in full by boot 1, read back intact) are read and checked. Fail codes as spi_drv.S, and 12 CMD25 R1.
# The simulation passes both, and wb with +SD_HUNT (sd_reboot_wbh: a card that finds the stop tran 2 bits off
# inside the first CMD0, as the Arty's 16 GB card). On that card (11-30) wb failed in boot 2 (02, 0x3F on every
# try) while the drain sent one byte after the 0xFD; see spi_drv.S.
#include "periph.h"
#include "spi_drv.S"
#ifndef RB_W
#define RB_W 1
#endif
#define WBLK  12288
#define WL    (WBLK & 15)              /* the model's image formula uses the block number mod 16 */
#define WMASK 0x5A
    .section .text.init
    .globl _start
_start:
    li   s11, SYSCON
    MB_INIT
    li   s1, GPIO
    lw   s0, 4(s11)                    /* RESET_CAUSE */
    li   t0, 1
    beq  s0, t0, boot1
    li   t0, 3
    beq  s0, t0, boot2
    li   a6, 0x100
    mv   a7, s0
    j    test_fail
boot1:
    li   s5, 0
    li   s6, 0
    jal  ra, crc_init
    SD_CARD_INIT BAUD_DT
    li   a0, 25
    li   a1, WBLK
    li   a2, 0xFF
    jal  ra, sd_cmd
    li   a3, 0x12
    jal  ra, sd_r1
    CHECK a0, 0x00, 0x12
#if RB_W == 1
    li   a0, WL
    li   a1, WMASK
    jal  ra, sd_fill                   /* blkbuf */
    li   a0, 0xFF
    jal  ra, spi_byte
    li   a0, 0xFC
    jal  ra, spi_byte
    la   a0, blkbuf
    li   a2, 100
    jal  ra, spi_tx                    /* 100 bytes of the block: the card is left receiving it */
#else
    li   a0, WL
    li   a1, WMASK
    li   a5, 0xFC
    jal  ra, sd_write_block_t          /* a whole block, its response and busy: the card waits for a token */
#endif
    EVENT 0x41
    li   t0, 0x7777
    sw   t0, MB_FINISH(s11)
1:  j    1b
boot2:
    lw   t0, G_OUT(s1)
    CHECK t0, 0xB9, 0x201              /* the reset pins */
    li   t0, 2
    sw   t0, 4(s11)                    /* W1C SOFT */
    EVENT 0x42
    li   s5, 0
    li   s6, 0
    jal  ra, crc_init
    SD_CARD_INIT BAUD_DT
    SD_CMD17 5
    li   a0, 5
    li   a1, 0
    jal  ra, sd_read_block
#if RB_W == 2
    OUTW OUT_DESEL
    li   a0, 0xFF
    jal  ra, spi_byte
    OUTW OUT_SD_SEL
    SD_CMD17 WBLK
    li   a0, WL
    li   a1, WMASK
    jal  ra, sd_read_block
#endif
    OUTW OUT_DESEL
    li   a0, 0xFF
    jal  ra, spi_byte
    VALUE s5
    VALUE s6
    j    test_pass
    EPILOGUE
