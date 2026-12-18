/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_spi_touch.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * A 4-wire resistive touch-screen ADC of the AD7843 / ADS7843 / XPT2046 family
 * on an apb_spi chip select, written only with apb_spi entries.
 *
 *   apb_spi_touch_init      binds the chip select and the SCK rate, and runs
 *                           one conversion that enables the pen interrupt
 *   apb_spi_touch_convert   one conversion of a control byte, 12-bit result
 *   apb_spi_touch_read      X and Y, several conversions each, median-filtered
 *
 * A conversion is one 24-bit frame in mode 0 with the received frame
 * captured: the control byte on DIN (S A2 A1 A0 MODE SER/DFR PD1 PD0, latched
 * on rising DCLK edges), a busy clock, the 12 result bits MSB first on DOUT
 * (launched on falling edges) and three zeros (AD7843 data sheet, "24 DCLK
 * cycles": "nine leading zeros, twelve bits of data, and three trailing
 * zeros"). The device takes DCLK up to 2 MHz; a slower clock gives the panel
 * more time to settle during the three acquisition clocks.
 *
 * Positions are measured ratiometric (SER/DFR = 0) with PD1/PD0 = 00: the
 * device powers down between conversions with the pen interrupt enabled, so
 * PENIRQ_N reports a touch again once a conversion ends. PENIRQ_N is not part
 * of the SPI link: the board reads it (a GPIO) to decide when to sample and
 * whether the pen was still down after a sample. The device disables it
 * during each conversion and drives it again a few microseconds after (tPEN),
 * so the board waits that long before reading it. The family members without
 * a pressure measurement (AD7843, ADS7843) have no other way to tell a lifted
 * pen from a touch at the panel's edge.
 *
 * The functions own the apb_spi instance while they run (mode, rate, select
 * timing) and wait until the frames are received.
 *----------------------------------------------------------------------------*/
#ifndef APB_SPI_TOUCH_H
#define APB_SPI_TOUCH_H

#include <stdbool.h>
#include <stdint.h>
#include "apb_spi.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    APB_SPI_TOUCH_OK        =  0,
    APB_SPI_TOUCH_ERR_PARAM = -1,   /* null pointer, unusable rate, sample count 0 or too large */
    APB_SPI_TOUCH_ERR_SPI   = -2    /* the apb_spi refused the frame                           */
} apb_spi_touch_status_t;

/* Control byte fields */
#define APB_SPI_TOUCH_START     0x80u           /* S                                  */
#define APB_SPI_TOUCH_CH_Y      (1u << 4)       /* A2-A0 = 001: Y position (X+ input) */
#define APB_SPI_TOUCH_CH_IN3    (2u << 4)       /* A2-A0 = 010: auxiliary input 3     */
#define APB_SPI_TOUCH_CH_X      (5u << 4)       /* A2-A0 = 101: X position (Y+ input) */
#define APB_SPI_TOUCH_CH_IN4    (6u << 4)       /* A2-A0 = 110: auxiliary input 4     */
#define APB_SPI_TOUCH_MODE_8BIT 0x08u           /* MODE: 8-bit conversion             */
#define APB_SPI_TOUCH_SER       0x04u           /* SER/DFR: single-ended reference    */
#define APB_SPI_TOUCH_PD_PEN    0x00u           /* PD1/PD0 = 00: power down, PENIRQ on */
#define APB_SPI_TOUCH_PD_ON_PEN 0x02u           /* PD1/PD0 = 10: powered, PENIRQ on   */
#define APB_SPI_TOUCH_PD_ON     0x03u           /* PD1/PD0 = 11: powered, PENIRQ off  */

#define APB_SPI_TOUCH_SAMPLES_MAX 16u

typedef struct {
    apb_spi_t *spi;
    uint8_t    cs;                  /* chip select of the ADC                 */
    uint16_t   half;                /* SCK half-period in pclk cycles (CLKDIV) */
    uint8_t    rx_dly;              /* receive delay (doc "Receive timing")   */
} apb_spi_touch_t;

/* Bind the ADC on select cs: pclk_hz is the IP's clock, sck_hz the DCLK wanted
 * (at most 2 MHz), rx_dly the receive delay for the board. Runs one X
 * conversion with PD1/PD0 = 00, which leaves the pen interrupt enabled. */
apb_spi_touch_status_t apb_spi_touch_init(apb_spi_touch_t *t, apb_spi_t *spi, uint8_t cs,
                                          uint32_t pclk_hz, uint32_t sck_hz, uint8_t rx_dly);

/* One conversion of the control byte ctrl (APB_SPI_TOUCH_START is added);
 * the result is right-aligned: 12 bits, or 8 with APB_SPI_TOUCH_MODE_8BIT */
apb_spi_touch_status_t apb_spi_touch_convert(apb_spi_touch_t *t, uint8_t ctrl, uint16_t *value);

/* X and Y, `samples` conversions each (1 to APB_SPI_TOUCH_SAMPLES_MAX), the
 * mean of the middle half after sorting; ratiometric, PD1/PD0 = 00 */
apb_spi_touch_status_t apb_spi_touch_read(apb_spi_touch_t *t, uint32_t samples, uint16_t *x, uint16_t *y);

#ifdef __cplusplus
}
#endif

#endif /* APB_SPI_TOUCH_H */
