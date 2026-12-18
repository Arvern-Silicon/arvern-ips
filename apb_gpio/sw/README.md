<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# GPIO driver library

*Bare-metal C driver for the aRVern GPIO: the register overlay, input and wake
enables, pin direction and output, single-store set / clear / toggle, per-pin edge
and level interrupt configuration, and three serial buses driven by software on its
pins: I2C, SPI and 1-Wire.*

The hardware is described in [doc/apb_gpio.md](https://arvern-silicon.com/docs/ips/apb_gpio/).

---

## Layout

```
sw/
├── include/
│   ├── apb_gpio_regs.h   register map: APB_GPIO_TypeDef overlay, APB_GPIO_<REG>_<FIELD>_Pos/_Msk
│   └── apb_gpio.h        the API; pin values and pending bits are inline
├── src/
│   └── apb_gpio.c        init, input / wake enables, direction, interrupt mode and enable
├── i2c/
│   ├── apb_gpio_i2c.h    I2C controller on two pins (open drain)
│   └── apb_gpio_i2c.c
├── spi/
│   ├── apb_gpio_spi.h    SPI controller on four pins (mode 0)
│   └── apb_gpio_spi.c
└── onewire/
    ├── apb_gpio_ow.h     1-Wire controller on one pin (open drain)
    └── apb_gpio_ow.c
```

| Layer | Files | Use it for |
|---|---|---|
| Registers | `apb_gpio_regs.h` | direct register access; the API is built on it |
| Driver | `apb_gpio.h`, `src/apb_gpio.c` | binding an instance, pins, interrupts |
| I2C | `i2c/apb_gpio_i2c.*` | sensors, clocks and memories on an I2C bus, 7-bit addresses, clock stretching |
| SPI | `spi/apb_gpio_spi.*` | an SPI device in mode 0 where no `apb_spi` is free |
| 1-Wire | `onewire/apb_gpio_ow.*` | 1-Wire devices at standard speed (DS18B20 and the like) |

---

## Using it

Add the source and the include directory to the application build:

```make
APB_GPIO_SW = <path>/arvern-ips/apb_gpio/sw
SRCS   += $(APB_GPIO_SW)/src/apb_gpio.c
CFLAGS += -I$(APB_GPIO_SW)/include \
          -ffunction-sections -fdata-sections -Wl,--gc-sections
```

The library is C11, needs no `malloc`, no libc beyond `<stdint.h>`, `<stdbool.h>` and
`<stddef.h>`, and builds for RV32E. With `--gc-sections` an application only pays for
the functions it calls.

```c
#include "apb_gpio.h"

#define LED     (1u << 0)
#define BUTTON  (1u << 4)

static apb_gpio_t gpio;

void board_init(void)                                    /* Machine mode */
{
    const apb_gpio_config_t cfg = { .base = 0x10042000u, .pin_nr = 8 };  /* e.g. */
    if (apb_gpio_init(&gpio, &cfg) != APB_GPIO_OK)               /* reads INFO and CFG */
        return;

    apb_gpio_set_dir(&gpio, LED, APB_GPIO_DIR_OUT);
    apb_gpio_input_enable(&gpio, BUTTON);                    /* sample the button */
    apb_gpio_irq_config(&gpio, 4, APB_GPIO_IRQ_FALL);            /* button press */
    apb_gpio_wake_enable(&gpio, BUTTON);                     /* a press restarts a stopped clock */
    apb_gpio_irq_enable(&gpio, BUTTON);
    /* ... route irq_o[4] (or irq_any_o) through the PLIC and enable it ... */
}

void apb_gpio_isr(void)
{
    uint32_t pend = apb_gpio_irq_status(&gpio);              /* pending and enabled */
    apb_gpio_irq_clear(&gpio, pend);                         /* before acting, before PLIC complete */
    if (pend & BUTTON)
        apb_gpio_toggle(&gpio, LED);
}
```

---

## Conventions

- **Device handle.** Every call takes the `apb_gpio_t` filled by `apb_gpio_init()`; the
  library keeps no global state, so several instances can coexist. The hardware
  reports its pins in `INFO` (bits 0 .. `GPIO_NR`-1 set) and `ALT_NR` in `CFG`, so the
  configuration is the base address plus an optional expected pin count and
  alternate-function count (`pin_nr`, `alt_nr`; 0 accepts what the hardware says, a
  different non-zero value is an error). `apb_gpio_init()` reads `INFO` and `CFG` and
  writes nothing.
- **Inputs are off after reset.** A pin is sampled, and raises interrupts or wake
  requests, only once `apb_gpio_input_enable()` has set its `IN_EN` bit. The pin's input
  stage then flushes for one to three `pclk_aon_i` cycles (`SYNC_EN`): `apb_gpio_read()`
  returns 0 for it and no event is reported until then, so the step from the held 0
  to the pin's level is never seen as an edge. `apb_gpio_input_disable()` stops the pin at
  once. `apb_gpio_wake_enable()` lets a change on an enabled pin raise `gpio_wake_o`, in
  the direction the pin's detection mode reports (any change with `APB_GPIO_IRQ_NONE`);
  set the mode first. A change that persists is reported in `IRQ_PEND`; a short event
  is reported only by a wake hold in the SoC, if the SoC has one (IP document, *Wake*).
- **Status codes.** `apb_gpio_init()`, `apb_gpio_input_enable()`, `apb_gpio_input_disable()`,
  `apb_gpio_wake_enable()`, `apb_gpio_wake_disable()`, `apb_gpio_set_dir()`, `apb_gpio_irq_config()`,
  `apb_gpio_irq_enable()`, `apb_gpio_irq_disable()`, `apb_gpio_alt_select()`, `apb_gpio_alt_release()`
  and `apb_gpio_set_access()` return `apb_gpio_status_t`: `APB_GPIO_OK`, `APB_GPIO_ERR_PARAM`
  for a null pointer (`apb_gpio_init()` and `apb_gpio_set_access()` only; the other functions
  do not check the handle), a null or misaligned base, a pin at or above the pin count, an unknown
  mode or privilege code, a function at or above `alt_nr`, or a pin or function count
  different from the expected one, and `APB_GPIO_ERR_ABSENT` when `INFO` does not hold
  a mask of pins 0 .. n-1 at the base or `CFG` does not hold version 1.
  Accessors return their value directly.
- **Privilege.** With the default `MDELEG_RST`, only Machine mode may access the window
  after reset (`APB_GPIO_MDELEG_RESET`), `apb_gpio_init()` included; a build may reset it
  open. `MDELEG` (`apb_gpio_set_access`, `apb_gpio_get_access`) is Machine mode only
  whatever the gates say; the gates then admit lower modes to every other register. An
  access below a gate is refused at every offset: with `error_resp` it gets PSLVERR,
  which `ahb_apb_bridge` turns into an AHB ERROR and an aRVern hart takes as a
  resumable data-bus NMI (not a load/store access fault); without it a write is
  dropped and a read returns 0. That NMI is taken in Machine mode only, so when an
  S-mode kernel gives the pins to U-mode tasks, Machine-mode firmware clears
  `error_resp`. The library does not read the privilege mode: calling a function from
  a mode the gates refuse is the caller's error, including Machine-mode code running
  with `mstatus.MPRV = 1` and `MPP` below Machine.
- **Atomic and read-modify-write updates.** `apb_gpio_set()`, `apb_gpio_clear()`,
  `apb_gpio_toggle()`, `apb_gpio_set_dir()`, `apb_gpio_irq_enable()` and
  `apb_gpio_irq_disable()` are one store to a set / clear / toggle alias, so the main
  program and an interrupt handler can work on different pins safely. `IN_EN`,
  `WAKE_EN`, the mode registers and the alternate-function registers have no such
  aliases: the functions that change them read-modify-write and are not atomic against
  a handler or another manager writing the same register.
- **Open drain.** Keep the pin's `OUTPUT` bit at 0 and switch its direction:
  `apb_gpio_set_dir(..., APB_GPIO_DIR_OUT)` pulls the line low,
  `APB_GPIO_DIR_IN` releases it to the external pull-up, and `apb_gpio_read()` returns
  the line (with the pin's input enabled). Pull-ups, drive strength and slew rate
  belong to the SoC's pad controller, not to this library.
- **Mode changes.** `apb_gpio_irq_config()` clears the pin's old mode bits, then its
  latched edge, then sets the new mode bits: an edge latched under the old mode is
  discarded and no edge of the new mode is lost. It leaves `IRQ_EN` alone; a level
  mode whose condition already holds on an enabled pin is pending at once.
- **Edges and levels.** An edge stays pending until `apb_gpio_irq_clear()`; a clear in the
  same cycle as a new edge leaves the bit set. A level is live: `apb_gpio_irq_clear()`
  does not clear it, removing its cause does (the pin, or the mode). A handler reads
  `apb_gpio_irq_status()` (`IRQ_STAT`, pending and enabled) and clears those bits:
  clearing all of `apb_gpio_irq_pending()` would also discard the edges of pins
  software polls.
- **Alternate functions.** `apb_gpio_alt_select()` releases the pins, sets their function
  number, then hands them over with one `ALT_EN` write, so a pin never passes through
  another function (it is under `OUTPUT`/`OE` for the few stores in between).
  `apb_gpio_alt_release()` returns pins to `OUTPUT`/`OE`, which kept their values. Which
  peripheral signal sits in which function slot is SoC wiring: keep it in the board
  support.
- **Hot paths are not wrapped.** `apb_gpio_write`, `apb_gpio_set`, `apb_gpio_clear`,
  `apb_gpio_toggle`, `apb_gpio_read`, `apb_gpio_read_output`, `apb_gpio_irq_pending`,
  `apb_gpio_irq_status` and `apb_gpio_irq_clear` are inline and compile to one load or store; masks are not
  checked (the hardware ignores bits above its pin count).
- **No CSR or PLIC code.** Interrupt routing, the PLIC and the core's enables belong to
  their own layers; this library only touches the IP's registers.
- **Bus layers.** The I2C, SPI and 1-Wire layers take an initialised `apb_gpio_t` and
  the pin numbers, and own those pins while they run. The open-drain lines (I2C, 1-Wire)
  keep their `OUTPUT` bit at 0 and switch `OE_SET` / `OE_CLR`; the pull-ups are on the
  board. Timing comes from a tick counter the caller supplies (`now()` and its rate, e.g.
  the low word of an ACLINT's `MTIME`): an I2C phase lasts at least half an SCL period
  and may be stretched by an interrupt; a 1-Wire time slot may not, so each runs
  between the caller's `irq_save()` / `irq_restore()` hooks (about 70 µs). SPI runs as
  fast as the stores allow, with no timer.

---

## API summary

| Area | Functions |
|---|---|
| Set-up | `apb_gpio_init` |
| Input and wake | `apb_gpio_input_enable`, `apb_gpio_input_disable`, `apb_gpio_wake_enable`, `apb_gpio_wake_disable` |
| Direction | `apb_gpio_set_dir` |
| Pin values | `apb_gpio_write`, `apb_gpio_set`, `apb_gpio_clear`, `apb_gpio_toggle`, `apb_gpio_read`, `apb_gpio_read_output` |
| Interrupts | `apb_gpio_irq_config`, `apb_gpio_irq_enable`, `apb_gpio_irq_disable`, `apb_gpio_irq_pending`, `apb_gpio_irq_status`, `apb_gpio_irq_clear` |
| Alternate functions | `apb_gpio_alt_select`, `apb_gpio_alt_release` |
| Privilege gates | `apb_gpio_set_access`, `apb_gpio_get_access` |
| I2C | `apb_gpio_i2c_init`, `apb_gpio_i2c_recover`, `apb_gpio_i2c_probe`, `apb_gpio_i2c_write`, `apb_gpio_i2c_read`, `apb_gpio_i2c_write_read` |
| SPI | `apb_gpio_spi_init`, `apb_gpio_spi_select`, `apb_gpio_spi_deselect`, `apb_gpio_spi_xfer` |
| 1-Wire | `apb_gpio_ow_init`, `apb_gpio_ow_reset`, `apb_gpio_ow_write`, `apb_gpio_ow_read`, `apb_gpio_ow_write_bit`, `apb_gpio_ow_read_bit`, `apb_gpio_ow_read_rom`, `apb_gpio_ow_select`, `apb_gpio_ow_crc8` |

`apb_gpio.h` and the bus layers' headers document each function; the
[IP document](https://arvern-silicon.com/docs/ips/apb_gpio/#register-map) has the register map and the
interrupt semantics.

---

## Verification

The library compiles warning-free (`-Wall -Wextra -Werror`) for `rv32ec_zicsr`/`ilp32e`
and `rv32imac_zicsr`/`ilp32`. The `_Static_assert`s of `apb_gpio_regs.h` check the
register offsets at compile time. The bus layers are exercised against device models
(PCF8523, BME688, MB85RS2MTA, DS18B20) by `tst_sensors` on the DE0-Nano-SoC in
[arvern-soc](https://github.com/Arvern-Silicon/arvern-soc).
