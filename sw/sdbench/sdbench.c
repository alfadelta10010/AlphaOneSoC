/* SD throughput, counted in core clocks (mtime counts CLK_HZ), for the board and the bench: 256 single-block
 * reads, 32 eight-block reads (CMD18), 64 single-block writes, 8 eight-block writes (CMD25), a check that the 128
 * written blocks read back, and FatFs reading DATA.BIN (16384 bytes, every image tools/mkdisk.sh makes has it)
 * FAT_PASSES times (64: 1 MB) in 4 KB f_reads. The raw part reads blocks 0 to 255 and writes 128 blocks at half
 * the card (sd_blocks from the CSD; blocks 7168 to 7295 of a card of 8192 blocks or of unknown size), and what was
 * there is lost; the FatFs part only reads, so the program can be run again on the same card. Each line gives rc,
 * the cycles and kB/s (1000 bytes). It also builds against an sd.c without sd_rx_baud or sd_cmd0_tries (it
 * prints -1 then), to compare drivers on the same card. */
#include "soc.h"
#include "ff.h"

extern int printf(const char *, ...);
extern int sd_rx_baud __attribute__((weak));
extern int sd_cmd0_tries __attribute__((weak));

#ifndef FAT_PASSES
#define FAT_PASSES 64
#endif

static uint8_t buf[8 * 512], chk[8 * 512], fbuf[16384];
static FATFS fs;
static FIL f;

static uint32_t t0;
static void start(void) { t0 = (uint32_t)mtime_read(); }

static void report(const char *what, uint32_t n, int rc, uint32_t bytes)
{
    uint32_t c = (uint32_t)mtime_read() - t0;
    uint32_t kbs = c ? (uint32_t)((uint64_t)bytes * (CLK_HZ / 1000u) / c) : 0;
    printf("sdbench: %s n=%u rc=%d cycles=%u kB/s=%u\n", what, (unsigned)n, rc, (unsigned)c, (unsigned)kbs);
}

static uint8_t pat(uint32_t blk, int i) { return (uint8_t)(i * 3 + blk * 29 + (i >> 9)); }

int main(void)
{
    int rc = sd_init();
    printf("sdbench: init rc=%d sdhc=%d blocks=%u\n", rc, sd_sdhc, (unsigned)sd_blocks);
    printf("sdbench: cmd0 tries %d.\n", &sd_cmd0_tries ? sd_cmd0_tries : -1);
    if (rc)
        return 0;
    printf("sdbench: rx baud %d\n", &sd_rx_baud ? sd_rx_baud : -1);
    uint32_t base = sd_blocks > 16384 ? sd_blocks / 2 : 7168;

    rc = 0;
    start();
    for (uint32_t i = 0; i < 256 && !rc; i++)
        rc = sd_read(i, buf);
    report("read x1", 256, rc, 256 * 512);

    rc = 0;
    start();
    for (uint32_t i = 0; i < 32 && !rc; i++)
        rc = sd_read_blocks(i * 8, buf, 8);
    report("read x8", 32, rc, 256 * 512);

    for (int i = 0; i < 512; i++)
        buf[i] = 0;
    rc = 0;
    start();
    for (uint32_t i = 0; i < 64 && !rc; i++) {
        for (int k = 0; k < 512; k++)   /* (in the timed part: about 2 % of a block's time at BAUD 1) */
            buf[k] = pat(base + i, k);
        rc = sd_write(base + i, buf);
    }
    report("write x1", 64, rc, 64 * 512);

    rc = 0;
    start();
    for (uint32_t i = 0; i < 8 && !rc; i++) {
        for (int k = 0; k < 8 * 512; k++)
            buf[k] = pat(base + 64 + i * 8 + (k >> 9), k & 511);
        rc = sd_write_blocks(base + 64 + i * 8, buf, 8);
    }
    report("write x8", 8, rc, 64 * 512);

    int same = 1;
    rc = 0;
    for (uint32_t i = 0; i < 16 && !rc; i++) {
        rc = sd_read_blocks(base + i * 8, chk, 8);
        for (int k = 0; k < 8 * 512; k++)
            if (chk[k] != pat(base + i * 8 + (k >> 9), k & 511))
                same = 0;
    }
    printf("sdbench: verify %u..%u rc=%d same=%d\n", (unsigned)base, (unsigned)(base + 127), rc, same);

    FRESULT fr = f_mount(&fs, "", 1);
    if (fr == FR_OK)
        fr = f_open(&f, "DATA.BIN", FA_READ);
    if (fr != FR_OK) {
        printf("sdbench: fatfs open rc=%d (skipped)\n", (int)fr);
    } else {
        UINT got = 0, total = 0;
        start();
        for (int p = 0; p < FAT_PASSES && fr == FR_OK; p++) {
            fr = f_lseek(&f, 0);
            for (int o = 0; o < 16384 && fr == FR_OK; o += 4096) {
                fr = f_read(&f, fbuf + o, 4096, &got);
                total += got;
            }
        }
        report("fatfs read", FAT_PASSES, (int)fr, total);
        same = total == FAT_PASSES * 16384u;
        for (int i = 0; i < 16384; i++)
            if (fbuf[i] != (uint8_t)(i * 7 + 3))
                same = 0;
        printf("sdbench: fatfs %u bytes same=%d\n", (unsigned)total, same);
        f_close(&f);
    }
    printf("sdbench: rx baud at the end %d\n", &sd_rx_baud ? sd_rx_baud : -1);
    printf("sdbench: done\n");
    return 0;
}
