/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_i2c.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * Driver of the apb_i2c controller (single controller, 7-bit addresses).
 *   apb_i2c_init         checks the block, disables it, empties both FIFOs
 *   apb_i2c_set_rate     bus timing counts from the clock, the rate and the
 *                        rise time; enables the controller
 *   apb_i2c_recover      clocks SCL until a target releases SDA, then STOP
 *   apb_i2c_probe        does a target acknowledge its address
 *   apb_i2c_write        one write transfer
 *   apb_i2c_read         one read transfer
 *   apb_i2c_write_read   a write, a repeated START, a read (register reads)
 * The transfer functions have the shapes of the bit-banged apb_gpio_i2c layer
 * and block: they push the entries as the command FIFO has room, drain the
 * receive FIFO as bytes arrive, and wait for the STOP. Each poll of the
 * controller counts against the handle's poll budget; an exhausted budget
 * aborts the transfer and waits for STATUS.IDLE (APB_I2C_ERR_TIMEOUT). Each
 * call first ends whatever an earlier one left (ABORT, CMD_FLUSH).
 *----------------------------------------------------------------------------*/
#ifndef APB_I2C_H
#define APB_I2C_H

#include <stddef.h>
#include <stdint.h>
#include "apb_i2c_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    APB_I2C_OK          =  0,
    APB_I2C_ERR_PARAM   = -1,    /* null pointer, bad address or length, unusable clock rate        */
    APB_I2C_ERR_NACK    = -2,    /* the target did not acknowledge its address or a data byte       */
    APB_I2C_ERR_BUS     = -3,    /* BUS_ERR: SCL held low past TIMEOUT, or SDA stuck after recovery */
    APB_I2C_ERR_ABSENT  = -4,    /* no apb_i2c of a known version at the base address               */
    APB_I2C_ERR_TIMEOUT = -5     /* the poll budget ran out (the transfer was aborted)              */
} apb_i2c_status_t;

typedef struct {
    uintptr_t base;              /* register window base address */
} apb_i2c_config_t;

typedef struct {                 /* filled by apb_i2c_init() */
    APB_I2C_TypeDef *regs;
    uint32_t         cmd_depth;  /* command FIFO entries   */
    uint32_t         rx_depth;   /* receive FIFO bytes     */
    uint32_t         poll;       /* poll budget of a transfer (default 1000000) */
} apb_i2c_t;

/* Bind the handle to the block at cfg->base: APB_I2C_ERR_ABSENT unless INFO
 * reads version 1. Disables the controller, ends any transaction left over
 * (ABORT, CMD_FLUSH) and empties both FIFOs. */
apb_i2c_status_t apb_i2c_init(apb_i2c_t *dev, const apb_i2c_config_t *cfg);

/* Program the timing for scl_hz from a pclk of pclk_hz, with rise_ns the rise
 * time of the bus lines: Standard-mode up to 100 kHz, Fast-mode up to 400 kHz,
 * Fast-mode Plus up to 1 MHz, each within its UM10204 minimums (doc "Timing
 * counts"); a 50 ns spike filter, a 300 ns data hold and a 10 ms clock-stretch
 * timeout. With a pclk too slow for the rate the minimums win and the bus runs
 * slower than asked. Enables the controller. APB_I2C_ERR_PARAM if the rate is
 * 0 or above 1 MHz, or a count does not fit 16 bits. */
apb_i2c_status_t apb_i2c_set_rate(apb_i2c_t *dev, uint32_t pclk_hz, uint32_t scl_hz,
                                  uint32_t rise_ns);

/* RECOVER: with SDA low, clock SCL up to nine times until SDA is released,
 * then STOP. APB_I2C_ERR_BUS if SDA is still low. */
apb_i2c_status_t apb_i2c_recover(apb_i2c_t *dev);

/* START, the address with the write bit, STOP: APB_I2C_OK if a target at addr
 * (7 bits) acknowledged, APB_I2C_ERR_NACK if none did. */
apb_i2c_status_t apb_i2c_probe(apb_i2c_t *dev, uint8_t addr);

/* START, address + write, n bytes from data, STOP (n = 0 is a probe). A NACK
 * ends the transfer with a STOP and APB_I2C_ERR_NACK. */
apb_i2c_status_t apb_i2c_write(apb_i2c_t *dev, uint8_t addr, const uint8_t *data, size_t n);

/* START, address + read, n bytes into data (each acknowledged but the last),
 * STOP. n is at least 1. */
apb_i2c_status_t apb_i2c_read(apb_i2c_t *dev, uint8_t addr, uint8_t *data, size_t n);

/* START, address + write, nw bytes from wr, repeated START, address + read,
 * nr bytes into rd, STOP: a register read is wr = the register number. nr is
 * at least 1; with nw = 0 this is apb_i2c_read. */
apb_i2c_status_t apb_i2c_write_read(apb_i2c_t *dev, uint8_t addr, const uint8_t *wr, size_t nw,
                                    uint8_t *rd, size_t nr);

/* Interrupt helpers (IRQ_EN / IRQ_PEND bits, APB_I2C_IRQ_*) */
static inline void     apb_i2c_irq_enable(apb_i2c_t *dev, uint32_t m)  { dev->regs->IRQ_EN_SET = m; }
static inline void     apb_i2c_irq_disable(apb_i2c_t *dev, uint32_t m) { dev->regs->IRQ_EN_CLR = m; }
static inline uint32_t apb_i2c_irq_pending(const apb_i2c_t *dev)       { return dev->regs->IRQ_PEND; }
static inline void     apb_i2c_irq_clear(apb_i2c_t *dev, uint32_t m)   { dev->regs->IRQ_PEND = m; }

#ifdef __cplusplus
}
#endif

#endif /* APB_I2C_H */
