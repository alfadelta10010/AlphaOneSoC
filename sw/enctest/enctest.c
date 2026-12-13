/* ENC28J60 Ethernet controller on the shared SPI bus: a board-only wiring check (no bench model).
 * Arty wiring (fpga/arty/README.md): CS# uo_out[0], MOSI uo_out[1], SCK uo_out[3], MISO ui_in[1],
 * RST# uo_out[6] (resets low: the chip is held in reset until OUT bit 6 is set), INT# ui_in[7].
 * The ENC28J60 takes SPI mode 0 only. Steps: hardware reset, system reset command, then at each BAUD
 * the revision ID (an ETH register) and the PHY ID (through the MII registers: the chip's errata
 * want SCK >= 8 MHz there, i.e. BAUD <= 2 at 52.63 MHz), the link state, and INT# through a DMA
 * checksum, which sets EIR.DMAIF: INT# must go low, GPIO IN_IP bit 7 must catch the edge, and
 * clearing DMAIF must take INT# high again. PASS needs BAUD 2 (Linux's spi-max-frequency) right. */
#include "soc.h"

extern int printf(const char *, ...);

#define G(o)        (*reg32(GPIO_BASE + (o)))
#define GPIO_IN     0x04
#define GPIO_IN_IE  0x18
#define GPIO_IN_IP  0x1C
#define ENC_CS      0x01    /* OUT bit 0 */
#define ENC_RST     0x40    /* OUT bit 6 */
#define ENC_INT     0x80    /* IN bit 7 */

/* ENC28J60 registers: the common ones are in every bank */
#define EIE      0x1B
#define EIR      0x1C
#define ESTAT    0x1D
#define ECON1    0x1F
#define EDMASTL  0x10       /* bank 0 */
#define EDMASTH  0x11
#define EDMANDL  0x12
#define EDMANDH  0x13
#define MICMD    0x12       /* bank 2, MII */
#define MIREGADR 0x14
#define MIRDL    0x18
#define MIRDH    0x19
#define MISTAT   0x0A       /* bank 3, MII */
#define EREVID   0x12       /* bank 3, ETH */
#define PHSTAT1  0x01       /* PHY registers */
#define PHID1    0x02
#define PHID2    0x03
#define PHSTAT2  0x11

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

static void sel(void)   { G(GPIO_OUT) &= ~ENC_CS; }
static void desel(void) { delay_us(1); G(GPIO_OUT) |= ENC_CS; }   /* CS# hold after a MAC/MII write: 210 ns */

/* mac: a MAC or MII register, which shifts out a dummy byte before the data */
static uint8_t rcr(uint8_t a, int mac)
{
    sel();
    xfer(a & 0x1F);
    if (mac)
        xfer(0);
    uint8_t v = xfer(0);
    desel();
    return v;
}
static void op(uint8_t opc, uint8_t a, uint8_t v) { sel(); xfer(opc | (a & 0x1F)); xfer(v); desel(); }
static void wcr(uint8_t a, uint8_t v) { op(0x40, a, v); }
static void bfs(uint8_t a, uint8_t m) { op(0x80, a, m); }
static void bfc(uint8_t a, uint8_t m) { op(0xA0, a, m); }
static void bank(uint8_t b) { bfc(ECON1, 3); bfs(ECON1, b); }

static int phy_read(uint8_t r, uint16_t *v)
{
    bank(2);
    wcr(MIREGADR, r);
    wcr(MICMD, 1);                  /* MIIRD */
    delay_us(12);                   /* 10.24 us */
    bank(3);
    int n = 0;
    while (rcr(MISTAT, 1) & 1)      /* BUSY */
        if (++n > 1000)
            return -1;
    bank(2);
    wcr(MICMD, 0);
    *v = (uint16_t)(rcr(MIRDL, 1) | (rcr(MIRDH, 1) << 8));
    return 0;
}

int main(void)
{
    int ok = 1;

    /* hardware reset with CS# high, then the SPI engine in mode 0 (EN only with every CS# high) */
    G(GPIO_SPICTL) = 0;
    G(GPIO_OUT) = (G(GPIO_OUT) | ENC_CS) & ~ENC_RST;
    delay_us(100);
    G(GPIO_OUT) |= ENC_RST;
    delay_us(2000);
    G(GPIO_BAUD) = 7;
    G(GPIO_CONTROL) = 0;            /* CPOL 0, CPHA 0 */
    G(GPIO_SPICTL) = 1;
    sel(); xfer(0xFF); desel();     /* system reset command */
    delay_us(2000);                 /* errata: wait 1 ms, ESTAT.CLKRDY is not reliable after a reset */
    printf("enctest: estat %02x int pin %d\n", rcr(ESTAT, 0), (G(GPIO_IN) & ENC_INT) ? 1 : 0);

    static const uint8_t bauds[] = {7, 4, 3, 2, 1};
    for (unsigned i = 0; i < sizeof bauds; i++) {
        uint8_t b = bauds[i];
        G(GPIO_BAUD) = b;
        bank(3);
        uint8_t r0 = rcr(EREVID, 0), r1 = rcr(EREVID, 0), r2 = rcr(EREVID, 0);
        uint16_t p1 = 0, p2 = 0;
        int e = phy_read(PHID1, &p1) | phy_read(PHID2, &p2);
        int good = r0 == r1 && r1 == r2 && r0 != 0 && r0 < 0x20 && !e && p1 == 0x0083 && (p2 & 0xFFF0) == 0x1400;
        printf("enctest: baud %d sck %d kHz revid %02x %02x %02x phid %04x %04x%s %s\n", b,
               (int)(CLK_HZ / 2000u / (b + 1u)), r0, r1, r2, p1, p2, e ? " timeout" : "", good ? "ok" : "BAD");
        if (b == 2 && !good)
            ok = 0;
    }

    G(GPIO_BAUD) = 2;
    uint16_t s1 = 0, s2 = 0;
    phy_read(PHSTAT1, &s1);
    phy_read(PHSTAT2, &s2);
    printf("enctest: phstat1 %04x phstat2 %04x link %d\n", s1, s2, (s2 >> 10) & 1);

    /* INT#: a DMA checksum over 256 bytes of the buffer memory sets EIR.DMAIF */
    int pin0 = (G(GPIO_IN) & ENC_INT) ? 1 : 0;
    G(GPIO_IN_IP) = ENC_INT;        /* W1C a stale edge */
    bank(0);
    wcr(EDMASTL, 0); wcr(EDMASTH, 0);
    wcr(EDMANDL, 0); wcr(EDMANDH, 1);
    wcr(EIE, 0xA0);                 /* INTIE | DMAIE */
    bfs(ECON1, 0x30);               /* CSUMEN | DMAST */
    int n = 0;
    while ((rcr(ECON1, 0) & 0x20) && ++n < 100000)
        ;
    delay_us(5);
    uint8_t eir = rcr(EIR, 0);
    int pin1 = (G(GPIO_IN) & ENC_INT) ? 1 : 0;
    int ip1 = (G(GPIO_IN_IP) & ENC_INT) ? 1 : 0;
    bfc(EIR, 0x20);                 /* clear DMAIF: INT# goes high */
    delay_us(5);
    int pin2 = (G(GPIO_IN) & ENC_INT) ? 1 : 0;
    wcr(EIE, 0);
    G(GPIO_IN_IP) = ENC_INT;
    int intok = pin0 == 1 && (eir & 0x20) && pin1 == 0 && ip1 == 1 && pin2 == 1;
    printf("enctest: int before %d, dma done %d eir %02x, int %d ip %d, after clear %d %s\n",
           pin0, n < 100000, eir, pin1, ip1, pin2, intok ? "ok" : "BAD");
    if (!intok)
        ok = 0;

    printf("enctest: done\n");
    return ok ? 0 : 1;
}
