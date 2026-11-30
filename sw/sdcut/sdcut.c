/* sdcut: sd_init on a card that a soft reset left inside a CMD25, with no bitstream reload in between (on the
 * Arty a reload already ends a cut CMD25, so sdtest after a reload does not test this). Two boots, told apart by a
 * marker in PSRAM, which a reboot does not clear (as ddr/ddr_test.c).
 *
 * Boot 1: sd_init, then CMD25 to a scratch block (half the card plus 256, past sdbench's 128 blocks; 7424 on a
 * card of 8192 blocks or of unknown size), then with CUT=1 the token 0xFC and 100 bytes of the block (the card is
 * left receiving it), or with CUT=2 the whole block, its data response and the busy (the card is left waiting for
 * the next token). Then a soft reboot through syscon, CS# still low; the GPIO reset raises it.
 * Boot 2: sd_init, its rc and CMD0 tries, block 5 read, and with CUT=2 the scratch block read back (boot 1 wrote
 * it in full). With CUT=1 that block gets the rest of its bytes from sd_init's drain.
 *
 * It includes sd.c for its static xfer/cmd/tx_block, so it does not link common/sd.c. */
#include "../common/sd.c"

extern int printf(const char *, ...);

#ifndef CUT
#define CUT 2
#endif
#define MARK  ((volatile uint32_t *)0x80800000u)   /* PSRAM keeps it across a reboot */
#define MAGIC 0x5DC07000u

static uint8_t buf[512];

static uint8_t pat(int i) { return (uint8_t)(i * 7 + 0x5A); }

int main(void)
{
    uint32_t blk;
    int rc;

    if (*MARK == MAGIC) {
        *MARK = 0;
        printf("sdcut: second boot, CUT=%d\n", CUT);
        rc = sd_init();
        printf("sdcut: init rc=%d sdhc=%d\n", rc, sd_sdhc);
        printf("sdcut: cmd0 tries %d.\n", sd_cmd0_tries);
        if (rc)
            return 1;
        blk = sd_blocks > 16384 ? sd_blocks / 2 + 256 : 7424;
        rc = sd_read(5, buf);
        printf("sdcut: read 5 rc=%d\n", rc);
        if (rc)
            return 1;
#if CUT == 2
        rc = sd_read(blk, buf);
        int match = 1;
        for (int i = 0; i < 512; i++)
            if (buf[i] != pat(i))
                match = 0;
        printf("sdcut: readback %u rc=%d match=%d\n", (unsigned)blk, rc, match);
        if (rc || !match)
            return 1;
#endif
        printf("sdcut: done\n");
        return 0;
    }

    rc = sd_init();
    printf("sdcut: first boot, CUT=%d, init rc=%d sdhc=%d\n", CUT, rc, sd_sdhc);
    if (rc)
        return 1;
    blk = sd_blocks > 16384 ? sd_blocks / 2 + 256 : 7424;
    for (int i = 0; i < 512; i++)
        buf[i] = pat(i);
    cs_low();
    uint8_t r = cmd(25, sd_sdhc ? blk : blk * 512, 0x01);
    if (r != 0x00) {
        cs_high();
        printf("sdcut: CMD25 %u r1=%02x\n", (unsigned)blk, r);
        return 1;
    }
    xfer(0xFF);
#if CUT == 1
    xfer(0xFC);
    for (int i = 0; i < 100; i++)
        xfer(buf[i]);
    printf("sdcut: CMD25 %u, 100 bytes of the block, rebooting\n", (unsigned)blk);
#else
    tx_block(0xFC, buf);
    r = xfer(0xFF);
    int busy = wait_busy();
    printf("sdcut: CMD25 %u, one block, response %02x busy %d, rebooting\n", (unsigned)blk, r & 0x1F, busy);
#endif
    *MARK = MAGIC;
    uart_flush();
    *reg32(SYSCON_BASE + SYSCON_FINISH) = FINISH_REBOOT;
    for (;;)
        ;
}
