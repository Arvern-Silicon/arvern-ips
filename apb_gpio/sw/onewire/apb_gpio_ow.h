/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_gpio_ow.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * A 1-Wire controller (standard speed, externally powered devices) on one
 * apb_gpio pin, driven by software.
 *
 *   apb_gpio_ow_init        binds the pin, the tick counter and the
 *                           interrupt mask hooks
 *   apb_gpio_ow_reset       reset pulse; did a device answer with a presence
 *   apb_gpio_ow_write / _read            bytes, LSB first
 *   apb_gpio_ow_write_bit / _read_bit    single time slots (conversion polls)
 *   apb_gpio_ow_read_rom    reset + READ ROM: the 64-bit ROM of the only device
 *   apb_gpio_ow_select      reset + SKIP ROM (no ROM) or MATCH ROM
 *   apb_gpio_ow_crc8        the Maxim CRC8 (x^8 + x^5 + x^4 + 1)
 *
 * DQ is open drain: the pin's OUTPUT bit stays 0, OE_SET pulls the line low
 * and OE_CLR releases it to the board's pull-up; INPUT reads it back.
 *
 * Time slots (Maxim AN126, standard speed): a reset pulse of 480 us and the
 * presence sampled 70 us after it; a write-1 slot holds DQ low 6 us, a
 * write-0 slot 60 us, each slot 70 us long; a read slot holds DQ low 3 us and
 * samples it 12 us after the start, within the 15 us the device's 0 lasts.
 * Timing comes from a tick counter the caller supplies (now() and its rate,
 * at least 1 MHz). A slot must not be stretched by an interrupt, so each one
 * runs between the caller's irq_save() and irq_restore() hooks (null: no
 * masking): interrupts wait at most one slot, about 70 us. The reset pulse
 * itself runs with interrupts on: a longer pulse is still a reset.
 *----------------------------------------------------------------------------*/
#ifndef APB_GPIO_OW_H
#define APB_GPIO_OW_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "apb_gpio.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    APB_GPIO_OW_OK        =  0,
    APB_GPIO_OW_ERR_PARAM = -1,     /* null pointer, pin out of range, tick rate below 1 MHz */
    APB_GPIO_OW_ERR_NODEV = -2,     /* no presence pulse after a reset                       */
    APB_GPIO_OW_ERR_BUS   = -3,     /* DQ held low                                           */
    APB_GPIO_OW_ERR_CRC   = -4      /* a received block failed its CRC8                      */
} apb_gpio_ow_status_t;

/* ROM commands */
#define APB_GPIO_OW_READ_ROM    0x33u
#define APB_GPIO_OW_MATCH_ROM   0x55u
#define APB_GPIO_OW_SKIP_ROM    0xCCu

typedef struct {                    /* bus handle, filled by apb_gpio_ow_init() */
    apb_gpio_t *gpio;
    uint32_t    dq;                 /* pin mask                                */
    uint32_t  (*now)(void);         /* free-running tick counter               */
    uint32_t    us;                 /* ticks per microsecond                   */
    uint32_t  (*irq_save)(void);    /* mask interrupts, return the old state   */
    void      (*irq_restore)(uint32_t);
} apb_gpio_ow_t;

/* Bind the bus to pin dq_pin of an initialised apb_gpio, release DQ and enable
 * its input. now() returns a tick counter running at tick_hz (>= 1 MHz) that
 * wraps at 2^32. irq_save / irq_restore may both be null. */
apb_gpio_ow_status_t apb_gpio_ow_init(apb_gpio_ow_t *bus, apb_gpio_t *gpio, unsigned dq_pin,
                                      uint32_t (*now)(void), uint32_t tick_hz,
                                      uint32_t (*irq_save)(void), void (*irq_restore)(uint32_t));

/* Reset pulse and presence detect: APB_GPIO_OW_OK if a device answered,
 * APB_GPIO_OW_ERR_NODEV if none did, APB_GPIO_OW_ERR_BUS if DQ never rose.
 * Takes about 960 us. */
apb_gpio_ow_status_t apb_gpio_ow_reset(const apb_gpio_ow_t *bus);

void apb_gpio_ow_write_bit(const apb_gpio_ow_t *bus, bool bit);
bool apb_gpio_ow_read_bit(const apb_gpio_ow_t *bus);
void apb_gpio_ow_write(const apb_gpio_ow_t *bus, const uint8_t *data, size_t n);
void apb_gpio_ow_read(const apb_gpio_ow_t *bus, uint8_t *data, size_t n);

/* Reset, READ ROM and the 8 ROM bytes (family code first) into rom; only
 * valid with a single device on the bus. APB_GPIO_OW_ERR_CRC if the CRC byte
 * does not match or the ROM reads all zeros (DQ stuck low after the presence). */
apb_gpio_ow_status_t apb_gpio_ow_read_rom(const apb_gpio_ow_t *bus, uint8_t rom[8]);

/* Reset, then SKIP ROM (rom null: the only device) or MATCH ROM and the 8 ROM
 * bytes; a function command follows */
apb_gpio_ow_status_t apb_gpio_ow_select(const apb_gpio_ow_t *bus, const uint8_t rom[8]);

/* Maxim CRC8 of n bytes: 0 over a block that ends with its own CRC */
uint8_t apb_gpio_ow_crc8(const uint8_t *data, size_t n);

#ifdef __cplusplus
}
#endif

#endif /* APB_GPIO_OW_H */
