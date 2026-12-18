/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_gpio_spi.c
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * SPI controller on four apb_gpio pins (see apb_gpio_spi.h).
 *----------------------------------------------------------------------------*/
#include "apb_gpio_spi.h"

apb_gpio_spi_status_t apb_gpio_spi_init(apb_gpio_spi_t *bus, apb_gpio_t *gpio,
                                        unsigned cs_pin, unsigned sck_pin,
                                        unsigned mosi_pin, unsigned miso_pin)
{
    if (!bus || !gpio || cs_pin >= gpio->pin_nr || sck_pin >= gpio->pin_nr ||
        mosi_pin >= gpio->pin_nr || miso_pin >= gpio->pin_nr ||
        cs_pin == sck_pin || cs_pin == mosi_pin || cs_pin == miso_pin ||
        sck_pin == mosi_pin || sck_pin == miso_pin || mosi_pin == miso_pin)
        return APB_GPIO_SPI_ERR_PARAM;

    bus->gpio = gpio;
    bus->cs   = 1u << cs_pin;
    bus->sck  = 1u << sck_pin;
    bus->mosi = 1u << mosi_pin;
    bus->miso = 1u << miso_pin;

    gpio->regs->OUT_SET = bus->cs;
    gpio->regs->OUT_CLR = bus->sck | bus->mosi;
    gpio->regs->OE_SET  = bus->cs | bus->sck | bus->mosi;
    gpio->regs->OE_CLR  = bus->miso;
    return apb_gpio_input_enable(gpio, bus->miso) == APB_GPIO_OK ? APB_GPIO_SPI_OK
                                                                 : APB_GPIO_SPI_ERR_PARAM;
}

void apb_gpio_spi_xfer(const apb_gpio_spi_t *bus, const uint8_t *tx, uint8_t *rx, size_t n)
{
    APB_GPIO_TypeDef *r    = bus->gpio->regs;
    const uint32_t    sck  = bus->sck;
    const uint32_t    mosi = bus->mosi;
    const uint32_t    miso = bus->miso;

    for (size_t i = 0u; i < n; i++) {
        uint32_t out = tx ? tx[i] : 0u;
        uint32_t in  = 0u;
        for (int b = 7; b >= 0; b--) {
            if ((out >> b) & 1u)
                r->OUT_SET = mosi;
            else
                r->OUT_CLR = mosi;
            r->OUT_SET = sck;
            in = (in << 1) | ((r->INPUT & miso) != 0u ? 1u : 0u);
            r->OUT_CLR = sck;
        }
        if (rx)
            rx[i] = (uint8_t) in;
    }
    r->OUT_CLR = mosi;
}
