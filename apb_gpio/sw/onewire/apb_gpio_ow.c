/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_gpio_ow.c
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * 1-Wire controller on one apb_gpio pin (see apb_gpio_ow.h).
 *----------------------------------------------------------------------------*/
#include "apb_gpio_ow.h"

/* Maxim AN126, standard speed, in microseconds */
#define T_RESET_LOW     480u        /* H: reset pulse                         */
#define T_PRESENCE      70u         /* I: release to presence sample          */
#define T_RESET_REST    410u        /* J: presence sample to the end          */
#define T_W1_LOW        6u          /* A                                      */
#define T_W1_REST       64u         /* B                                      */
#define T_W0_LOW        60u         /* C                                      */
#define T_W0_REST       10u         /* D                                      */
#define T_R_LOW         3u          /* read slot: DQ low                      */
#define T_R_SAMPLE      9u          /* release to sample: 12 us from the start */
#define T_R_REST        55u         /* F                                      */
#define T_RISE          250u        /* DQ may take this long to rise after a reset */

static void wait_us(const apb_gpio_ow_t *bus, uint32_t us)
{
    uint32_t t0    = bus->now();
    uint32_t ticks = us * bus->us;
    while ((uint32_t) (bus->now() - t0) < ticks)
        ;
}

static inline void dq_low(const apb_gpio_ow_t *bus)     { bus->gpio->regs->OE_SET = bus->dq; }
static inline void dq_release(const apb_gpio_ow_t *bus) { bus->gpio->regs->OE_CLR = bus->dq; }
static inline bool dq_high(const apb_gpio_ow_t *bus)    { return (bus->gpio->regs->INPUT & bus->dq) != 0u; }

static inline uint32_t lock(const apb_gpio_ow_t *bus)
{
    return bus->irq_save ? bus->irq_save() : 0u;
}

static inline void unlock(const apb_gpio_ow_t *bus, uint32_t state)
{
    if (bus->irq_restore)
        bus->irq_restore(state);
}

apb_gpio_ow_status_t apb_gpio_ow_init(apb_gpio_ow_t *bus, apb_gpio_t *gpio, unsigned dq_pin,
                                      uint32_t (*now)(void), uint32_t tick_hz,
                                      uint32_t (*irq_save)(void), void (*irq_restore)(uint32_t))
{
    if (!bus || !gpio || !now || dq_pin >= gpio->pin_nr || tick_hz < 1000000u ||
        (irq_save == 0) != (irq_restore == 0))
        return APB_GPIO_OW_ERR_PARAM;

    bus->gpio        = gpio;
    bus->dq          = 1u << dq_pin;
    bus->now         = now;
    bus->us          = tick_hz / 1000000u;
    bus->irq_save    = irq_save;
    bus->irq_restore = irq_restore;

    dq_release(bus);
    gpio->regs->OUT_CLR = bus->dq;
    return apb_gpio_input_enable(gpio, bus->dq) == APB_GPIO_OK ? APB_GPIO_OW_OK
                                                               : APB_GPIO_OW_ERR_PARAM;
}

apb_gpio_ow_status_t apb_gpio_ow_reset(const apb_gpio_ow_t *bus)
{
    uint32_t t0, s;
    bool     presence;

    /* the line must be idle high first */
    t0 = bus->now();
    while (!dq_high(bus))
        if ((uint32_t) (bus->now() - t0) > T_RISE * bus->us)
            return APB_GPIO_OW_ERR_BUS;

    dq_low(bus);
    wait_us(bus, T_RESET_LOW);
    s = lock(bus);
    dq_release(bus);
    wait_us(bus, T_PRESENCE);
    presence = !dq_high(bus);
    unlock(bus, s);
    wait_us(bus, T_RESET_REST);
    if (!dq_high(bus))
        return APB_GPIO_OW_ERR_BUS;
    return presence ? APB_GPIO_OW_OK : APB_GPIO_OW_ERR_NODEV;
}

void apb_gpio_ow_write_bit(const apb_gpio_ow_t *bus, bool bit)
{
    uint32_t s = lock(bus);

    dq_low(bus);
    wait_us(bus, bit ? T_W1_LOW : T_W0_LOW);
    dq_release(bus);
    unlock(bus, s);
    wait_us(bus, bit ? T_W1_REST : T_W0_REST);
}

bool apb_gpio_ow_read_bit(const apb_gpio_ow_t *bus)
{
    uint32_t s = lock(bus);
    bool     bit;

    dq_low(bus);
    wait_us(bus, T_R_LOW);
    dq_release(bus);
    wait_us(bus, T_R_SAMPLE);
    bit = dq_high(bus);
    unlock(bus, s);
    wait_us(bus, T_R_REST);
    return bit;
}

void apb_gpio_ow_write(const apb_gpio_ow_t *bus, const uint8_t *data, size_t n)
{
    for (size_t i = 0u; i < n; i++)
        for (unsigned b = 0u; b < 8u; b++)
            apb_gpio_ow_write_bit(bus, ((data[i] >> b) & 1u) != 0u);
}

void apb_gpio_ow_read(const apb_gpio_ow_t *bus, uint8_t *data, size_t n)
{
    for (size_t i = 0u; i < n; i++) {
        uint8_t v = 0u;
        for (unsigned b = 0u; b < 8u; b++)
            if (apb_gpio_ow_read_bit(bus))
                v = (uint8_t) (v | (1u << b));
        data[i] = v;
    }
}

uint8_t apb_gpio_ow_crc8(const uint8_t *data, size_t n)
{
    uint8_t crc = 0u;

    for (size_t i = 0u; i < n; i++) {
        uint8_t v = data[i];
        for (unsigned b = 0u; b < 8u; b++) {
            uint8_t mix = (uint8_t) ((crc ^ v) & 1u);
            crc = (uint8_t) (crc >> 1);
            if (mix)
                crc ^= 0x8Cu;
            v = (uint8_t) (v >> 1);
        }
    }
    return crc;
}

apb_gpio_ow_status_t apb_gpio_ow_read_rom(const apb_gpio_ow_t *bus, uint8_t rom[8])
{
    static const uint8_t cmd = APB_GPIO_OW_READ_ROM;
    apb_gpio_ow_status_t st;
    uint8_t              any = 0u;

    if (!bus || !rom)
        return APB_GPIO_OW_ERR_PARAM;
    st = apb_gpio_ow_reset(bus);
    if (st != APB_GPIO_OW_OK)
        return st;
    apb_gpio_ow_write(bus, &cmd, 1u);
    apb_gpio_ow_read(bus, rom, 8u);
    for (unsigned i = 0u; i < 8u; i++)
        any |= rom[i];
    return (any != 0u && apb_gpio_ow_crc8(rom, 8u) == 0u) ? APB_GPIO_OW_OK : APB_GPIO_OW_ERR_CRC;
}

apb_gpio_ow_status_t apb_gpio_ow_select(const apb_gpio_ow_t *bus, const uint8_t rom[8])
{
    uint8_t              cmd = rom ? APB_GPIO_OW_MATCH_ROM : APB_GPIO_OW_SKIP_ROM;
    apb_gpio_ow_status_t st;

    if (!bus)
        return APB_GPIO_OW_ERR_PARAM;
    st = apb_gpio_ow_reset(bus);
    if (st != APB_GPIO_OW_OK)
        return st;
    apb_gpio_ow_write(bus, &cmd, 1u);
    if (rom)
        apb_gpio_ow_write(bus, rom, 8u);
    return APB_GPIO_OW_OK;
}
