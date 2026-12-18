/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_spi_touch.c
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * Touch-screen ADC (AD7843 / ADS7843 / XPT2046) on apb_spi: see apb_spi_touch.h.
 *----------------------------------------------------------------------------*/
#include "apb_spi_touch.h"

#define FRAME_BITS 24u              /* control byte, busy clock, 12 bits, 3 zeros */

/* The session's mode, rate and select timing: the instance may serve other
 * devices between calls */
static apb_spi_touch_status_t setup(apb_spi_touch_t *t)
{
    apb_spi_set_mode(t->spi, APB_SPI_MODE_0 | APB_SPI_IDLE_LOW);
    if (apb_spi_set_clkdiv(t->spi, t->half, t->rx_dly) != APB_SPI_OK ||
        apb_spi_set_cs(t->spi, 0u, 1u, 1u, 1u) != APB_SPI_OK)
        return APB_SPI_TOUCH_ERR_PARAM;
    apb_spi_enable(t->spi);
    return APB_SPI_TOUCH_OK;
}

static apb_spi_touch_status_t convert(apb_spi_touch_t *t, uint8_t ctrl, uint16_t *value)
{
    uint32_t w = 0u;
    const apb_spi_entry_t e = {
        APB_SPI_XFER(APB_SPI_KIND_TX, FRAME_BITS, 1u, APB_SPI_CAPT, t->cs),
        (uint32_t) (ctrl | APB_SPI_TOUCH_START) << (FRAME_BITS - 8u), &w
    };
    if (apb_spi_run(t->spi, &e, 1u) != APB_SPI_OK)
        return APB_SPI_TOUCH_ERR_SPI;
    /* the MSB leaves on the 9th falling edge: frame bit 14 */
    *value = (ctrl & APB_SPI_TOUCH_MODE_8BIT) ? (uint16_t) ((w >> 7) & 0xFFu)
                                              : (uint16_t) ((w >> 3) & 0xFFFu);
    return APB_SPI_TOUCH_OK;
}

apb_spi_touch_status_t apb_spi_touch_init(apb_spi_touch_t *t, apb_spi_t *spi, uint8_t cs,
                                          uint32_t pclk_hz, uint32_t sck_hz, uint8_t rx_dly)
{
    uint16_t v;

    if (!t || !spi || spi->rx_depth == 0u || cs >= spi->cs_nr || pclk_hz == 0u ||
        sck_hz == 0u || sck_hz > 2000000u)
        return APB_SPI_TOUCH_ERR_PARAM;
    /* HALF = ceil(pclk / (2 * sck)) */
    uint32_t half = (pclk_hz + 2u * sck_hz - 1u) / (2u * sck_hz);
    if (half < 1u || half > APB_SPI_HALF_MAX)
        return APB_SPI_TOUCH_ERR_PARAM;
    t->spi    = spi;
    t->cs     = cs;
    t->half   = (uint16_t) half;
    t->rx_dly = rx_dly;

    apb_spi_touch_status_t st = setup(t);
    if (st != APB_SPI_TOUCH_OK)
        return st;
    return convert(t, APB_SPI_TOUCH_CH_X | APB_SPI_TOUCH_PD_PEN, &v);
}

apb_spi_touch_status_t apb_spi_touch_convert(apb_spi_touch_t *t, uint8_t ctrl, uint16_t *value)
{
    if (!t || !t->spi || !value)
        return APB_SPI_TOUCH_ERR_PARAM;
    apb_spi_touch_status_t st = setup(t);
    return (st != APB_SPI_TOUCH_OK) ? st : convert(t, ctrl, value);
}

/* Mean of the middle half of n sorted values (all of them below 4) */
static uint16_t middle_mean(uint16_t *v, uint32_t n)
{
    for (uint32_t i = 1u; i < n; i++) {
        uint16_t k = v[i];
        uint32_t j = i;
        while (j > 0u && v[j - 1u] > k) {
            v[j] = v[j - 1u];
            j--;
        }
        v[j] = k;
    }
    uint32_t lo = (n < 4u) ? 0u : n / 4u;
    uint32_t hi = n - lo;
    uint32_t sum = 0u;
    for (uint32_t i = lo; i < hi; i++)
        sum += v[i];
    return (uint16_t) ((sum + (hi - lo) / 2u) / (hi - lo));
}

apb_spi_touch_status_t apb_spi_touch_read(apb_spi_touch_t *t, uint32_t samples, uint16_t *x, uint16_t *y)
{
    uint16_t vx[APB_SPI_TOUCH_SAMPLES_MAX], vy[APB_SPI_TOUCH_SAMPLES_MAX];

    if (!t || !t->spi || !x || !y || samples == 0u || samples > APB_SPI_TOUCH_SAMPLES_MAX)
        return APB_SPI_TOUCH_ERR_PARAM;
    apb_spi_touch_status_t st = setup(t);
    if (st != APB_SPI_TOUCH_OK)
        return st;
    for (uint32_t i = 0u; i < samples; i++) {
        if ((st = convert(t, APB_SPI_TOUCH_CH_X | APB_SPI_TOUCH_PD_PEN, &vx[i])) != APB_SPI_TOUCH_OK ||
            (st = convert(t, APB_SPI_TOUCH_CH_Y | APB_SPI_TOUCH_PD_PEN, &vy[i])) != APB_SPI_TOUCH_OK)
            return st;
    }
    *x = middle_mean(vx, samples);
    *y = middle_mean(vy, samples);
    return APB_SPI_TOUCH_OK;
}
