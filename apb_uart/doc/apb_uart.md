<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# apb_uart

*A UART (asynchronous serial port) with transmit and receive FIFOs, a fractional baud
divider and hardware flow control, on an APB4 completer port.*

`apb_uart` sends and receives asynchronous serial characters: a start bit, 5 to 8 data
bits (least significant first), an optional even or odd parity bit and one or two stop
bits, at a baud rate set by a fractional divider of its own APB clock. Each direction has
a flip-flop FIFO with a software-set threshold and an interrupt. The receiver samples the
line 16 times per bit and takes each bit as the majority of the three samples at its
middle; every received byte carries its own framing, parity and break flags into the
receive FIFO, so software knows which byte went wrong. A receive timeout reports a pause
in the incoming stream, so a message shorter than the receive threshold is not left in
the FIFO. `RTS`/`CTS` hardware flow control, break generation and detection, and an
internal loopback complete the block.

The bus port is APB4: the block sits behind
[`ahb_apb_bridge`](../../ahb_apb_bridge/doc/ahb_apb_bridge.md); access is gated by
privilege level with an `MDELEG` register, as in
[`apb_periph_example`](../../apb_periph_example/doc/apb_periph_example.md).

Out of scope: synchronous (USART) operation, 9-bit characters and address marking,
IrDA, LIN, automatic baud detection, smart-card mode, DMA requests, an RS-485 driver
enable output (software can drive one from a GPIO on `TX_DONE`), and a wake-up path that
works with the clock stopped: the receiver needs `pclk_i` while it is enabled
(*Clock request*).

---

## Parameters

| Parameter | Default | Range | Meaning |
|---|---|---|---|
| `TX_FIFO_AW` | `4` | 1–8 | Transmit FIFO depth, `1 << TX_FIFO_AW` bytes (16 by default) |
| `RX_FIFO_AW` | `4` | 1–8 | Receive FIFO depth, `1 << RX_FIFO_AW` entries; each entry is a byte and its three flags |
| `ADDRW` | `7` | 7–16 | APB address width; the register window is `1 << ADDRW` bytes. 7 is the smallest window that holds `MDELEG` at `0x60` |
| `MDELEG_RST` | `9'h10F` | see *Access protection* | Reset value of `MDELEG[8:0]`, as in `apb_periph_example`: bits `[7:4]` must be 0 and neither privilege field may hold the reserved `2'b10` |
| `DBG_PMASTER_MASK` | `4'b1000` | any | `PMASTER` bits that identify a debugger access (see *Debugger accesses*); `4'b0000` treats every access as the core's |
| `ASYNC_RST_EN` | `1` | 0, 1 | Reset style: `1` asynchronous active-low, `0` synchronous. Behaviour is identical |

The FIFO depths trade area against interrupt rate: at 115 200 baud a 16-byte receive
FIFO gives software 1.4 ms to answer its interrupt. A value outside the ranges above
stops simulation and lint elaboration (checks inside `translate_off`). All parameters are
widths or constants; none selects logic.

---

## Ports

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `pclk_i` | in | 1 | APB clock, also the baud timebase; gated by an external ICG driven by `pclk_en_o` (see *Clock request*) |
| `presetn_i` | in | 1 | Active-low reset, style per `ASYNC_RST_EN`; de-assertion synchronous to `pclk_i`. With `ASYNC_RST_EN = 0` the clock must run during reset (the SoC reset generator requests it) |
| `pclk_en_o` | out | 1 | Clock request for the external ICG (see *Clock request*) |
| `psel_i`, `penable_i`, `paddr_i[ADDRW-1:0]`, `pwrite_i`, `pwdata_i[31:0]`, `pstrb_i[3:0]`, `pprot_i[2:0]`, `psmode_i` | in | | APB4 requester signals and the aRVern S-mode sideband, as in `apb_gpio` |
| `pmaster_i` | in | 4 | Manager ID of the transfer, with the timing of `PPROT` (`ahb_apb_bridge`'s `pmaster_o`); tie 0 without one |
| `prdata_o[31:0]`, `pready_o`, `pslverr_o` | out | | APB4 completer response; `pready_o` is always 1 |
| `uart_tx_o` | out | 1 | Serial output, idle high: a flop, or 1 with `LOOPBACK` |
| `uart_rx_i` | in | 1 | Serial input, idle high; asynchronous (synchronised inside) |
| `cts_n_i` | in | 1 | Clear to send, active low; asynchronous. Tie 0 without flow control |
| `rts_n_o` | out | 1 | Request to send, active low: the receiver is enabled and has room. Registered |
| `irq_o` | out | 1 | Interrupt: OR of `IRQ_PEND & IRQ_EN` |

---

## Baud rate

`BAUD` holds a 16-bit integer part `DIV` and a 4-bit fraction `FRAC`. The receiver and
the transmitter each have a tick generator that divides `pclk_i` by `DIV + FRAC / 16` on
average: every tick lasts `DIV` cycles, and `FRAC` ticks out of 16 last one cycle more.
The transmitter's generator restarts with each character sent from idle, the receiver's
at each start edge, so bit boundaries and sample points fall within one cycle of their
ideal place.
A bit lasts 16 ticks, so

```
bit period = (16 · DIV + FRAC) cycles of pclk_i        baud = f_pclk / (16 · DIV + FRAC)
```

with `DIV` ≥ 1 (a `DIV` of 0 acts as 1). Write `BAUD = round(f_pclk / baud)`: the 20-bit
value is the bit period in cycles, `DIV` in `[19:4]` and `FRAC` in `[3:0]`. Every bit has
the same length to within one cycle, so the error is the rounding of that one division:

| `f_pclk` | Baud | `BAUD` | Error |
|---|---|---|---|
| 50 MHz | 9 600 | 5 208 | +0.006 % |
| 50 MHz | 115 200 | 434 | +0.007 % |
| 50 MHz | 1 000 000 | 50 | 0 |
| 33.333 MHz | 115 200 | 289 | +0.12 % |
| 33.333 MHz | 2 000 000 | 17 | −2.0 % |

The fastest rate is `f_pclk / 16` (`BAUD` = 16). Change `BAUD`, the frame format and
`LOOPBACK` only while nothing is being sent (`STATUS.TX_ACTIVE` = 0) or received
(`RX_ACTIVE` = 0, or `RX_EN` clear).

---

## Frames

`CTRL` sets the frame for both directions: `DBITS` (5 to 8 data bits), `PAR_EN` and
`PAR_ODD` (a parity bit after the data, making the count of 1s in data and parity even,
or odd), `STOP2` (two stop bits instead of one).

![Animation of one UART character: the line as the sender drives it, the receiver's 16 ticks per bit counted from the start edge, the samples at ticks 7, 8 and 9 of each bit and their majority vote, for 8N1, 7E1 and 8O2, a fast and a slow sender, a parity error, a framing error, a break and a glitch](anim/uart_frame.gif "interactive:uart-frame")

*On the [documentation website](https://arvern-silicon.com/docs/ips/apb_uart/) this figure is interactive: set the frame format and the byte,
make the sender send a wrong parity bit, a 0 stop bit, a break or a glitch, and change its speed to see the samples drift.*

### Transmitter

With `CTRL.TX_EN` set, the transmitter takes the oldest byte of the transmit FIFO when it
is idle, and sends the start bit (0), the `DBITS` low bits of the byte, least significant
first, the parity bit if enabled and the stop bits (1). The next byte starts right after
the last stop bit (one cycle later). `TX_DONE` rises when a stop bit ends with the FIFO
empty.

With `CTRL.CTS_EN` set, a byte is started only while `cts_n_i` is low; a byte already
started is always completed. `cts_n_i` is synchronised (two cycles).

**Break.** While `CTRL.BREAK` is set, whatever `TX_EN`, the transmitter starts no byte,
and once the byte in progress has ended it holds `uart_tx_o` low (from the edge that ends
the write, when nothing was being sent). When `BREAK` is cleared, the line returns high
for one bit time before the next start bit (a mark after the break). A `BREAK` cleared
before the byte in progress ends sends no break.

### Receiver

With `CTRL.RX_EN` set, the receiver synchronises `uart_rx_i` (two flops, reset high) and
watches for a falling edge. A start bit is confirmed half a bit later: the majority of the
samples at ticks 7, 8 and 9 of the bit must be 0, otherwise the edge was a glitch and the
receiver waits for the next one. Each following bit is the majority of its samples at
ticks 7, 8 and 9. After the data bits and the parity bit, the receiver samples the (first)
stop bit and pushes the entry into the receive FIFO at once; it then looks for the next
start edge, and a start edge already seen at that sample (a slightly fast sender) starts
the next character at once, counted from one tick before. A second stop bit is not checked. Senders within ±3 % of
the rate are received in every format. After the receiver is enabled, an edge counts only
once the line has been seen high: a line low at the enable, or stale samples from before
the clock was gated, start no character.

Each receive FIFO entry carries the byte (`DBITS` bits, zero-extended) and three flags,
read together from `RXDATA`:

| Bit | Flag | Set when |
|---|---|---|
| `[8]` | `FE` | the stop bit was sampled 0 (framing error) |
| `[9]` | `PE` | parity enabled, and the count of 1s in data and parity was wrong |
| `[10]` | `BRK` | a break: data, parity and stop all 0. The byte reads 0, `FE` is set too and `PE` is not |

After a break the receiver waits for the line to return high before it looks for a start
bit, so a long break gives one entry. A character that finds the receive FIFO full is
lost and sets `IRQ_PEND.RX_OVR` (a full FIFO is judged before any pop in the same cycle);
a stored entry with `FE` or `PE` sets `IRQ_PEND.RX_ERR`, and a break sets
`IRQ_PEND.BREAK`, even when its entry is lost.

**Flow control.** `rts_n_o` is low (send) while `CTRL.RX_EN` is set and, with
`CTRL.RTS_EN`, the receive FIFO has room for at least two more entries (a 2-entry FIFO
is then empty); it rises otherwise, so a sender that obeys `RTS` and finishes
its current byte never overruns the FIFO.

**Timeout.** With `RXTO` ≠ 0, the receiver sets `IRQ_PEND.RX_TO` when the receive FIFO is
not empty and no start bit has come for `RXTO` bit times since the middle of the last
(first) stop bit. A gap-free stream reaches its next start edge half a bit after that
point (one and a half with `STOP2`), so use `RXTO` ≥ 2 (≥ 3 with `STOP2`). It sets
it once per pause; the next received character re-arms it. A handler drains the FIFO on
`RX_TO` as on `RX_HIGH`, so the tail of a message shorter than the threshold is not left
waiting.

**Loopback.** With `CTRL.LOOPBACK` the receiver takes the transmitter's output instead of
`uart_rx_i`, `uart_tx_o` stays high, and `cts_n_i` is replaced by `rts_n_o`: the block
talks to itself, for a self-test.

---

## Register map

All registers are 32 bits. Offsets not listed read 0 and ignore writes. A write to a
register updates the byte lanes `PSTRB` selects (`IRQ_PEND` W1C, the `IRQ_EN` aliases
and `ACTION` act on the selected lanes); `TXDATA` takes the byte on lane 0 (`PSTRB[0]`):
a write without lane 0 pushes nothing and sets no flag. Reads return the whole word.
(`IHI0024D` §3.2.1: "An APB peripheral might support a limited set of access types,
which must be documented for the programmer.")

| Offset | Name | Access | Reset | Meaning |
|---|---|---|---|---|
| `0x00` | `INFO` | RO | — | Build parameters (see below) |
| `0x04` | `CTRL` | RW | `0x0000_000C` | Control (see below) |
| `0x10` | `BAUD` | RW | `0` | `[3:0]` `FRAC`, `[19:4]` `DIV` (see *Baud rate*) |
| `0x14` | `RXTO` | RW | `0` | `[7:0]` receive timeout in bit times; 0 = none |
| `0x1C` | `STATUS` | RO | `0x4E00_0000`, `CTS_N` and `RX_LINE` following the pins | see below |
| `0x20` | `THRESH` | RW | `0` | `[8:0]` `TX_THR`, `[24:16]` `RX_THR` (stored on 9 bits whatever the depth) |
| `0x24` | `IRQ_EN` | RW | `0` | Interrupt enables, one bit per `IRQ_PEND` bit |
| `0x28` | `IRQ_EN_SET` | WO | — | Writing 1 sets the `IRQ_EN` bit; reads 0 |
| `0x2C` | `IRQ_EN_CLR` | WO | — | Writing 1 clears the `IRQ_EN` bit; reads 0 |
| `0x30` | `IRQ_PEND` | RO / RW1C | see below | Interrupt causes (see below) |
| `0x34` | `TXDATA` | WO | — | A write with `PSTRB[0]` pushes `PWDATA[7:0]`; reads 0 |
| `0x38` | `RXDATA` | RO | `0` | A read pops the receive FIFO: `[7:0]` byte, `[8]` `FE`, `[9]` `PE`, `[10]` `BRK`; reads 0 when empty |
| `0x3C` | `ACTION` | WO | — | Writing 1: `[0]` `TX_FLUSH`, `[1]` `RX_FLUSH`; reads 0 |
| `0x60` | `MDELEG` | RW (M-mode only) | `MDELEG_RST` | Privilege gates (see *Access protection*) |

**`CTRL`**

| Bits | Field | Reset | Meaning |
|---|---|---|---|
| `[0]` | `TX_EN` | 0 | Transmitter enabled: takes bytes from the transmit FIFO |
| `[1]` | `RX_EN` | 0 | Receiver enabled (and `rts_n_o` low, see *Flow control*) |
| `[3:2]` | `DBITS` | 3 | Data bits − 5: 0 = 5, … 3 = 8 |
| `[4]` | `PAR_EN` | 0 | Parity bit |
| `[5]` | `PAR_ODD` | 0 | 0 = even, 1 = odd parity |
| `[6]` | `STOP2` | 0 | Two stop bits |
| `[7]` | `LOOPBACK` | 0 | Receiver on the transmitter's output (see *Loopback*) |
| `[8]` | `BREAK` | 0 | Send a break (see *Break*) |
| `[9]` | `DBG_POP` | 0 | A debugger read of `RXDATA` pops the FIFO like a core read (see *Debugger accesses*) |
| `[10]` | `CTS_EN` | 0 | Start a byte only while `cts_n_i` is low |
| `[11]` | `RTS_EN` | 0 | `rts_n_o` follows the receive FIFO room |

Clearing `TX_EN` stops the transmitter after the byte in progress; clearing `RX_EN` stops
the receiver at once (a character being received is lost).

**`STATUS`**

| Bits | Field | Meaning |
|---|---|---|
| `[8:0]` | `TX_LVL` | Transmit FIFO level (bytes) |
| `[24:16]` | `RX_LVL` | Receive FIFO level (entries) |
| `[25]` | `RX_LINE` | Synchronised level of the receive line (the loopback source with `LOOPBACK`) |
| `[26]` | `CTS_N` | Synchronised level of `cts_n_i` (of `rts_n_o` with `LOOPBACK`) |
| `[27]` | `RTS_N` | Level of `rts_n_o` |
| `[28]` | `RX_ACTIVE` | A character is being received |
| `[29]` | `TX_ACTIVE` | A character (or a break and its mark) is being sent |
| `[30]` | `TX_IDLE` | The transmit FIFO is empty and nothing is being sent |
| `[31]` | `BUSY` | The block has work that needs clock edges (see *Clock request*) |

`RX_LINE` and `CTS_N` are sampled on clock edges only: with the clock gated they keep the
levels sampled last.

**`IRQ_PEND`**

| Bit | Name | Kind | Set when |
|---|---|---|---|
| `[0]` | `TX_LOW` | level, RO | transmit FIFO level ≤ `TX_THR` |
| `[1]` | `RX_HIGH` | level, RO | receive FIFO level ≥ `RX_THR` and `RX_THR` ≥ 1 |
| `[2]` | `TX_DONE` | sticky, RW1C | a stop bit ended with the transmit FIFO empty |
| `[3]` | `TX_OVF` | sticky, RW1C | a write to `TXDATA` found the FIFO full (byte dropped) |
| `[4]` | `RX_UDF` | sticky, RW1C | a read of `RXDATA` found the FIFO empty |
| `[5]` | `RX_OVR` | sticky, RW1C | a received character found the FIFO full (character lost) |
| `[6]` | `RX_ERR` | sticky, RW1C | an entry with `FE` or `PE` was pushed |
| `[7]` | `BREAK` | sticky, RW1C | a break was received |
| `[8]` | `RX_TO` | sticky, RW1C | receive timeout (see *Timeout*) |

The two level causes clear themselves as software fills or drains the FIFOs; writes of 1
to them are ignored. A sticky cause set in the same cycle as its W1C stays set. From reset
`TX_LOW` reads 1 (empty FIFO, threshold 0), harmless while `IRQ_EN` is 0. Use
`TX_THR` < depth and 1 ≤ `RX_THR` ≤ depth. Against a level-triggered PLIC gateway, a
handler services the FIFOs until the level causes drop, clears the sticky causes, then
completes; when nothing more is to be sent, `TX_LOW` is masked in `IRQ_EN`. `irq_o` is an
AND-OR of registers in the gated `pclk_i` domain; every cause is raised on an edge the IP
itself requested, so the line is stable whenever the clock is gated.

**`INFO`**

| Bits | Field | Value |
|---|---|---|
| `[3:0]` | `TX_FIFO_AW` | The parameter |
| `[7:4]` | `RX_FIFO_AW` | The parameter |
| `[16]` | `DBG` | `DBG_PMASTER_MASK` is not 0: debugger reads of `RXDATA` follow `DBG_POP` |
| `[31:28]` | `VERSION` | `1` |

### Debugger accesses

A transfer whose `pmaster_i` has any bit of `DBG_PMASTER_MASK` set is a debugger access
(the aRVern Debug Module tags its system-bus accesses with `HMASTER` bit 3, which
`ahb_apb_bridge` forwards on `pmaster_o`). With `CTRL.DBG_POP = 0`, a debugger read of
`RXDATA` returns the entry at the head of the receive FIFO without popping it and without
setting `RX_UDF` (0 when the FIFO is empty), so a memory view in a debugger does not steal
a received byte. With `CTRL.DBG_POP = 1` a debugger read pops like a core read. Every
other register, and every debugger write, behaves as for the core. A debugger access
passes `MDELEG` like any other: the aRVern Debug Module presents Machine mode.

---

## Access protection

`MDELEG` sits at `0x60`, with the layout, encoding and behaviour of
[`apb_periph_example`](../../apb_periph_example/doc/apb_periph_example.md#mdeleg-register-layout):
`WR_PRIV[1:0]`, `RD_PRIV[3:2]`, `RESP[8]`; a refused access changes nothing (a refused
`RXDATA` read pops nothing, a refused `TXDATA` write pushes nothing and sets no flag, a
refused `ACTION` write acts on nothing), reads 0 and gets `PSLVERR` with `RESP = 1`.
Behind `ahb_apb_bridge` a `PSLVERR` is the AHB ERROR of the transfer, which an aRVern hart
takes as a resumable data-bus NMI.

---

## Clock request

```
pclk_en_o = psel_i | STATUS.BUSY
STATUS.BUSY = CTRL.RX_EN | TX_ACTIVE | (transmit FIFO not empty & CTRL.TX_EN) | CTRL.BREAK
```

The receiver needs the clock to see a start bit, so an enabled receiver keeps the clock
running; with `RX_EN` clear the block requests it only to send. A byte waiting while
`cts_n_i` holds it back keeps the clock too, to see `cts_n_i` fall. Clearing `RX_EN`
stops the receiver and raises `rts_n_o` on the edge that ends the write, as the request
drops with it. The request depends
on registered state and `PSEL` only, never on the transfer's address or data, and carries
no reset term (the SoC reset generator requests every clock during reset).

Every effect of a bus transfer — a register write, a FIFO push or pop, a flush, a W1C —
completes on the edge that ends the transfer's ACCESS cycle. Every event the block raises
(`TX_DONE`, a receive push, `RX_TO`) is raised on the edge that ends the work causing it,
so no edge is ever needed that the request does not cover.

`pclk_en_o` must reach the ICG that gates `pclk_i`: in the one-gate topology of
`ahb_apb_bridge`, OR it into the gate enable, or give the IP a gate of its own.

---

## Integration

`uart_tx_o` and `rts_n_o` go to output pads, `uart_rx_i` and `cts_n_i` from input pads
(with pull-ups, so an unconnected input reads idle). Without flow control tie `cts_n_i`
to 0 and leave `rts_n_o` open. On pins shared with
[`apb_gpio`](../../apb_gpio/doc/apb_gpio.md#alternate-functions), the UART is an
alternate function: its slot takes `alt<k>_o_i = uart_tx_o` and `alt<k>_oe_i = 1` on the
TX pin (and the same for RTS), and `uart_rx_i` / `cts_n_i` take the pads directly.

`pclk_i` must be at least 16 times the baud rate; the fractional divider keeps the
rounding error below one cycle per bit, so the rate is exact to `1 / (16 · DIV + FRAC)`.

---

## Software

[`sw/`](../sw/README.md) holds a C driver: `apb_uart_init`, `apb_uart_set_baud` (the `BAUD` value
from `f_pclk` and the rate), `apb_uart_set_format` (data bits, parity, stop bits),
`apb_uart_enable` (directions and flow control), blocking `apb_uart_putc` /
`apb_uart_getc` and `apb_uart_write` / `apb_uart_read`, non-blocking `apb_uart_try_putc` /
`apb_uart_try_getc`, `apb_uart_send_break`, and threshold, timeout and interrupt helpers,
with the status codes `OK`, `ERR_PARAM`, `ERR_ABSENT`, `ERR_TIMEOUT`, `ERR_EMPTY` and
`ERR_FULL`. A received character comes back with its `FE` / `PE` / `BRK` flags.

---

## Verification

`bench/verilog/tb_apb_uart.v` drives the IP from an APB4 requester (`apb_tasks.v`:
transfers back to back or separated by idle cycles, random bus values while `PSEL` is
low, a `PMASTER` per transfer) with the bus clock gated by `pclk_en_o` alone. Its partner
on the wire, `uart_dev.v`, written from this document, sends characters in any format,
with a wrong parity bit or a 0 stop bit, breaks, glitches and a bit period of its own
(to skew it against the block's), obeys `RTS` on request, and decodes every character
the block sends: start, data, parity and stop sampled at the bit middles, every
transition checked against the ideal bit boundaries, framing, parity, breaks and their
length logged.

Always-on checks cover `PSLVERR` and `PRDATA` outside an ACCESS cycle, `PREADY`,
`pclk_en_o` against its formula every cycle, X on any output, and a sticky cause set in
the cycle of its W1C staying set; every test ends with no error seen by the device unless
it provokes them.

Tests (`sim_configs.py`, `DEFAULT_TESTS`): `reset_values`, `reg_rdwr`, `mdeleg_access`,
`pclk_gating` (disabled, sending, receiver enabled, a byte held by `CTS`), `fifo_errors`
(full, `TX_OVF`, writes without lane 0, `RX_UDF`, receive overrun), `thresholds`, `fifo_walk`
(every storage bit both ways, write pointers wrapped), `flush`,
`dbg_access`, `w1c_race`, `tx_basic`, `rx_basic`, `formats` (all 24 frame formats both
ways), `baud_frac` (`BAUD` 16, 37, 101, 434, 1000 and a `DIV` of 0), `rx_errors` (parity,
framing, a 20-bit break), `glitch`, `rx_timeout`, `flow_ctrl` (`CTS` holding and releasing,
`RTS` holding a sender off before an overrun), `loopback`, `break_tx`, `break_idle` (a break
requested with nothing to send, and without `TX_EN`), `rx_enable_stale` (a line low at the
enable, stale samples after the clock was gated), `baud_tolerance` (±3 %, back to back,
16 and 100 cycles a bit; a stream 4.5 to 4.9 % fast in 8N1), `slow_counts` (the idle count
saturated, an `RXTO` of 255, a whole tick at the largest `BAUD`), `rx_disable` (mid-character), `reset_in_operation` and `random_stress` (random
formats and rates, both directions at once).

The sweep runs the tests over the 8 configurations of `sim_configs.py`: FIFO depths 2,
256 and unequal; window width 7 and 16; `MDELEG_RST` open and Supervisor; debugger mask
none; both reset styles; a free-running bus clock. The 46 mandatory functional cover bins
(`MANDATORY_COVER_BINS`) must all be hit. Verilator coverage over every configuration
reaches 100 % of lines, branches and toggles (accumulated over the configurations); the
waived points are argued in `sim/rtl_sim/run/waivers_cov.md`.

```bash
cd sim/rtl_sim/run
./run <test> [-config <label>]   # one test
./run_all                        # the regression configurations
./run_all -sweep [-j N]          # every test on every configuration, N in parallel
./run_all -cov                   # Verilator line / branch / toggle coverage
./run_lint -sweep                # Verilator lint on every parameter set (bin/rtl_configs.py)
```

---

## Synthesis

The Design Compiler flow lives under `synthesis/synopsys/` (`./run_syn`, `-rtl_config`,
`-rtl_sweep`, `./run_check_reset_style`), with the family's `LIB_FLAVOR` mechanism:
create `libraries/setup_lib_default.tcl` from `setup_lib_example.tcl` first. The RTL
sweep (`rtl_configs.py`) covers the two FIFO depths at 1 and 8 bits and unequal, `ADDRW`
at 7, 12 and 16, `MDELEG_RST` open and with a Supervisor field, no debugger mask, and
`ASYNC_RST_EN = 0`, the only setting that builds the synchronous-reset branches of the
primitives. `uart_rx_i` and `cts_n_i` reach only synchronisers and are false paths;
`rts_n_o` is a flop output, `uart_tx_o` a flop ORed with `CTRL.LOOPBACK`, `irq_o` an AND-OR
of registers and the two level comparators.
