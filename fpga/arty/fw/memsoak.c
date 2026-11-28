/* Memory soak for the Arty (WO-A2 C1): both PSRAMs (the 16 MB window at 0x80000000, two 8 MB chips) and the flash.
 * Loaded by the shipped loader like any payload (sw/common crt0, uart; link: sw/common/payload.ld). Never ends (no FINISH).
 * Per pass (mode = pass & 3: bit 0 = instruction cache on (CACHE_CTL 5) / off (0; every instruction fetch is a PSRAM read, about 10x slower, so those passes test one 1/16 slice of the range, rotating), bit 1 = flash streaming off / as booted):
 *   t1 march C- over every word, t2 xorshift data xor the address (write, read ascending, read descending),
 *   t3 byte lanes (sb x4 -> lw, then lbu), t4 halfword lanes (sh x2 -> lw, then lhu), t5 CRC32 of FLASH_LEN bytes of flash
 *   read through the XIP window with lw (the host compares it with zlib.crc32 of the padded image).
 * The tested range is [_end rounded up to 4 KB, 0x80FFE000): the program's own text/data/bss below and 8 KB of stack above are excluded.
 * One text line per pass:
 *   MS pass=<n> mode=<m> err=<total> t1=.. t2=.. t3=.. t4=.. win=<lo>-<hi> crc=<8 hex> first=<test>@<addr> exp=<w> got=<w> sec=<s>
 */
#include "soc.h"

#ifndef FLASH_LEN
#define FLASH_LEN 0x100000u
#endif
#ifndef HI_ADDR
#define HI_ADDR   0x80FFE000u
#endif
#define CACHE_CTL (*reg32(SYSCON_BASE + 0x24))
#define QSPI_CFG  (*reg32(SYSCON_BASE + SYSCON_QSPI_CFG))

extern char _end[];
static uint32_t errt[6], first_t, first_a, first_e, first_g, nerr;

static inline void bad(unsigned t, uint32_t a, uint32_t e, uint32_t g)
{
    if (!nerr) { first_t = t; first_a = a; first_e = e; first_g = g; }
    nerr++; errt[t]++;
}

static uint32_t xs(uint32_t x) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return x; }

static void march(volatile uint32_t *lo, volatile uint32_t *hi)
{
    volatile uint32_t *p;
    for (p = lo; p < hi; p++) *p = 0;
    for (p = lo; p < hi; p++) { uint32_t v = *p; if (v != 0) bad(1, (uint32_t)p, 0, v); *p = 0xFFFFFFFFu; }
    for (p = lo; p < hi; p++) { uint32_t v = *p; if (v != 0xFFFFFFFFu) bad(1, (uint32_t)p, 0xFFFFFFFFu, v); *p = 0; }
    for (p = hi; p-- > lo;)   { uint32_t v = *p; if (v != 0) bad(1, (uint32_t)p, 0, v); *p = 0xFFFFFFFFu; }
    for (p = hi; p-- > lo;)   { uint32_t v = *p; if (v != 0xFFFFFFFFu) bad(1, (uint32_t)p, 0xFFFFFFFFu, v); *p = 0; }
    for (p = hi; p-- > lo;)   { uint32_t v = *p; if (v != 0) bad(1, (uint32_t)p, 0, v); }
}

static void rnd(volatile uint32_t *lo, volatile uint32_t *hi, uint32_t seed)
{
    volatile uint32_t *p; uint32_t x = seed | 1;
    for (p = lo; p < hi; p++) { x = xs(x); *p = x ^ (uint32_t)p; }
    x = seed | 1;
    for (p = lo; p < hi; p++) { x = xs(x); uint32_t e = x ^ (uint32_t)p, v = *p; if (v != e) bad(2, (uint32_t)p, e, v); }
    /* descending: regenerate the stream by stepping x back is not possible, so check with a second generator pass from the top
       using an address-only hash (the words hold xs-stream ^ address; compare the xor of neighbours instead) */
    x = seed | 1;
    for (p = lo; p < hi; p++) { x = xs(x); *p = x ^ (uint32_t)p; }       /* rewrite (steady state) */
    for (p = hi - 1; p >= lo; p--) {                                       /* descending: v ^ addr ^ next stream value must xor to 0 across neighbours */
        uint32_t v = *p ^ (uint32_t)p;
        if (p > lo) { uint32_t u = *(p - 1) ^ (uint32_t)(p - 1); if (xs(u) != v) bad(2, (uint32_t)p, xs(u) ^ (uint32_t)p, *p); }
    }
}

static void lanes(uint32_t lo, uint32_t hi, uint32_t seed)
{
    uint32_t a;
    for (a = lo; a < hi; a += 4) {                                          /* byte lanes */
        volatile uint8_t *b = (volatile uint8_t *)a; uint32_t w = (a >> 2) + seed;
        b[0] = w; b[1] = w >> 8; b[2] = w >> 16; b[3] = w >> 24;
        if (*(volatile uint32_t *)a != w) bad(3, a, w, *(volatile uint32_t *)a);
    }
    for (a = lo; a < hi; a += 4) {
        volatile uint8_t *b = (volatile uint8_t *)a; uint32_t w = (a >> 2) + seed;
        uint32_t g = b[0] | (b[1] << 8) | (b[2] << 16) | ((uint32_t)b[3] << 24);
        if (g != w) bad(3, a, w, g);
    }
    for (a = lo; a < hi; a += 4) {                                          /* halfword lanes, other pattern, reverse lane order */
        volatile uint16_t *h = (volatile uint16_t *)a; uint32_t w = ~((a >> 2) * 3u + seed);
        h[1] = w >> 16; h[0] = w;
        if (*(volatile uint32_t *)a != w) bad(4, a, w, *(volatile uint32_t *)a);
    }
    for (a = lo; a < hi; a += 4) {
        volatile uint16_t *h = (volatile uint16_t *)a; uint32_t w = ~((a >> 2) * 3u + seed);
        uint32_t g = h[0] | ((uint32_t)h[1] << 16);
        if (g != w) bad(4, a, w, g);
    }
}

static uint32_t crctab[256];
static uint32_t flash_crc(void)
{
    uint32_t c = 0xFFFFFFFFu, a;
    for (a = 0; a < FLASH_LEN; a += 4) {
        uint32_t w = *(volatile uint32_t *)(FLASH_BASE + a); int i;
        for (i = 0; i < 4; i++) { c = crctab[(c ^ w) & 255] ^ (c >> 8); w >>= 8; }
    }
    return ~c;
}

static void hex(uint32_t v) { uart_puthex(v, 8); }

int main(void)
{
    uint32_t pass, cfg0, lo = ((uint32_t)_end + 0xFFF) & ~0xFFFu;
    int i, j;
    uart_init(UART_DIVISOR);
    for (i = 0; i < 256; i++) { uint32_t c = i; for (j = 0; j < 8; j++) c = (c >> 1) ^ ((c & 1) ? 0xEDB88320u : 0); crctab[i] = c; }
    cfg0 = QSPI_CFG;
    uart_puts("memsoak: range "); hex(lo); uart_puts(" - "); hex(HI_ADDR); uart_puts(" flash crc len "); hex(FLASH_LEN);
    uart_puts(" qspi_cfg "); hex(cfg0); uart_puts("\n");
    for (pass = 0; ; pass++) {
        uint32_t m = pass & 3, t0 = (uint32_t)(mtime_read() / CLK_HZ), crc;
        CACHE_CTL = (m & 1) ? 0u : 5u;
        QSPI_CFG = (m & 2) ? (cfg0 & ~1u) : cfg0;
        nerr = 0; for (i = 0; i < 6; i++) errt[i] = 0;
        uint32_t l = lo, h = HI_ADDR;
        if (m & 1) { uint32_t sl = ((h - l) / 16) & ~3u, k = (pass >> 2) & 15; l = lo + k * sl; h = l + sl; }
        march((volatile uint32_t *)l, (volatile uint32_t *)h);
        rnd((volatile uint32_t *)l, (volatile uint32_t *)h, 0x1234567u + pass * 0x9E3779B1u);
        lanes(l, h, pass * 0x01010101u + 0x5A);
        crc = flash_crc();
        uart_puts("MS pass="); uart_putdec(pass); uart_puts(" mode="); uart_putdec(m); uart_puts(" err="); uart_putdec(nerr);
        for (i = 1; i <= 4; i++) { uart_puts(" t"); uart_putdec(i); uart_puts("="); uart_putdec(errt[i]); }
        uart_puts(" win="); hex(l); uart_puts("-"); hex(h); uart_puts(" crc="); hex(crc);
        uart_puts(" first="); uart_putdec(first_t); uart_puts("@"); hex(first_a); uart_puts(" exp="); hex(first_e); uart_puts(" got="); hex(first_g);
        uart_puts(" sec="); uart_putdec((uint32_t)(mtime_read() / CLK_HZ) - t0); uart_puts("\n");
        first_t = 0; first_a = first_e = first_g = 0;
    }
}
