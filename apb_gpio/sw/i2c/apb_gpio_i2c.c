/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_gpio_i2c.c
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * I2C controller on two apb_gpio pins (see apb_gpio_i2c.h).
 *
 * Every bit: SDA changes while SCL is low, then SCL is released for half a
 * period (longer if a target stretches it), SDA is sampled at the end of the
 * high phase, and SCL is pulled low again for half a period.
 *----------------------------------------------------------------------------*/
#include <stdbool.h>
#include "apb_gpio_i2c.h"

#define STRETCH_US  10000u

static void wait_ticks(const apb_gpio_i2c_t *bus, uint32_t ticks)
{
    uint32_t t0 = bus->now();
    while ((uint32_t) (bus->now() - t0) < ticks)
        ;
}

static inline void low(const apb_gpio_i2c_t *bus, uint32_t pin)     { bus->gpio->regs->OE_SET = pin; }
static inline void release(const apb_gpio_i2c_t *bus, uint32_t pin) { bus->gpio->regs->OE_CLR = pin; }
static inline bool high(const apb_gpio_i2c_t *bus, uint32_t pin)    { return (bus->gpio->regs->INPUT & pin) != 0u; }

/* Release SCL, wait until it is high (a target may stretch it), hold it high
 * for half a period */
static bool scl_high(const apb_gpio_i2c_t *bus)
{
    uint32_t t0;

    release(bus, bus->scl);
    t0 = bus->now();
    while (!high(bus, bus->scl))
        if ((uint32_t) (bus->now() - t0) > bus->stretch)
            return false;
    wait_ticks(bus, bus->half);
    return true;
}

static void scl_low(const apb_gpio_i2c_t *bus)
{
    low(bus, bus->scl);
    wait_ticks(bus, bus->half);
}

/* SDA falls while SCL is high. Entered with SCL high (bus idle) or low (a
 * repeated START: SDA is released first, then SCL). */
static bool start(const apb_gpio_i2c_t *bus)
{
    release(bus, bus->sda);
    if (!scl_high(bus))
        return false;
    if (!high(bus, bus->sda))
        return false;
    low(bus, bus->sda);
    wait_ticks(bus, bus->half);
    scl_low(bus);
    return true;
}

/* SDA rises while SCL is high; the bus is then idle */
static bool stop(const apb_gpio_i2c_t *bus)
{
    low(bus, bus->sda);
    wait_ticks(bus, bus->half);
    if (!scl_high(bus))
        return false;
    release(bus, bus->sda);
    wait_ticks(bus, bus->half);
    return high(bus, bus->sda);
}

static bool bit_io(const apb_gpio_i2c_t *bus, bool out, bool *in)
{
    if (out)
        release(bus, bus->sda);
    else
        low(bus, bus->sda);
    wait_ticks(bus, bus->half);
    if (!scl_high(bus))
        return false;
    *in = high(bus, bus->sda);
    low(bus, bus->scl);
    return true;
}

/* Send a byte; *ack is true if the target pulled SDA low in the 9th clock */
static bool byte_out(const apb_gpio_i2c_t *bus, uint8_t b, bool *ack)
{
    bool in;

    for (int i = 7; i >= 0; i--)
        if (!bit_io(bus, ((b >> i) & 1u) != 0u, &in))
            return false;
    if (!bit_io(bus, true, &in))
        return false;
    *ack = !in;
    return true;
}

/* Receive a byte; ack it unless it is the last */
static bool byte_in(const apb_gpio_i2c_t *bus, uint8_t *b, bool ack)
{
    bool    in;
    uint8_t v = 0u;

    for (int i = 0; i < 8; i++) {
        if (!bit_io(bus, true, &in))
            return false;
        v = (uint8_t) ((v << 1) | (in ? 1u : 0u));
    }
    *b = v;
    return bit_io(bus, !ack, &in);
}

/* START or repeated START, then the address byte */
static apb_gpio_i2c_status_t address(const apb_gpio_i2c_t *bus, uint8_t addr, bool rd)
{
    bool ack;

    if (!start(bus) || !byte_out(bus, (uint8_t) ((addr << 1) | (rd ? 1u : 0u)), &ack))
        return APB_GPIO_I2C_ERR_BUS;
    return ack ? APB_GPIO_I2C_OK : APB_GPIO_I2C_ERR_NACK;
}

/* End a transfer with a STOP; a STOP that fails turns any result into a bus error */
static apb_gpio_i2c_status_t finish(const apb_gpio_i2c_t *bus, apb_gpio_i2c_status_t st)
{
    if (!stop(bus))
        return APB_GPIO_I2C_ERR_BUS;
    return st;
}

static apb_gpio_i2c_status_t send(const apb_gpio_i2c_t *bus, const uint8_t *data, size_t n)
{
    bool ack;

    for (size_t i = 0u; i < n; i++) {
        if (!byte_out(bus, data[i], &ack))
            return APB_GPIO_I2C_ERR_BUS;
        if (!ack)
            return APB_GPIO_I2C_ERR_NACK;
    }
    return APB_GPIO_I2C_OK;
}

static apb_gpio_i2c_status_t receive(const apb_gpio_i2c_t *bus, uint8_t *data, size_t n)
{
    for (size_t i = 0u; i < n; i++)
        if (!byte_in(bus, &data[i], i + 1u < n))
            return APB_GPIO_I2C_ERR_BUS;
    return APB_GPIO_I2C_OK;
}

apb_gpio_i2c_status_t apb_gpio_i2c_init(apb_gpio_i2c_t *bus, apb_gpio_t *gpio,
                                        unsigned scl_pin, unsigned sda_pin,
                                        uint32_t (*now)(void), uint32_t tick_hz,
                                        uint32_t scl_hz)
{
    if (!bus || !gpio || !now || scl_pin >= gpio->pin_nr || sda_pin >= gpio->pin_nr ||
        scl_pin == sda_pin || scl_hz == 0u || tick_hz / 2u < scl_hz)
        return APB_GPIO_I2C_ERR_PARAM;

    bus->gpio    = gpio;
    bus->scl     = 1u << scl_pin;
    bus->sda     = 1u << sda_pin;
    bus->now     = now;
    bus->half    = (tick_hz + 2u * scl_hz - 1u) / (2u * scl_hz);
    bus->stretch = (uint32_t) ((uint64_t) tick_hz * STRETCH_US / 1000000u);

    release(bus, bus->scl | bus->sda);
    gpio->regs->OUT_CLR = bus->scl | bus->sda;
    if (apb_gpio_input_enable(gpio, bus->scl | bus->sda) != APB_GPIO_OK)
        return APB_GPIO_I2C_ERR_PARAM;
    wait_ticks(bus, bus->half);
    return high(bus, bus->sda) && high(bus, bus->scl) ? APB_GPIO_I2C_OK : apb_gpio_i2c_recover(bus);
}

apb_gpio_i2c_status_t apb_gpio_i2c_recover(apb_gpio_i2c_t *bus)
{
    if (!bus)
        return APB_GPIO_I2C_ERR_PARAM;
    release(bus, bus->sda);
    for (unsigned i = 0u; i < 9u && !high(bus, bus->sda); i++) {
        scl_low(bus);
        if (!scl_high(bus))
            return APB_GPIO_I2C_ERR_BUS;
    }
    if (!high(bus, bus->sda))
        return APB_GPIO_I2C_ERR_BUS;
    scl_low(bus);
    return stop(bus) ? APB_GPIO_I2C_OK : APB_GPIO_I2C_ERR_BUS;
}

apb_gpio_i2c_status_t apb_gpio_i2c_probe(apb_gpio_i2c_t *bus, uint8_t addr)
{
    if (!bus || addr > 0x7Fu)
        return APB_GPIO_I2C_ERR_PARAM;
    return finish(bus, address(bus, addr, false));
}

apb_gpio_i2c_status_t apb_gpio_i2c_write(apb_gpio_i2c_t *bus, uint8_t addr,
                                         const uint8_t *data, size_t n)
{
    apb_gpio_i2c_status_t st;

    if (!bus || addr > 0x7Fu || (n != 0u && !data))
        return APB_GPIO_I2C_ERR_PARAM;
    st = address(bus, addr, false);
    if (st == APB_GPIO_I2C_OK)
        st = send(bus, data, n);
    return finish(bus, st);
}

apb_gpio_i2c_status_t apb_gpio_i2c_read(apb_gpio_i2c_t *bus, uint8_t addr,
                                        uint8_t *data, size_t n)
{
    apb_gpio_i2c_status_t st;

    if (!bus || addr > 0x7Fu || n == 0u || !data)
        return APB_GPIO_I2C_ERR_PARAM;
    st = address(bus, addr, true);
    if (st == APB_GPIO_I2C_OK)
        st = receive(bus, data, n);
    return finish(bus, st);
}

apb_gpio_i2c_status_t apb_gpio_i2c_write_read(apb_gpio_i2c_t *bus, uint8_t addr,
                                              const uint8_t *wr, size_t nw,
                                              uint8_t *rd, size_t nr)
{
    apb_gpio_i2c_status_t st;

    if (!bus || addr > 0x7Fu || (nw != 0u && !wr) || nr == 0u || !rd)
        return APB_GPIO_I2C_ERR_PARAM;
    st = address(bus, addr, false);
    if (st == APB_GPIO_I2C_OK)
        st = send(bus, wr, nw);
    if (st == APB_GPIO_I2C_OK)
        st = address(bus, addr, true);
    if (st == APB_GPIO_I2C_OK)
        st = receive(bus, rd, nr);
    return finish(bus, st);
}
