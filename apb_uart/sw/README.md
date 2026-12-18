<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# APB UART driver library

*Bare-metal C driver for the APB UART: the register overlay, the baud and frame setup,
and blocking and non-blocking character and buffer transfers.*

The hardware is described in [doc/apb_uart.md](https://arvern-silicon.com/docs/ips/apb_uart/).

---

## Layout

```
sw/
├── include/
│   ├── apb_uart_regs.h     register map: APB_UART_TypeDef overlay, APB_UART_<REG>_<FIELD>_Pos/_Msk
│   └── apb_uart.h          the API, with the inline interrupt, threshold and timeout helpers
└── src/
    └── apb_uart.c          init, baud, format, enable, putc / getc, write / read, break
```

| Layer | Files | Use it for |
|---|---|---|
| Registers | `apb_uart_regs.h` | direct register access: an interrupt handler moving bytes between the FIFOs and a buffer |
| Driver | `apb_uart.h`, `src/apb_uart.c` | binding an instance, rate and frame, polled transfers |

---

## Using it

```make
APB_UART_SW = <path>/arvern-ips/apb_uart/sw
SRCS     += $(APB_UART_SW)/src/apb_uart.c
CFLAGS   += -I$(APB_UART_SW)/include -ffunction-sections -fdata-sections -Wl,--gc-sections
```

```c
apb_uart_t uart;
const apb_uart_config_t cfg = { .base = 0x10047000u };

apb_uart_init(&uart, &cfg);
apb_uart_set_baud(&uart, 50000000u, 115200u);         /* pclk, rate */
apb_uart_set_format(&uart, 8, APB_UART_PARITY_NONE, 1);
apb_uart_enable(&uart, true, true, false, false);      /* tx, rx, cts, rts */
apb_uart_write(&uart, (const uint8_t *)"hello\r\n", 7, false);
int32_t c = apb_uart_getc(&uart);                      /* byte | FE / PE / BRK flags, or < 0 */
```

The library is C11, needs no `malloc`, no libc beyond `<stdint.h>`, `<stdbool.h>` and
`<stddef.h>`, and builds for RV32E.

---

## Conventions

- Functions return an `apb_uart_status_t`: `APB_UART_OK` (0) or a negative code.
  `apb_uart_getc` / `apb_uart_try_getc` return the `RXDATA` value (≥ 0: the byte in
  `[7:0]`, `APB_UART_RXDATA_FE`, `_PE`, `_BRK` above it) or a negative status.
- The blocking calls poll the block; each poll counts against `dev->poll` (1 000 000 by
  default) and a spent budget returns `APB_UART_ERR_TIMEOUT`.
- `apb_uart_set_baud` and `apb_uart_set_format` are meant for idle directions (after
  `apb_uart_write(…, true)` and before enabling the receiver).

---

## API

| Function | Does |
|---|---|
| `apb_uart_init(dev, cfg)` | binds the instance (`ERR_ABSENT` unless `INFO` reads version 1), disables both directions, 8N1, empties both FIFOs, clears `IRQ_EN`, `THRESH`, `RXTO` |
| `apb_uart_set_baud(dev, pclk_hz, baud)` | `BAUD = round(pclk_hz / baud)`; `ERR_PARAM` above `pclk_hz / 16` |
| `apb_uart_set_format(dev, dbits, parity, stop_bits)` | 5–8 data bits, none / even / odd parity, 1 or 2 stop bits |
| `apb_uart_enable(dev, tx, rx, cts, rts)` | direction enables and hardware flow control |
| `apb_uart_putc`, `apb_uart_try_putc` | one byte into the transmit FIFO (waiting / `ERR_FULL`) |
| `apb_uart_getc`, `apb_uart_try_getc` | one received entry (waiting / `ERR_EMPTY`) |
| `apb_uart_write(dev, data, n, wait_done)` | `n` bytes, then optionally until the last stop bit |
| `apb_uart_read(dev, data, n, flags)` | `n` bytes, with the OR of their flags |
| `apb_uart_send_break(dev, pclk_hz, baud, nbits)` | after the queued bytes, a break of at least `nbits` bit times, then the mark |
| `apb_uart_set_thresholds`, `apb_uart_set_rx_timeout`, `apb_uart_irq_*` | `THRESH`, `RXTO`, `IRQ_EN_SET` / `_CLR`, `IRQ_PEND` |
