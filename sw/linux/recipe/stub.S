	/* First-stage stub: the loader jumps here with a0 = a1 = 0. */
	.section .text
	.globl _start
_start:
	csrwi	mcounteren, 7		/* boot contract rule 9: U-mode rdcycle/rdtime/rdinstret (resets to 0; the DT says zicntr) */
	/* boot contract rule 3: SPICTL.EN = 1 (spi-oc-tiny never writes it; with EN = 0 MOSI and SCK stay
	 * on OUT bits 1 and 3 and every SPI transfer is lost). Only with every CS# high: OUT bits 0 and 5. */
	li	t0, 0x10010000
	lw	t1, 0(t0)
	ori	t1, t1, 0x21
	sw	t1, 0(t0)
	li	t1, 1
	sw	t1, 12(t0)		/* GPIO +0x0C SPICTL */
	li	a0, 0			/* hartid */
	li	a1, DTB_ADDR
	li	t0, KERNEL_ADDR
	jr	t0
