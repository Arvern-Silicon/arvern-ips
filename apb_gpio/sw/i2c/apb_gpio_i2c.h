/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_gpio_i2c.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * An I2C controller (single master, 7-bit addresses) on two apb_gpio pins,
 * driven by software.
 *
 *   apb_gpio_i2c_init        binds the pins and the clock rate, frees a stuck bus
 *   apb_gpio_i2c_recover     clocks SCL until a target releases SDA, then STOP
 *   apb_gpio_i2c_probe       does a target acknowledge its address
 *   apb_gpio_i2c_write       one write transfer
 *   apb_gpio_i2c_read        one read transfer
 *   apb_gpio_i2c_write_read  a write, a repeated START, a read (register reads)
 *
 * Both lines are open drain: the pins' OUTPUT bits stay 0 and a line is pulled
 * low by setting its OE bit (OE_SET) and released by clearing it (OE_CLR); the
 * pull-ups are on the board. The functions read the lines back through INPUT,
 * so both pins have their input enabled. SCL is released and then read until
 * it is high, which honours clock stretching up to a timeout.
 *
 * Bit timing comes from a tick counter the caller supplies (now() and its
 * rate): each SCL phase lasts at least half a period of the requested clock.
 * The functions busy-wait and may be interrupted: an interrupt only stretches
 * a phase, which I2C tolerates. They own the two pins while they run; nothing
 * else may drive them.
 *----------------------------------------------------------------------------*/
#ifndef APB_GPIO_I2C_H
#define APB_GPIO_I2C_H

#include <stddef.h>
#include <stdint.h>
#include "apb_gpio.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    APB_GPIO_I2C_OK        =  0,
    APB_GPIO_I2C_ERR_PARAM = -1,    /* null pointer, pin out of range, unusable clock rate        */
    APB_GPIO_I2C_ERR_NACK  = -2,    /* the target did not acknowledge its address or a data byte  */
    APB_GPIO_I2C_ERR_BUS   = -3     /* SCL held low past the timeout, or SDA stuck low            */
} apb_gpio_i2c_status_t;

typedef struct {                    /* bus handle, filled by apb_gpio_i2c_init() */
    apb_gpio_t *gpio;
    uint32_t    scl;                /* pin masks                                  */
    uint32_t    sda;
    uint32_t  (*now)(void);         /* free-running tick counter                  */
    uint32_t    half;               /* ticks per half SCL period                  */
    uint32_t    stretch;            /* ticks SCL may be held low by a target      */
} apb_gpio_i2c_t;

/* Bind the bus to pins scl_pin and sda_pin of an initialised apb_gpio, release
 * both lines and enable their inputs, then free the bus if SDA is held low
 * (apb_gpio_i2c_recover). now() returns a tick counter running at tick_hz that
 * wraps at 2^32; scl_hz is the SCL rate, at most tick_hz / 2. A target may
 * stretch SCL for up to 10 ms. */
apb_gpio_i2c_status_t apb_gpio_i2c_init(apb_gpio_i2c_t *bus, apb_gpio_t *gpio,
                                        unsigned scl_pin, unsigned sda_pin,
                                        uint32_t (*now)(void), uint32_t tick_hz,
                                        uint32_t scl_hz);

/* With SDA low, clock SCL up to nine times until SDA is released, then send a
 * STOP: a target interrupted in the middle of a read lets go once its byte
 * ends. APB_GPIO_I2C_ERR_BUS if SDA or SCL is still low after that. */
apb_gpio_i2c_status_t apb_gpio_i2c_recover(apb_gpio_i2c_t *bus);

/* START, the address with the write bit, STOP: APB_GPIO_I2C_OK if a target at
 * addr (7 bits) acknowledged, APB_GPIO_I2C_ERR_NACK if none did. */
apb_gpio_i2c_status_t apb_gpio_i2c_probe(apb_gpio_i2c_t *bus, uint8_t addr);

/* START, address + write, n bytes from data, STOP. A NACK ends the transfer
 * with a STOP and APB_GPIO_I2C_ERR_NACK. */
apb_gpio_i2c_status_t apb_gpio_i2c_write(apb_gpio_i2c_t *bus, uint8_t addr,
                                         const uint8_t *data, size_t n);

/* START, address + read, n bytes into data (each acknowledged but the last),
 * STOP. n is at least 1. */
apb_gpio_i2c_status_t apb_gpio_i2c_read(apb_gpio_i2c_t *bus, uint8_t addr,
                                        uint8_t *data, size_t n);

/* START, address + write, nw bytes from wr, repeated START, address + read,
 * nr bytes into rd, STOP: a register read is wr = the register number. nr is
 * at least 1; nw may be 0. */
apb_gpio_i2c_status_t apb_gpio_i2c_write_read(apb_gpio_i2c_t *bus, uint8_t addr,
                                              const uint8_t *wr, size_t nw,
                                              uint8_t *rd, size_t nr);

#ifdef __cplusplus
}
#endif

#endif /* APB_GPIO_I2C_H */
