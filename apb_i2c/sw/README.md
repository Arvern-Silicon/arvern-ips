<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# APB I2C driver library

*Bare-metal C driver for the APB I2C controller: the register overlay, the bus timing
from the clock and the wanted rate, and blocking transfers with the call shapes of the
bit-banged I2C layer of `apb_gpio`.*

The hardware is described in [doc/apb_i2c.md](https://arvern-silicon.com/docs/ips/apb_i2c/).

---

## Layout

```
sw/
├── include/
│   ├── apb_i2c_regs.h      register map: APB_I2C_TypeDef overlay, APB_I2C_<REG>_<FIELD>_Pos/_Msk
│   └── apb_i2c.h           the API, with the inline interrupt helpers
└── src/
    └── apb_i2c.c           init, rate, recover, probe, write, read, write_read
```

| Layer | Files | Use it for |
|---|---|---|
| Registers | `apb_i2c_regs.h` | direct register access: entries pushed by an interrupt handler, a debugger session |
| Driver | `apb_i2c.h`, `src/apb_i2c.c` | binding an instance, the bus timing, blocking transfers |

---

## Using it

Add the source and the include directory to the application build:

```make
APB_I2C_SW = <path>/arvern-ips/apb_i2c/sw
SRCS     += $(APB_I2C_SW)/src/apb_i2c.c
CFLAGS   += -I$(APB_I2C_SW)/include -ffunction-sections -fdata-sections -Wl,--gc-sections
```

```c
apb_i2c_t i2c;
const apb_i2c_config_t cfg = { .base = 0x10046000u };
uint8_t reg = 0xD0, id;

apb_i2c_init(&i2c, &cfg);
apb_i2c_set_rate(&i2c, 50000000u, 400000u, 300u);   /* pclk, SCL rate, rise time (ns) */
if (apb_i2c_write_read(&i2c, 0x76, &reg, 1, &id, 1) == APB_I2C_OK) {
    /* id holds register 0xD0 of the target at 0x76 */
}
```

The library is C11, needs no `malloc`, no libc beyond `<stdint.h>` and `<stddef.h>`, and
builds for RV32E. With `--gc-sections` an application only pays for the functions it
calls.

---

## Conventions

- Every function returns an `apb_i2c_status_t`: `APB_I2C_OK` (0) or a negative code.
  `OK`, `ERR_PARAM`, `ERR_NACK` and `ERR_BUS` have the values of the bit-banged layer's
  codes, so a device driver can take either back end behind the same two calls.
- Addresses are 7-bit, without the R/W bit.
- The transfers block: they push the entries as the command FIFO has room, move the
  received bytes to the caller's buffer as they arrive, and wait for the STOP. Each poll
  of the controller counts against `dev->poll` (1 000 000 by default); a spent budget
  aborts the transfer, waits for `STATUS.IDLE` and returns `APB_I2C_ERR_TIMEOUT`.
- Each call first ends whatever an earlier one left behind (an abort, a flush), so a
  transfer always starts on an idle controller.
- The timing comes from `apb_i2c_set_rate`: Standard-mode up to 100 kHz, Fast-mode up to
  400 kHz, Fast-mode Plus up to 1 MHz, each within its UM10204 minimums with a margin of
  the given rise time; a 50 ns spike filter, a 300 ns data hold and a 10 ms timeout.

---

## API

| Function | Does |
|---|---|
| `apb_i2c_init(dev, cfg)` | binds the instance (`ERR_ABSENT` unless `INFO` reads version 1), disables it, ends any transaction left over, empties both FIFOs |
| `apb_i2c_set_rate(dev, pclk_hz, scl_hz, rise_ns)` | programs `TIMING0`, `TIMING1` and `TIMEOUT` and enables the controller; with a clock too slow for the rate, the minimums win and the bus runs slower |
| `apb_i2c_recover(dev)` | `RECOVER`: clocks SCL until a target releases SDA, then a STOP; `ERR_BUS` if SDA stays low |
| `apb_i2c_probe(dev, addr)` | START, address + write, STOP: `OK` if a target acknowledged, `ERR_NACK` if none did |
| `apb_i2c_write(dev, addr, data, n)` | one write transfer (`n` = 0 is a probe) |
| `apb_i2c_read(dev, addr, data, n)` | one read transfer, `n` ≥ 1, the last byte answered with NACK |
| `apb_i2c_write_read(dev, addr, wr, nw, rd, nr)` | write, repeated START, read: a register read is `wr` = the register number |
| `apb_i2c_irq_enable/disable/pending/clear` | `IRQ_EN_SET` / `IRQ_EN_CLR` / `IRQ_PEND` |
