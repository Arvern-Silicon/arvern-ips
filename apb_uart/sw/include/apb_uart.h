/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_uart.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * Driver of the apb_uart UART.
 *   apb_uart_init         checks the block, disables both directions, empties the FIFOs
 *   apb_uart_set_baud     BAUD from the clock and the rate
 *   apb_uart_set_format   data bits, parity, stop bits
 *   apb_uart_enable       transmitter and receiver enables, flow control
 *   apb_uart_putc / _getc blocking single characters (poll budget)
 *   apb_uart_try_putc / _try_getc   non-blocking
 *   apb_uart_write / _read          blocking buffers
 * A received character comes with its flags (framing, parity, break) in the
 * value apb_uart_getc returns.
 *----------------------------------------------------------------------------*/
#ifndef APB_UART_H
#define APB_UART_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "apb_uart_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    APB_UART_OK          =  0,
    APB_UART_ERR_PARAM   = -1,    /* null pointer, rate 0 or above f_pclk / 16, bad format   */
    APB_UART_ERR_ABSENT  = -2,    /* no apb_uart of a known version at the base address      */
    APB_UART_ERR_TIMEOUT = -3,    /* the poll budget ran out                                  */
    APB_UART_ERR_EMPTY   = -4,    /* try_getc: nothing received                               */
    APB_UART_ERR_FULL    = -5     /* try_putc: the transmit FIFO is full                      */
} apb_uart_status_t;

typedef enum {
    APB_UART_PARITY_NONE = 0,
    APB_UART_PARITY_EVEN = 1,
    APB_UART_PARITY_ODD  = 2
} apb_uart_parity_t;

typedef struct {
    uintptr_t base;               /* register window base address */
} apb_uart_config_t;

typedef struct {                  /* filled by apb_uart_init() */
    APB_UART_TypeDef *regs;
    uint32_t          tx_depth;   /* transmit FIFO bytes   */
    uint32_t          rx_depth;   /* receive FIFO entries  */
    uint32_t          poll;       /* poll budget of a blocking call (default 1000000) */
} apb_uart_t;

/* Bind the handle to the block at cfg->base: APB_UART_ERR_ABSENT unless INFO
 * reads version 1. Disables both directions (a character in progress
 * completes), empties both FIFOs, clears IRQ_EN, THRESH and RXTO; the frame is
 * left at 8 data bits, no parity, one stop bit. */
apb_uart_status_t apb_uart_init(apb_uart_t *dev, const apb_uart_config_t *cfg);

/* BAUD = round(pclk_hz / baud): the bit period in pclk cycles (doc "Baud
 * rate"). APB_UART_ERR_PARAM if baud is 0 or above pclk_hz / 16, or the period
 * does not fit 20 bits. Call with both directions idle. */
apb_uart_status_t apb_uart_set_baud(apb_uart_t *dev, uint32_t pclk_hz, uint32_t baud);

/* Data bits 5..8, parity, one or two stop bits. Call with both directions idle. */
apb_uart_status_t apb_uart_set_format(apb_uart_t *dev, unsigned dbits, apb_uart_parity_t parity,
                                      unsigned stop_bits);

/* Enable or disable each direction; cts / rts enable the hardware flow
 * control of that direction (CTRL.CTS_EN, CTRL.RTS_EN). */
void apb_uart_enable(apb_uart_t *dev, bool tx, bool rx, bool cts, bool rts);

/* One character, waiting for room in the transmit FIFO. */
apb_uart_status_t apb_uart_putc(apb_uart_t *dev, uint8_t c);
apb_uart_status_t apb_uart_try_putc(apb_uart_t *dev, uint8_t c);

/* One received entry, waiting for it: >= 0 is the RXDATA value (byte in
 * [7:0], APB_UART_RXDATA_FE / _PE / _BRK flags above it), < 0 a status. */
int32_t apb_uart_getc(apb_uart_t *dev);
int32_t apb_uart_try_getc(apb_uart_t *dev);

/* n bytes from data, then (if wait_done) until the last stop bit is sent;
 * the poll budget restarts at each byte, so it bounds a stall, not the length. */
apb_uart_status_t apb_uart_write(apb_uart_t *dev, const uint8_t *data, size_t n, bool wait_done);

/* n received bytes into data. *flags (if not NULL) gets the OR of the flags
 * of those entries, 0 when every byte arrived clean. */
apb_uart_status_t apb_uart_read(apb_uart_t *dev, uint8_t *data, size_t n, uint32_t *flags);

/* After the bytes already queued, a break of at least nbits bit times
 * (CTRL.BREAK; each STATUS poll lasts at least one pclk cycle), then the mark. */
apb_uart_status_t apb_uart_send_break(apb_uart_t *dev, uint32_t pclk_hz, uint32_t baud, uint32_t nbits);

/* Interrupt helpers (IRQ_EN / IRQ_PEND bits, APB_UART_IRQ_*) */
static inline void     apb_uart_irq_enable(apb_uart_t *dev, uint32_t m)  { dev->regs->IRQ_EN_SET = m; }
static inline void     apb_uart_irq_disable(apb_uart_t *dev, uint32_t m) { dev->regs->IRQ_EN_CLR = m; }
static inline uint32_t apb_uart_irq_pending(const apb_uart_t *dev)       { return dev->regs->IRQ_PEND; }
static inline void     apb_uart_irq_clear(apb_uart_t *dev, uint32_t m)   { dev->regs->IRQ_PEND = m; }
static inline void     apb_uart_set_thresholds(apb_uart_t *dev, uint32_t tx_thr, uint32_t rx_thr)
{
    dev->regs->THRESH = ((tx_thr & 0x1FFu) << APB_UART_THRESH_TX_THR_Pos) |
                        ((rx_thr & 0x1FFu) << APB_UART_THRESH_RX_THR_Pos);
}
static inline void     apb_uart_set_rx_timeout(apb_uart_t *dev, uint32_t bit_times) { dev->regs->RXTO = bit_times & 0xFFu; }

#ifdef __cplusplus
}
#endif

#endif /* APB_UART_H */
