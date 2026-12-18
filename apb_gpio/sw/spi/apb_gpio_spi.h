/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_gpio_spi.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * An SPI controller (mode 0, MSB first, one chip select) on four apb_gpio
 * pins, driven by software.
 *
 *   apb_gpio_spi_init      binds the pins: CS_N high, SCK and MOSI low
 *   apb_gpio_spi_select    CS_N low
 *   apb_gpio_spi_deselect  CS_N high
 *   apb_gpio_spi_xfer      n bytes out and in, full duplex
 *
 * Each bit sets MOSI while SCK is low, raises SCK, reads MISO and lowers SCK:
 * the target latches MOSI on the rising edge and launches its next bit on the
 * falling one. The clock runs as fast as the stores and the load allow (a few
 * MHz on a 50 MHz APB); its phases are not even, and an interrupt only
 * stretches one, which SPI tolerates. MISO is read through INPUT: its input
 * synchroniser delays the line by a few clock cycles, much less than the SCK
 * low phase that precedes each read.
 *
 * The functions own the four pins while they run; select and deselect frame
 * a command made of several transfers.
 *----------------------------------------------------------------------------*/
#ifndef APB_GPIO_SPI_H
#define APB_GPIO_SPI_H

#include <stddef.h>
#include <stdint.h>
#include "apb_gpio.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    APB_GPIO_SPI_OK        =  0,
    APB_GPIO_SPI_ERR_PARAM = -1     /* null pointer, pin out of range or used twice */
} apb_gpio_spi_status_t;

typedef struct {                    /* bus handle, filled by apb_gpio_spi_init() */
    apb_gpio_t *gpio;
    uint32_t    cs;                 /* pin masks */
    uint32_t    sck;
    uint32_t    mosi;
    uint32_t    miso;
} apb_gpio_spi_t;

/* Bind the bus to four pins of an initialised apb_gpio: CS_N driven high, SCK
 * and MOSI driven low, MISO an input. */
apb_gpio_spi_status_t apb_gpio_spi_init(apb_gpio_spi_t *bus, apb_gpio_t *gpio,
                                        unsigned cs_pin, unsigned sck_pin,
                                        unsigned mosi_pin, unsigned miso_pin);

static inline void apb_gpio_spi_select(const apb_gpio_spi_t *bus)
{
    bus->gpio->regs->OUT_CLR = bus->cs;
}

static inline void apb_gpio_spi_deselect(const apb_gpio_spi_t *bus)
{
    bus->gpio->regs->OUT_SET = bus->cs;
}

/* Clock n bytes: tx[i] out (0x00 when tx is null), the received byte into
 * rx[i] (dropped when rx is null). SCK and MOSI end low; CS_N is untouched. */
void apb_gpio_spi_xfer(const apb_gpio_spi_t *bus, const uint8_t *tx, uint8_t *rx, size_t n);

#ifdef __cplusplus
}
#endif

#endif /* APB_GPIO_SPI_H */
