/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_i2c.c
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * Driver of the apb_i2c controller. Reference: doc/apb_i2c.md.
 *----------------------------------------------------------------------------*/
#include "apb_i2c.h"

#define POLL_DEFAULT  1000000u

/* UM10204 table 11 minimums, ns: Standard-mode, Fast-mode, Fast-mode Plus */
static const uint16_t t_low_ns[3]  = { 4700u, 1300u, 500u };
static const uint16_t t_high_ns[3] = { 4000u,  600u, 260u };
static const uint16_t t_sudat_ns[3] = { 250u,  100u,  50u };

/* Cycles of pclk_hz covering ns nanoseconds, rounded up */
static uint32_t cycles(uint32_t pclk_hz, uint32_t ns)
{
    return (uint32_t)(((uint64_t)pclk_hz * ns + 999999999u) / 1000000000u);
}

/* Bring the controller to STATUS.IDLE with nothing queued or dropped: ABORT
 * (a STOP if the bus is owned) and CMD_FLUSH, then wait. 0 if it stays busy
 * (a target holding SCL with TIMEOUT = 0). */
static int quiesce(apb_i2c_t *dev)
{
    uint32_t st = dev->regs->STATUS;
    if ((st & APB_I2C_STATUS_IDLE_Msk) && !(st & APB_I2C_STATUS_DROP_Msk))
        return 1;
    dev->regs->ACTION = APB_I2C_ACTION_ABORT | APB_I2C_ACTION_CMD_FLUSH;
    for (uint32_t n = dev->poll; n != 0u; n--)
        if (dev->regs->STATUS & APB_I2C_STATUS_IDLE_Msk)
            return 1;
    return 0;
}

apb_i2c_status_t apb_i2c_init(apb_i2c_t *dev, const apb_i2c_config_t *cfg)
{
    if ((dev == NULL) || (cfg == NULL))
        return APB_I2C_ERR_PARAM;
    dev->regs = (APB_I2C_TypeDef *)cfg->base;
    uint32_t info = dev->regs->INFO;
    if (((info & APB_I2C_INFO_VERSION_Msk) >> APB_I2C_INFO_VERSION_Pos) != APB_I2C_INFO_VERSION_1)
        return APB_I2C_ERR_ABSENT;
    dev->cmd_depth = 1u << ((info & APB_I2C_INFO_CMD_FIFO_AW_Msk) >> APB_I2C_INFO_CMD_FIFO_AW_Pos);
    dev->rx_depth  = 1u << ((info & APB_I2C_INFO_RX_FIFO_AW_Msk) >> APB_I2C_INFO_RX_FIFO_AW_Pos);
    dev->poll      = POLL_DEFAULT;
    dev->regs->CTRL     = 0u;
    int ok = quiesce(dev);
    dev->regs->ACTION   = APB_I2C_ACTION_RX_FLUSH;
    dev->regs->IRQ_PEND = APB_I2C_IRQ_STICKY;
    return ok ? APB_I2C_OK : APB_I2C_ERR_TIMEOUT;
}

apb_i2c_status_t apb_i2c_set_rate(apb_i2c_t *dev, uint32_t pclk_hz, uint32_t scl_hz, uint32_t rise_ns)
{
    if ((dev == NULL) || (pclk_hz == 0u) || (scl_hz == 0u) || (scl_hz > 1000000u))
        return APB_I2C_ERR_PARAM;
    unsigned m = (scl_hz <= 100000u) ? 0u : (scl_hz <= 400000u) ? 1u : 2u;

    uint32_t filt = cycles(pclk_hz, 50u);           /* pulses of FILT cycles are rejected */
    if (filt > 15u)
        filt = 15u;
    uint32_t hold = cycles(pclk_hz, 300u);
    if (hold == 0u)
        hold = 1u;
    uint32_t rise = cycles(pclk_hz, rise_ns);

    /* minimums: tLOW and the data set-up after the hold; tHIGH (which also
     * sets tHD;STA). tLOW and tHD;STA are counted from the pull requests: a
     * margin of one edge time (rise_ns, taken for the fall too) covers the
     * fall that comes out of them. */
    uint32_t lmin = cycles(pclk_hz, t_low_ns[m] + rise_ns);
    uint32_t lsu  = hold + cycles(pclk_hz, t_sudat_ns[m] + rise_ns) + 1u;
    if (lsu > lmin)
        lmin = lsu;
    uint32_t hmin = cycles(pclk_hz, t_high_ns[m] + rise_ns);
    if (hmin == 0u)
        hmin = 1u;

    /* period = SCL_LOW + SCL_HIGH + FILT + 3 cycles + rise time (doc "Timing
     * counts"): share what the rate leaves above the minimums */
    uint32_t period = (pclk_hz + scl_hz - 1u) / scl_hz;
    uint32_t fixed  = filt + 4u + rise;
    uint32_t lo = lmin, hi = hmin;
    if (period > fixed + lmin + hmin) {
        uint32_t extra = period - fixed - lmin - hmin;
        lo += (extra + 1u) / 2u;
        hi += extra / 2u;
    }
    if ((lo > 0xFFFFu) || (hi > 0xFFFFu))
        return APB_I2C_ERR_PARAM;

    uint32_t to = (uint32_t)(((uint64_t)pclk_hz / 100u + 255u) / 256u);      /* 10 ms */
    if (to > 0xFFFFu)
        to = 0xFFFFu;

    if (!quiesce(dev))
        return APB_I2C_ERR_TIMEOUT;
    dev->regs->CTRL    = 0u;
    dev->regs->TIMING0 = (hi << APB_I2C_TIMING0_SCL_HIGH_Pos) | (lo << APB_I2C_TIMING0_SCL_LOW_Pos);
    dev->regs->TIMING1 = (filt << APB_I2C_TIMING1_FILT_Pos) | (hold << APB_I2C_TIMING1_SDA_HOLD_Pos);
    dev->regs->TIMEOUT = to;
    dev->regs->CTRL    = APB_I2C_CTRL_EN_Msk;
    return APB_I2C_OK;
}

/*---------------------------------------------------------------------------
 * Blocking transfers
 *---------------------------------------------------------------------------*/

typedef struct {
    uint8_t *rd;                    /* where received bytes go */
    size_t   left;                  /* bytes still expected    */
    uint32_t budget;                /* polls left              */
} xfer_t;

/* One poll: move the received bytes to the caller's buffer; false once the
 * budget is spent or the controller reported a bus error */
static int poll_step(apb_i2c_t *dev, xfer_t *x)
{
    uint32_t lvl = (dev->regs->STATUS & APB_I2C_STATUS_RX_LVL_Msk) >> APB_I2C_STATUS_RX_LVL_Pos;
    while ((lvl != 0u) && (x->left != 0u)) {
        *x->rd++ = (uint8_t)dev->regs->RXDATA;
        x->left--;
        lvl--;
    }
    if (x->budget == 0u)
        return 0;
    x->budget--;
    return (dev->regs->IRQ_PEND & APB_I2C_IRQ_BUS_ERR) == 0u;
}

static int push(apb_i2c_t *dev, xfer_t *x, uint32_t entry)
{
    do {                            /* a bus error flushed the queue: push nothing more */
        if (!poll_step(dev, x))
            return 0;
    } while (((dev->regs->STATUS & APB_I2C_STATUS_CMD_LVL_Msk) >> APB_I2C_STATUS_CMD_LVL_Pos) >= dev->cmd_depth);
    dev->regs->CMD = entry;
    return 1;
}

static int begin(apb_i2c_t *dev, xfer_t *x, uint8_t *rd, size_t n)
{
    if (!quiesce(dev))
        return 0;
    dev->regs->ACTION   = APB_I2C_ACTION_RX_FLUSH;
    dev->regs->IRQ_PEND = APB_I2C_IRQ_STICKY;
    x->rd     = rd;
    x->left   = n;
    x->budget = dev->poll;
    return 1;
}

/* Wait for the STOP (DONE) or a bus error, then report */
static apb_i2c_status_t finish(apb_i2c_t *dev, xfer_t *x, int ok)
{
    while (ok && ((dev->regs->IRQ_PEND & APB_I2C_IRQ_DONE) == 0u))
        ok = poll_step(dev, x);
    uint32_t pend = dev->regs->IRQ_PEND;
    if (pend & APB_I2C_IRQ_BUS_ERR)
        return APB_I2C_ERR_BUS;
    if (!ok) {
        quiesce(dev);
        return APB_I2C_ERR_TIMEOUT;
    }
    if (pend & APB_I2C_IRQ_NACK)
        return APB_I2C_ERR_NACK;
    while ((x->left != 0u) && poll_step(dev, x))
        ;
    return (x->left == 0u) ? APB_I2C_OK : APB_I2C_ERR_TIMEOUT;
}

/* Read entries for n bytes (at most 256 each), the last with STOP */
static int push_reads(apb_i2c_t *dev, xfer_t *x, size_t n)
{
    while (n != 0u) {
        size_t k = (n > 256u) ? 256u : n;
        n -= k;
        if (!push(dev, x, APB_I2C_CMD_READ | ((n == 0u) ? APB_I2C_CMD_STOP : 0u) | (uint32_t)(k - 1u)))
            return 0;
    }
    return 1;
}

apb_i2c_status_t apb_i2c_recover(apb_i2c_t *dev)
{
    xfer_t x;
    if (dev == NULL)
        return APB_I2C_ERR_PARAM;
    if (!begin(dev, &x, NULL, 0u))
        return APB_I2C_ERR_TIMEOUT;
    dev->regs->ACTION = APB_I2C_ACTION_RECOVER;
    return finish(dev, &x, 1);
}

apb_i2c_status_t apb_i2c_probe(apb_i2c_t *dev, uint8_t addr)
{
    return apb_i2c_write(dev, addr, NULL, 0u);
}

apb_i2c_status_t apb_i2c_write(apb_i2c_t *dev, uint8_t addr, const uint8_t *data, size_t n)
{
    xfer_t x;
    if ((dev == NULL) || (addr > 0x7Fu) || ((data == NULL) && (n != 0u)))
        return APB_I2C_ERR_PARAM;
    if (!begin(dev, &x, NULL, 0u))
        return APB_I2C_ERR_TIMEOUT;
    int ok = push(dev, &x, APB_I2C_CMD_START | ((n == 0u) ? APB_I2C_CMD_STOP : 0u) | ((uint32_t)addr << 1));
    for (size_t i = 0u; ok && (i < n); i++)
        ok = push(dev, &x, ((i == n - 1u) ? APB_I2C_CMD_STOP : 0u) | data[i]);
    return finish(dev, &x, ok);
}

apb_i2c_status_t apb_i2c_read(apb_i2c_t *dev, uint8_t addr, uint8_t *data, size_t n)
{
    xfer_t x;
    if ((dev == NULL) || (addr > 0x7Fu) || (data == NULL) || (n == 0u))
        return APB_I2C_ERR_PARAM;
    if (!begin(dev, &x, data, n))
        return APB_I2C_ERR_TIMEOUT;
    int ok = push(dev, &x, APB_I2C_CMD_START | ((uint32_t)addr << 1) | 1u) && push_reads(dev, &x, n);
    return finish(dev, &x, ok);
}

apb_i2c_status_t apb_i2c_write_read(apb_i2c_t *dev, uint8_t addr, const uint8_t *wr, size_t nw,
                                    uint8_t *rd, size_t nr)
{
    xfer_t x;
    if (nw == 0u)
        return apb_i2c_read(dev, addr, rd, nr);
    if ((dev == NULL) || (addr > 0x7Fu) || (wr == NULL) || (rd == NULL) || (nr == 0u))
        return APB_I2C_ERR_PARAM;
    if (!begin(dev, &x, rd, nr))
        return APB_I2C_ERR_TIMEOUT;
    int ok = push(dev, &x, APB_I2C_CMD_START | ((uint32_t)addr << 1));
    for (size_t i = 0u; ok && (i < nw); i++)
        ok = push(dev, &x, wr[i]);
    ok = ok && push(dev, &x, APB_I2C_CMD_START | ((uint32_t)addr << 1) | 1u) && push_reads(dev, &x, nr);
    return finish(dev, &x, ok);
}
