/* Shared SPI bus check for the Arty wiring with an ENC28J60, an SD card and an ST7735S TFT on one bus
 * (board only, no bench model). Every device runs SPI mode 0.
 *   MOSI uo_out[1], SCK uo_out[3], MISO ui_in[1] (ENC SO, SD DO; the TFT has no output)
 *   CS#, active low: ENC28J60 uo_out[0], SD card uo_out[5], TFT uo_out[6] (OUT resets to 0xB9, which
 *   leaves the TFT selected: every CS# goes high first); TFT A0 (D/C) uo_out[2]; ENC INT# ui_in[7]
 *   ENC RST# and TFT RESET are tied to 3.3 V: both get soft resets only.
 * Steps: ENC28J60 system reset, EREVID and PHY ID at BAUD 2 and 1; SD card init and block 0 through
 * common/sd.c (mode 3), then block 0 in mode 0 at BAUD 2 and 1, CRC16 checked and compared (nothing is
 * written to the card; BAUD 1 is information only); TFT init and timed full-screen fills at BAUD 1, then 8 horizontal colour
 * bands at BAUD 0, left on the screen for a check by eye; then ENC and SD again, which must give the
 * same answers after the TFT traffic. PASS: ENC at BAUD 2 right before and after, SD init, both
 * block 0 reads at BAUD 2 with a good CRC16 and equal. */
#include "soc.h"

extern int printf(const char *, ...);

#define G(o)        (*reg32(GPIO_BASE + (o)))
#define GPIO_IN     0x04
#define ENC_CS      0x01
#define TFT_A0      0x04
#define SD_CS       0x20
#define TFT_CS      0x40
#define ALL_CS      (ENC_CS | SD_CS | TFT_CS)
#define ENC_INT     0x80    /* IN bit 7 */

static void delay_us(uint32_t us)
{
    uint64_t t = mtime_read() + (uint64_t)us * (CLK_HZ / 1000000u);
    while (mtime_read() < t)
        ;
}

static uint8_t xfer(uint8_t b)
{
    G(GPIO_TXDATA) = b;
    while (!(G(GPIO_STATUS) & 1))   /* TXE: the byte is out and in */
        ;
    return G(GPIO_RXDATA) & 0xFF;
}

/* OUT writes wait in hardware until the engine is idle, so CS# and A0 never move under a byte */
static void cs_lo(uint32_t m) { G(GPIO_OUT) &= ~m; }
static void cs_hi(uint32_t m) { G(GPIO_OUT) |= m; }

/* ---- ENC28J60 ---- */
#define EIR      0x1C
#define ESTAT    0x1D
#define ECON1    0x1F
#define MICMD    0x12
#define MIREGADR 0x14
#define MIRDL    0x18
#define MIRDH    0x19
#define MISTAT   0x0A
#define EREVID   0x12
#define PHID1    0x02
#define PHID2    0x03

static void enc_desel(void) { delay_us(1); cs_hi(ENC_CS); }  /* CS# hold after a MAC/MII write: 210 ns */
static uint8_t rcr(uint8_t a, int mac)
{
    cs_lo(ENC_CS);
    xfer(a & 0x1F);
    if (mac)
        xfer(0);
    uint8_t v = xfer(0);
    enc_desel();
    return v;
}
static void op(uint8_t opc, uint8_t a, uint8_t v) { cs_lo(ENC_CS); xfer(opc | (a & 0x1F)); xfer(v); enc_desel(); }
static void wcr(uint8_t a, uint8_t v) { op(0x40, a, v); }
static void bfs(uint8_t a, uint8_t m) { op(0x80, a, m); }
static void bfc(uint8_t a, uint8_t m) { op(0xA0, a, m); }
static void bank(uint8_t b) { bfc(ECON1, 3); bfs(ECON1, b); }

static int phy_read(uint8_t r, uint16_t *v)
{
    bank(2);
    wcr(MIREGADR, r);
    wcr(MICMD, 1);
    delay_us(12);
    bank(3);
    int n = 0;
    while (rcr(MISTAT, 1) & 1)
        if (++n > 1000)
            return -1;
    bank(2);
    wcr(MICMD, 0);
    *v = (uint16_t)(rcr(MIRDL, 1) | (rcr(MIRDH, 1) << 8));
    return 0;
}

static int enc_check(const char *when, uint32_t baud)
{
    G(GPIO_CONTROL) = 0;
    G(GPIO_BAUD) = baud;
    bank(3);
    uint8_t r0 = rcr(EREVID, 0), r1 = rcr(EREVID, 0), r2 = rcr(EREVID, 0);
    uint16_t p1 = 0, p2 = 0;
    int e = phy_read(PHID1, &p1) | phy_read(PHID2, &p2);
    int good = r0 == r1 && r1 == r2 && r0 != 0 && r0 < 0x20 && !e && p1 == 0x0083 && (p2 & 0xFFF0) == 0x1400;
    printf("bustest: enc %s baud %u revid %02x %02x %02x phid %04x %04x%s %s\n", when, (unsigned)baud,
           r0, r1, r2, p1, p2, e ? " timeout" : "", good ? "ok" : "BAD");
    return good;
}

/* ---- SD card: common/sd.c brings it up (mode 3, its CMD0 retries and calibration); the reads here run
 * mode 0, as Linux's mmc_spi will, and check the card's CRC16 ---- */
static uint8_t blk[512], ref[512];

static uint16_t crc16(const uint8_t *p, int n)   /* CRC16-CCITT (XMODEM), the SD data CRC */
{
    uint16_t c = 0;
    while (n--) {
        c ^= (uint16_t)(*p++ << 8);
        for (int i = 0; i < 8; i++)
            c = (c & 0x8000) ? (uint16_t)((c << 1) ^ 0x1021) : (uint16_t)(c << 1);
    }
    return c;
}

/* a command and its R1, CS# left low */
static uint8_t sd_cmd(uint8_t cmd, uint32_t arg, uint8_t crc)
{
    cs_lo(SD_CS);
    xfer(0xFF);
    xfer(0x40 | cmd);
    xfer(arg >> 24); xfer(arg >> 16); xfer(arg >> 8); xfer(arg);
    xfer(crc);
    uint8_t r = 0xFF;
    for (int i = 0; i < 10 && (r & 0x80); i++)
        r = xfer(0xFF);
    return r;
}
static void sd_end(void) { cs_hi(SD_CS); xfer(0xFF); }

/* a data block after an answered command: token, n bytes, CRC16; 0 = token seen and CRC right */
static int sd_data(uint8_t *p, int n, uint16_t *crc_out)
{
    int i;
    uint8_t t = 0xFF;
    for (i = 0; i < 100000 && t == 0xFF; i++)
        t = xfer(0xFF);
    if (t != 0xFE)
        return -1;
    for (i = 0; i < n; i++)
        p[i] = xfer(0xFF);
    uint16_t c = (uint16_t)(xfer(0xFF) << 8);
    c |= xfer(0xFF);
    *crc_out = c;
    return crc16(p, n) == c ? 0 : -2;
}

static int sd_read0(const char *when, uint32_t baud, uint16_t *crc)
{
    G(GPIO_CONTROL) = 0;
    G(GPIO_BAUD) = baud;
    uint8_t r = sd_cmd(17, 0, 0xFF);
    int e = r == 0 ? sd_data(blk, 512, crc) : -3;
    sd_end();
    int same = 1;
    for (int i = 0; i < 512; i++)
        if (blk[i] != ref[i])
            same = 0;
    printf("bustest: sd block 0 %s mode 0 baud %u r1 %02x rc %d crc %04x sig %02x%02x same %d\n", when,
           (unsigned)baud, r, e, *crc, blk[510], blk[511], same);
    return e || !same;
}

/* ---- ST7735S TFT, 128x160, RGB565 ---- */
static void tft_cmd(uint8_t c, const uint8_t *d, int n)
{
    G(GPIO_OUT) &= ~(TFT_A0 | TFT_CS);
    G(GPIO_TXDATA) = c;
    G(GPIO_OUT) |= TFT_A0;
    while (n--)
        G(GPIO_TXDATA) = *d++;
    cs_hi(TFT_CS);
}

static void tft_init(void)
{
    static const uint8_t colmod[] = {0x05}, madctl[] = {0x00},
                         caset[] = {0, 0, 0, 127}, raset[] = {0, 0, 0, 159};
    G(GPIO_CONTROL) = 0;
    G(GPIO_BAUD) = 1;
    tft_cmd(0x01, 0, 0);                /* SWRESET */
    delay_us(150000);
    tft_cmd(0x11, 0, 0);                /* SLPOUT */
    delay_us(150000);
    tft_cmd(0x3A, colmod, 1);           /* 16 bit/pixel */
    tft_cmd(0x36, madctl, 1);
    tft_cmd(0x2A, caset, 4);
    tft_cmd(0x2B, raset, 4);
    tft_cmd(0x13, 0, 0);                /* NORON */
    tft_cmd(0x29, 0, 0);                /* DISPON */
    delay_us(100000);
}

/* a full frame: 160 rows of 8 bands, the colour of a pixel from band y/20 (horizontal) or x/16 (vertical);
 * the TXDATA writes stall in hardware while the holding register is full. Returns microseconds. */
static uint32_t tft_frame(uint32_t baud, const uint16_t *col, int vertical)
{
    G(GPIO_BAUD) = baud;
    uint64_t t0 = mtime_read();
    G(GPIO_OUT) &= ~(TFT_A0 | TFT_CS);
    G(GPIO_TXDATA) = 0x2C;              /* RAMWR */
    G(GPIO_OUT) |= TFT_A0;
    for (int y = 0; y < 160; y++)
        for (int k = 0; k < 8; k++) {
            uint32_t c = col[vertical ? k : y / 20], hi = c >> 8, lo = c & 0xFF;
            for (int x = 0; x < 16; x++) {
                G(GPIO_TXDATA) = hi;
                G(GPIO_TXDATA) = lo;
            }
        }
    cs_hi(TFT_CS);
    return (uint32_t)((mtime_read() - t0) / (CLK_HZ / 1000000u));
}

int main(void)
{
    int ok = 1;
    static const uint16_t bars[8] = {0xFFFF, 0xFFE0, 0x07FF, 0x07E0, 0xF81F, 0xF800, 0x001F, 0x0000};
    static const uint16_t red[8] = {0xF800, 0xF800, 0xF800, 0xF800, 0xF800, 0xF800, 0xF800, 0xF800};

    /* every CS# high before the engine owns MOSI and SCK */
    G(GPIO_SPICTL) = 0;
    G(GPIO_OUT) |= ALL_CS;
    G(GPIO_CONTROL) = 0;
    G(GPIO_BAUD) = 7;
    G(GPIO_SPICTL) = 1;
    printf("bustest: out %02x in %02x int pin %d\n", (unsigned)(G(GPIO_OUT) & 0xFF),
           (unsigned)(G(GPIO_IN) & 0xFF), (G(GPIO_IN) & ENC_INT) ? 1 : 0);

    cs_lo(ENC_CS); xfer(0xFF); enc_desel();   /* ENC28J60 system reset command */
    delay_us(2000);
    printf("bustest: enc estat %02x\n", rcr(ESTAT, 0));
    ok &= enc_check("before", 2);
    enc_check("before", 1);

    int sdi = sd_init();
    int sdr = sdi ? -9 : sd_read(0, ref);
    printf("bustest: sd init rc %d tries %d sdhc %d blocks %u rx baud %d; block 0 (sd.c, mode 3) rc %d crc %04x\n",
           sdi, sd_cmd0_tries, sd_sdhc, (unsigned)sd_blocks, sd_rx_baud, sdr, crc16(ref, 512));
    uint16_t c1 = 0, c2 = 0, c3 = 0;
    int sdok = !sdi && !sdr && !sd_read0("before", 2, &c1);
    sd_read0("before", 1, &c2);
    if (!sdok)
        ok = 0;

    tft_init();
    uint32_t us_red = tft_frame(1, red, 0), us_v1 = tft_frame(1, bars, 1);
    delay_us(1000000);
    uint32_t us_h0 = tft_frame(0, bars, 0);
    printf("bustest: tft frame 40960 B: baud 1 %u us, %u us (%u KB/s); baud 0 %u us (%u KB/s)\n",
           (unsigned)us_red, (unsigned)us_v1, (unsigned)(40960000u / us_v1), (unsigned)us_h0,
           (unsigned)(40960000u / us_h0));

    ok &= enc_check("after", 2);
    if (sd_read0("after", 2, &c3) || !sdok || c3 != c1)
        ok = 0;
    printf("bustest: sd block 0 crc before %04x after %04x %s\n", c1, c3, c3 == c1 && sdok ? "same" : "BAD");
    printf("bustest: screen: 8 horizontal bands top to bottom white yellow cyan green magenta red blue black\n");
    printf("bustest: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
