/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_uart.c
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * Driver of the apb_uart UART. Reference: doc/apb_uart.md.
 *----------------------------------------------------------------------------*/
#include "apb_uart.h"

#define POLL_DEFAULT  1000000u

static uint32_t tx_level(const apb_uart_t *dev)
{
    return (dev->regs->STATUS & APB_UART_STATUS_TX_LVL_Msk) >> APB_UART_STATUS_TX_LVL_Pos;
}

static uint32_t rx_level(const apb_uart_t *dev)
{
    return (dev->regs->STATUS & APB_UART_STATUS_RX_LVL_Msk) >> APB_UART_STATUS_RX_LVL_Pos;
}

apb_uart_status_t apb_uart_init(apb_uart_t *dev, const apb_uart_config_t *cfg)
{
    if ((dev == NULL) || (cfg == NULL))
        return APB_UART_ERR_PARAM;
    dev->regs = (APB_UART_TypeDef *)cfg->base;
    uint32_t info = dev->regs->INFO;
    if (((info & APB_UART_INFO_VERSION_Msk) >> APB_UART_INFO_VERSION_Pos) != APB_UART_INFO_VERSION_1)
        return APB_UART_ERR_ABSENT;
    dev->tx_depth = 1u << ((info & APB_UART_INFO_TX_FIFO_AW_Msk) >> APB_UART_INFO_TX_FIFO_AW_Pos);
    dev->rx_depth = 1u << ((info & APB_UART_INFO_RX_FIFO_AW_Msk) >> APB_UART_INFO_RX_FIFO_AW_Pos);
    dev->poll     = POLL_DEFAULT;
    dev->regs->CTRL     = 3u << APB_UART_CTRL_DBITS_Pos;          /* 8N1, both directions off */
    dev->regs->ACTION   = APB_UART_ACTION_TX_FLUSH | APB_UART_ACTION_RX_FLUSH;
    dev->regs->IRQ_EN   = 0u;
    dev->regs->THRESH   = 0u;
    dev->regs->RXTO     = 0u;
    /* a character in progress completes before the transmitter is idle */
    for (uint32_t n = dev->poll; n != 0u; n--)
        if ((dev->regs->STATUS & APB_UART_STATUS_TX_ACTIVE) == 0u)
            break;
    dev->regs->IRQ_PEND = APB_UART_IRQ_STICKY;
    return APB_UART_OK;
}

apb_uart_status_t apb_uart_set_baud(apb_uart_t *dev, uint32_t pclk_hz, uint32_t baud)
{
    if ((dev == NULL) || (baud == 0u) || (pclk_hz / 16u < baud))
        return APB_UART_ERR_PARAM;
    uint32_t period = pclk_hz / baud;                               /* rounded, in 32 bits */
    if ((pclk_hz % baud) >= (baud - baud / 2u))
        period++;
    if (period > APB_UART_BAUD_Msk)
        return APB_UART_ERR_PARAM;
    dev->regs->BAUD = period;
    return APB_UART_OK;
}

apb_uart_status_t apb_uart_set_format(apb_uart_t *dev, unsigned dbits, apb_uart_parity_t parity,
                                      unsigned stop_bits)
{
    if ((dev == NULL) || (dbits < 5u) || (dbits > 8u) || (parity > APB_UART_PARITY_ODD) ||
        (stop_bits < 1u) || (stop_bits > 2u))
        return APB_UART_ERR_PARAM;
    uint32_t f = ((dbits - 5u) << APB_UART_CTRL_DBITS_Pos) |
                 ((parity != APB_UART_PARITY_NONE) ? APB_UART_CTRL_PAR_EN : 0u) |
                 ((parity == APB_UART_PARITY_ODD) ? APB_UART_CTRL_PAR_ODD : 0u) |
                 ((stop_bits == 2u) ? APB_UART_CTRL_STOP2 : 0u);
    dev->regs->CTRL = (dev->regs->CTRL & ~APB_UART_CTRL_FRAME_Msk) | f;
    return APB_UART_OK;
}

void apb_uart_enable(apb_uart_t *dev, bool tx, bool rx, bool cts, bool rts)
{
    if (dev == NULL)
        return;
    uint32_t c = dev->regs->CTRL & ~(APB_UART_CTRL_TX_EN | APB_UART_CTRL_RX_EN |
                                     APB_UART_CTRL_CTS_EN | APB_UART_CTRL_RTS_EN);
    dev->regs->CTRL = c | (tx ? APB_UART_CTRL_TX_EN : 0u) | (rx ? APB_UART_CTRL_RX_EN : 0u) |
                      (cts ? APB_UART_CTRL_CTS_EN : 0u) | (rts ? APB_UART_CTRL_RTS_EN : 0u);
}

apb_uart_status_t apb_uart_try_putc(apb_uart_t *dev, uint8_t c)
{
    if (tx_level(dev) >= dev->tx_depth)
        return APB_UART_ERR_FULL;
    dev->regs->TXDATA = c;
    return APB_UART_OK;
}

apb_uart_status_t apb_uart_putc(apb_uart_t *dev, uint8_t c)
{
    for (uint32_t n = dev->poll; n != 0u; n--)
        if (apb_uart_try_putc(dev, c) == APB_UART_OK)
            return APB_UART_OK;
    return APB_UART_ERR_TIMEOUT;
}

int32_t apb_uart_try_getc(apb_uart_t *dev)
{
    if (rx_level(dev) == 0u)
        return APB_UART_ERR_EMPTY;
    return (int32_t)(dev->regs->RXDATA & (APB_UART_RXDATA_DATA_Msk | APB_UART_RXDATA_FE |
                                          APB_UART_RXDATA_PE | APB_UART_RXDATA_BRK));
}

int32_t apb_uart_getc(apb_uart_t *dev)
{
    for (uint32_t n = dev->poll; n != 0u; n--) {
        int32_t v = apb_uart_try_getc(dev);
        if (v >= 0)
            return v;
    }
    return APB_UART_ERR_TIMEOUT;
}

apb_uart_status_t apb_uart_write(apb_uart_t *dev, const uint8_t *data, size_t n, bool wait_done)
{
    if ((dev == NULL) || ((data == NULL) && (n != 0u)))
        return APB_UART_ERR_PARAM;
    for (size_t i = 0u; i < n; i++)
        if (apb_uart_putc(dev, data[i]) != APB_UART_OK)
            return APB_UART_ERR_TIMEOUT;
    if (wait_done) {
        /* the budget restarts whenever a byte leaves the FIFO */
        uint32_t lvl = tx_level(dev);
        for (uint32_t k = dev->poll; k != 0u; k--) {
            uint32_t st = dev->regs->STATUS;
            if (st & APB_UART_STATUS_TX_IDLE)
                return APB_UART_OK;
            uint32_t now = (st & APB_UART_STATUS_TX_LVL_Msk) >> APB_UART_STATUS_TX_LVL_Pos;
            if (now < lvl) {
                lvl = now;
                k = dev->poll;
            }
        }
        return APB_UART_ERR_TIMEOUT;
    }
    return APB_UART_OK;
}

apb_uart_status_t apb_uart_read(apb_uart_t *dev, uint8_t *data, size_t n, uint32_t *flags)
{
    uint32_t f = 0u;
    if ((dev == NULL) || ((data == NULL) && (n != 0u)))
        return APB_UART_ERR_PARAM;
    for (size_t i = 0u; i < n; i++) {
        int32_t v = apb_uart_getc(dev);
        if (v < 0) {
            if (flags != NULL)
                *flags = f;
            return (apb_uart_status_t)v;
        }
        data[i] = (uint8_t)v;
        f |= (uint32_t)v & (APB_UART_RXDATA_FE | APB_UART_RXDATA_PE | APB_UART_RXDATA_BRK);
    }
    if (flags != NULL)
        *flags = f;
    return APB_UART_OK;
}

apb_uart_status_t apb_uart_send_break(apb_uart_t *dev, uint32_t pclk_hz, uint32_t baud, uint32_t nbits)
{
    if ((dev == NULL) || (baud == 0u) || (pclk_hz == 0u))
        return APB_UART_ERR_PARAM;
    /* bytes already queued go first: wait until nothing is being sent (with
     * TX_EN clear, only the character in progress) */
    uint32_t n = dev->poll;
    for (; n != 0u; n--) {
        uint32_t st = dev->regs->STATUS;
        bool     en = (dev->regs->CTRL & APB_UART_CTRL_TX_EN) != 0u;
        if ((st & APB_UART_STATUS_TX_IDLE) || (!en && !(st & APB_UART_STATUS_TX_ACTIVE)))
            break;
    }
    if (n == 0u)
        return APB_UART_ERR_TIMEOUT;
    /* the line goes low on the edge that ends this write; each STATUS poll
     * lasts at least one pclk cycle, so the break lasts at least nbits bits */
    dev->regs->CTRL |= APB_UART_CTRL_BREAK;
    uint32_t per_bit = pclk_hz / baud;
    for (uint32_t b = 0u; b < nbits; b++)
        for (uint32_t c = per_bit; c != 0u; c--)
            (void)dev->regs->STATUS;
    dev->regs->CTRL &= ~APB_UART_CTRL_BREAK;
    return APB_UART_OK;
}
