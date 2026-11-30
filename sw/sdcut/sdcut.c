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

#ifdef DIAG
/* Board diagnosis of a cut CMD25 (sdcutd1..3, CUT=2): boot 2 runs sd_init's CMD0/CMD8 tries itself, logging
 * each try's 16 bytes after CMD0 and the drain's counts, in rounds of 17 tries every 5 s for up to 3 minutes,
 * then sd_init. DIAG=1: as sd.c (SCK pulse with CS# high from the third try). DIAG=2: the pulse with the card
 * selected (CS# low), after the drain. DIAG=3: as 2, and 16 bytes of 0xFF after the drain's 0xFD (they end a
 * command frame the 0xFD's trailing 01 starts on a card framing bits off). A card out of step that ignores SCK
 * with CS# high is moved only by DIAG=2/3; a card busy for a time recovers at the same time in all three. */
static uint8_t dw[16];

static int rdy_count(void)               /* bytes until 0xFF, -1 after 250 ms */
{
    uint32_t t = (uint32_t)mtime_read();
    for (int n = 0; ; n++) {
        if (xfer(0xFF) == 0xFF)
            return n;
        if ((uint32_t)mtime_read() - t >= CLK_HZ / 4u)
            return -1;
    }
}

static void dw_print(const char *what, uint32_t s, int i, uint8_t r8, int nz, int b1, int b2)
{
    char h[33];
    for (int k = 0; k < 16; k++) {
        h[2 * k] = "0123456789abcdef"[dw[k] >> 4];
        h[2 * k + 1] = "0123456789abcdef"[dw[k] & 15];
    }
    h[32] = 0;
    printf("sdcut: %s t=%us try %d w=%s r8=%02x nz=%d b1=%d b2=%d\n", what, (unsigned)s, i + 1, h, r8, nz, b1, b2);
}

static int diag_init(int verbose, uint32_t s)
{
    SPI(GPIO_BAUD) = SD_INIT_BAUD;
    SPI(GPIO_OUT) |= GPIO_SD_CS | GPIO_OLED_CS;
    SPI(GPIO_CONTROL) = 3;
    SPI(GPIO_SPICTL) = 1;
    for (int i = 0; i < 10; i++)
        xfer(0xFF);
    cs_low();
    for (int i = 0; i < 520 && xfer(0xFF) != 0xFF; i++)
        ;
    cs_high();
    xfer(0xFF);
    for (int i = 0; i < SD_CMD0_TRIES; i++) {
        uint8_t r = 0xFF, r8 = 0xFF;
        int ok = 0, nz = 0, b1 = -2, b2 = -2;
        cs_low();
        xfer(0xFF);
        xfer(0x40);
        for (int k = 0; k < 4; k++)
            xfer(0x00);
        xfer(0x95);
        for (int k = 0; k < 16; k++) {
            dw[k] = xfer(0xFF);
            if ((r & 0x80) && !(dw[k] & 0x80))
                r = dw[k];
        }
        if (r == 0x01) {
            cs_high();
            xfer(0xFF);
            cs_low();
            r8 = cmd(8, 0x1AA, 0x87);
            if (r8 == 0x01) {
                uint32_t v = 0;
                for (int k = 0; k < 4; k++)
                    v = (v << 8) | xfer(0xFF);
                ok = (v & 0xFFF) == 0x1AA;
            }
        }
        if (!ok) {
            xfer(0xFF);
            xfer(0x40 | 12);
            for (int k = 0; k < 4; k++)
                xfer(0x00);
            xfer(0x61);
            for (int k = 0; k < 600; k++)
                if (xfer(0xFF) != 0xFF)
                    nz++;
            b1 = rdy_count();
            if (b1 >= 0) {
                xfer(0xFD);
#if DIAG == 3
                for (int k = 0; k < 16; k++)
                    xfer(0xFF);
#endif
                xfer(0xFF);
                b2 = rdy_count();
            }
        }
        if (verbose || ok)
            dw_print(ok ? "d ok" : "d", s, i, r8, nz, b1, b2);
        if (ok) {
            cs_high();
            xfer(0xFF);
            return i + 1;
        }
        if (i == SD_CMD0_TRIES - 1)
            break;
#if DIAG >= 2
        if (i > 0)
            sck_pulse();                 /* with the card selected: CS# is still low here */
        cs_high();
#else
        cs_high();
        if (i > 0)
            sck_pulse();
#endif
        for (int k = 0; k < 10; k++)
            xfer(0xFF);
    }
    cs_high();
    xfer(0xFF);
    return 0;
}

static void diag(void)
{
    uint64_t t0 = mtime_read();
    printf("sdcut: diag %d\n", DIAG);
    for (int round = 0; round < 37; round++) {
        uint32_t s = (uint32_t)((mtime_read() - t0) / CLK_HZ);
        int k = diag_init(round == 0, s);
        if (k) {
            printf("sdcut: d recovered round %d t=%us try %d\n", round, (unsigned)s, k);
            return;
        }
        dw_print("d round failed, last", s, SD_CMD0_TRIES - 1, 0xFF, 0, 0, 0);
        while (mtime_read() - t0 < (uint64_t)CLK_HZ * 5u * (uint64_t)(round + 1))
            ;
    }
    printf("sdcut: d not recovered in 3 minutes\n");
}
#endif

int main(void)
{
    uint32_t blk;
    int rc;

    if (*MARK == MAGIC) {
        *MARK = 0;
        printf("sdcut: second boot, CUT=%d\n", CUT);
#ifdef DIAG
        diag();
#endif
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
