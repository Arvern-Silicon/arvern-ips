<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# apb_i2c

*A lightweight I2C controller (Standard-mode, Fast-mode and Fast-mode Plus) with a
command FIFO and a receive FIFO, on an APB4 completer port.*

`apb_i2c` is the controller of an I2C bus: it generates START, repeated START and STOP
conditions and the serial clock `SCL` from its own APB clock, writes and reads bytes, and
exchanges them with software through two flip-flop FIFOs, with software-set thresholds
and an interrupt. Software describes a transaction as a sequence of *entries* in the
command FIFO (*Commands*): each entry writes one byte or reads 1 to 256 bytes, and may
start with a START and end with a STOP. A register read — address and register number
written, repeated START, address again, bytes read — is therefore three or four entries,
pushed at the software's pace: while the bus is owned and the FIFO runs empty the
controller holds `SCL` low, and it resumes when the next entry arrives.

Every bus timing is a count of APB clock cycles (*Bus timing*), so the same block runs
Standard-mode (100 kHz), Fast-mode (400 kHz) and Fast-mode Plus (1 MHz) from any APB
clock fast enough for the counts. The controller follows clock stretching by its
targets, filters spikes on both lines, ends a transaction cleanly when a target does not
acknowledge, and frees a bus whose data line is held low by a target that lost a clock.

The bus port is APB4: the block sits behind
[`ahb_apb_bridge`](../../ahb_apb_bridge/doc/ahb_apb_bridge.md); access is gated by
privilege level with an `MDELEG` register, as in
[`apb_periph_example`](../../apb_periph_example/doc/apb_periph_example.md). The two
lines are open-drain pull-down requests: the pads, their pull-ups and any pin
multiplexing are the SoC's (*Integration*).

Out of scope: target operation, arbitration between several controllers on one bus
(`apb_i2c` must be the only controller on its bus), High-speed and Ultra Fast-mode,
SMBus and PMBus extras (packet error checking, alert, timeouts on the target side), and
DMA requests. Ten-bit target addresses need no hardware support: they are two address
bytes written by software.

---

## Parameters

| Parameter | Default | Range | Meaning |
|---|---|---|---|
| `CMD_FIFO_AW` | `3` | 1–8 | Command FIFO depth, `1 << CMD_FIFO_AW` entries (8 by default); each entry is 12 bits |
| `RX_FIFO_AW` | `3` | 1–8 | Receive FIFO depth, `1 << RX_FIFO_AW` bytes |
| `ADDRW` | `7` | 7–16 | APB address width; the register window is `1 << ADDRW` bytes. 7 is the smallest window that holds `MDELEG` at `0x60` |
| `MDELEG_RST` | `9'h10F` | see *Access protection* | Reset value of `MDELEG[8:0]`, as in `apb_periph_example`: bits `[7:4]` must be 0 and neither privilege field may hold the reserved `2'b10` |
| `DBG_PMASTER_MASK` | `4'b1000` | any | `PMASTER` bits that identify a debugger access (see *Debugger accesses*); `4'b0000` treats every access as the core's |
| `ASYNC_RST_EN` | `1` | 0, 1 | Reset style: `1` asynchronous active-low, `0` synchronous. Behaviour is identical |

The FIFO depths trade area against interrupt rate: a deeper command FIFO holds a whole
register access, a deeper receive FIFO lets one interrupt drain a longer read. A value
outside the ranges above stops simulation and lint elaboration (checks inside
`translate_off`). All parameters are widths or constants; none selects logic.

---

## Ports

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `pclk_i` | in | 1 | APB clock, also the bus timebase; gated by an external ICG driven by `pclk_en_o` (see *Clock request*) |
| `presetn_i` | in | 1 | Active-low reset, style per `ASYNC_RST_EN`; de-assertion synchronous to `pclk_i`. With `ASYNC_RST_EN = 0` the clock must run during reset (the SoC reset generator requests it) |
| `pclk_en_o` | out | 1 | Clock request for the external ICG (see *Clock request*) |
| `psel_i`, `penable_i`, `paddr_i[ADDRW-1:0]`, `pwrite_i`, `pwdata_i[31:0]`, `pstrb_i[3:0]`, `pprot_i[2:0]`, `psmode_i` | in | | APB4 requester signals and the aRVern S-mode sideband, as in `apb_gpio` |
| `pmaster_i` | in | 4 | Manager ID of the transfer, with the timing of `PPROT` (`ahb_apb_bridge`'s `pmaster_o`); tie 0 without one |
| `prdata_o[31:0]`, `pready_o`, `pslverr_o` | out | | APB4 completer response; `pready_o` is always 1 |
| `scl_i` | in | 1 | Level of the `SCL` line at the pad; asynchronous (synchronised inside) |
| `sda_i` | in | 1 | Level of the `SDA` line at the pad; asynchronous (synchronised inside) |
| `scl_pd_o` | out | 1 | 1 = pull `SCL` low; 0 = release it (the pull-up takes it high). Registered |
| `sda_pd_o` | out | 1 | 1 = pull `SDA` low; 0 = release it. Registered |
| `irq_o` | out | 1 | Interrupt: OR of `IRQ_PEND & IRQ_EN` |

The controller never drives a line high. Both pull-down requests are 0 after reset and
whenever the controller does not own the bus (`STATUS.OWNED`, from the START's pull of
`SDA` to the end of the STOP), except during a recovery (*Bus recovery*).

---

## Bus timing

### Input stage

Each line passes through a two-flop synchroniser (reset to 1, the idle level of the
line, so leaving reset shows no edge) and then a spike filter: a new level is accepted
once the synchronised line has held it for `FILT` + 1 consecutive cycles. The controller
acts only on the filtered levels, which `STATUS` also shows. A line therefore reaches the
controller `FILT` + 3 to `FILT` + 4 cycles after it changes at the pad, and a pulse no
longer than `FILT` cycles never reaches it. UM10204 requires Fast-mode and Fast-mode Plus
inputs to suppress spikes up to 50 ns (`tSP`): choose `FILT` ≥ 50 ns × `f_pclk`.

### Timing counts

Four counts in `pclk_i` cycles set every bus timing. A count of 0 acts as 1.

| Field | Times (UM10204 table 11) | Counted from |
|---|---|---|
| `SCL_LOW` | `tLOW`; also `tSU;STA` and `tBUF` | the cycle `SCL` is pulled low; for `tSU;STA` the cycle `SCL` is seen high; for `tBUF` the cycle both lines are seen high |
| `SCL_HIGH` | `tHIGH`; also `tHD;STA` and `tSU;STO` | the cycle `SCL` is seen high; for `tHD;STA` the cycle `SDA` is pulled low |
| `SDA_HOLD` | `tHD;DAT` | the cycle `SCL` is pulled low |
| `FILT` | spike suppression `tSP` | (see *Input stage*) |

One count serves several times because UM10204 sets them equal or ordered in all three
modes: `tSU;STA` ≤ `tLOW` and `tBUF` = `tLOW`; `tHD;STA` = `tSU;STO` = `tHIGH`.

| UM10204 minimum | Standard-mode | Fast-mode | Fast-mode Plus |
|---|---|---|---|
| `tLOW`, `tBUF` | 4.7 µs | 1.3 µs | 0.5 µs |
| `tSU;STA` | 4.7 µs | 0.6 µs | 0.26 µs |
| `tHIGH`, `tHD;STA`, `tSU;STO` | 4.0 µs | 0.6 µs | 0.26 µs |
| `tSU;DAT` | 250 ns | 100 ns | 50 ns |
| `tSP` (spikes suppressed) | — | 50 ns | 50 ns |

**Clock and data.** `SCL` is pulled low for `SCL_LOW` cycles, then released; the low
phase lasts at least `SDA_HOLD` + 1 cycles, so `SDA` always changes before the release,
and lasts until the controller sees its own pull, so a slow fall never shortens it. The high
phase is counted from the cycle the filtered `SCL` is seen high, so a target that
stretches the clock, and the rise time of the line, lengthen the period instead of
eating into `tHIGH`. One `SCL` period is therefore

```
T_SCL ≤ (SCL_LOW + SCL_HIGH + FILT + 4) / f_pclk + t_rise
```

`SDA` changes once `SDA_HOLD` cycles have passed since `SCL` was pulled low **and** the
controller sees `SCL` low, never while `SCL` may still be high (`tHD;DAT` ≥ 0 whatever the
fall time). The data set-up time is then at least
`(SCL_LOW − max(SDA_HOLD, FILT + 4 + t_fall·f_pclk)) / f_pclk − t_rise`, which must cover
`tSU;DAT`; keep `SDA_HOLD` < `SCL_LOW`. `tLOW` and `tHD;STA` are counted from the pull
requests, so a fall time comes out of them: the counts include a margin for it. A received bit is
the filtered `SDA` at the last cycle of the high count: the level `SDA` had about
`SCL_HIGH` cycles after `SCL` rose, well inside the high phase.

**Conditions.** A START waits until both lines have been seen high for `SCL_LOW`
consecutive cycles (`tBUF`, which also covers the time since the controller's own last
STOP), pulls `SDA` low, holds it `SCL_HIGH` cycles (`tHD;STA`) and pulls `SCL` low. A
repeated START releases `SDA` after `SDA_HOLD`, releases `SCL` after `SCL_LOW`, waits
`SCL_LOW` cycles from `SCL` seen high (`tSU;STA`), pulls `SDA` low and holds it
`SCL_HIGH` cycles (`tHD;STA`) before pulling `SCL` low. A STOP pulls
`SDA` low after `SDA_HOLD`, releases `SCL` after `SCL_LOW`, waits `SCL_HIGH` cycles from
`SCL` seen high (`tSU;STO`) and releases `SDA`; the STOP is complete, and `DONE` set,
once `SDA` is seen high.

**Example**, `f_pclk` = 50 MHz, `FILT` = 3 (60 ns), `SDA_HOLD` = 15 (300 ns), a rise
time of 300 ns (120 ns in Fast-mode Plus, its maximum):

| Mode | `SCL_LOW` | `SCL_HIGH` | `T_SCL` (at most) | `f_SCL` (at least) |
|---|---|---|---|---|
| Standard-mode | 250 (5.0 µs) | 230 (4.6 µs) | 10.04 µs | 99.6 kHz |
| Fast-mode | 70 (1.4 µs) | 40 (0.8 µs) | 2.64 µs | 379 kHz |
| Fast-mode Plus | 26 (0.52 µs) | 15 (0.3 µs) | 1.08 µs | 926 kHz |

The driver computes the counts from `f_pclk`, the wanted `f_SCL` and a rise time (see
*Software*); the controller checks no minimum. Change `TIMING0` and `TIMING1` only while
`STATUS.IDLE` is 1.

### Timeout

With `TIMEOUT` ≠ 0, the controller gives up a wait that lasts more than `TIMEOUT` × 256
cycles: `SCL` released but not seen high (a target stretching too long, or a line
stuck low), `SCL` pulled but not seen low (a pin not handed over to the controller, a
line held high), `SDA` released for a STOP but not seen high, or a START waiting for the
bus to be free. It then releases both lines, leaves the bus unowned, flushes the command
FIFO (a `CMD` write on that same edge is lost without `CMD_OVF`), ends a dropping
sequence (*Commands*) and sets `IRQ_PEND.BUS_ERR`. A `TIMEOUT` written during a wait
restarts that wait's count with the new value. `TIMEOUT` = 0 waits for ever: an `ABORT` does not end a wait for a line,
so software that must not hang sets a timeout. The count runs on requested clock edges,
which every such wait requests (*Clock request*).

---

## Commands

### Entries

A whole-word write to `CMD` pushes one entry into the command FIFO:

| Bits | Field | Meaning |
|---|---|---|
| `[7:0]` | `DATA` | Write entry: the byte to send. Read entry: the number of bytes to read, minus 1 (1–256) |
| `[8]` | `START` | Send a START before the entry, or a repeated START if the bus is already owned |
| `[9]` | `STOP` | Send a STOP after the entry |
| `[10]` | `READ` | Read `DATA` + 1 bytes instead of writing `DATA` |
| `[11]` | `NACK_LAST` | Read entry: answer the last byte with NACK instead of ACK. A read entry with `STOP` always ends with NACK |

`[31:12]` are ignored. With `CTRL.EN` = 1 the controller takes the entry at the head of
the FIFO whenever it is ready for one, and runs it:

- **Write entry.** Optional START, the eight bits of `DATA` (bit 7 first), then the
  acknowledge bit read from the target. An acknowledge (`SDA` low) continues with the
  next entry. A not-acknowledge ends the transaction (see *Not-acknowledge*).
- **Read entry.** Optional START, then `DATA` + 1 bytes, each read bit 7 first and
  pushed into the receive FIFO, and answered with ACK — except the last one, answered
  with NACK when `NACK_LAST` or `STOP` is set. Before each byte the controller waits,
  with `SCL` held low, until the receive FIFO has room for it.
- **STOP**, if set, after the last bit of the entry. The bus is then free.

A transaction is one entry with `START` through the next entry with `STOP`. The first
entry must carry `START`, and its byte is the target address (`addr << 1 | R/W`); an
entry with `START` is always a write of that address byte:

| Transaction | Entries |
|---|---|
| Write register `r` with `v` | `START, DATA=a<<1` · `DATA=r` · `STOP, DATA=v` |
| Read 6 bytes from register `r` | `START, DATA=a<<1` · `DATA=r` · `START, DATA=a<<1\|1` · `READ, STOP, DATA=5` |
| Probe address `a` | `START, STOP, DATA=a<<1` (the acknowledge answers) |

![Animation of I2C transactions: the command FIFO entries and the SCL and SDA lines they produce, coloured by the side pulling each line low, with START, repeated START, STOP, the acknowledge bits, STATUS.OWNED and STALL, and DONE and NACK, for a register write, a register read, a probe, a not-acknowledged byte, clock stretching, an empty command FIFO and a bus recovery](anim/i2c_transaction.gif "interactive:i2c-transaction")

*On the [documentation website](https://arvern-silicon.com/docs/ips/apb_i2c/) this figure is interactive: pick a transaction, change the
target address and register, and click an entry to see which part of the bus it makes.*

The last byte read before a STOP or a repeated START must be answered with NACK, so the
target releases `SDA`: a read entry followed by an entry with `START` needs `NACK_LAST`.
Before a STOP the controller sees to it: a read entry with `STOP` ends with NACK, and a
STOP right after an acknowledged read address (a probe with the read bit) first reads
one byte, answers NACK and drops it.

While the bus is owned and the command FIFO is empty, or `CTRL.EN` is 0, the controller
waits with `SCL` held low (`STATUS.STALL`). It also stalls before a read byte while the
receive FIFO is full. A stall has no time limit: the controller is waiting for its own
software.

**Refused entries.** An entry without `START` taken while the bus is not owned, and an
entry with both `START` and `READ` (a START needs its address byte), are dropped without
any bus activity and set `IRQ_PEND.CMD_ERR`. A write to `CMD` that
finds the FIFO full pushes nothing and sets `IRQ_PEND.CMD_OVF`. A write whose `PSTRB` is
not `4'hF` pushes nothing and sets no flag.

### Not-acknowledge

When a target answers a written byte (the address or data) with NACK, the controller:

1. sends a STOP and sets `IRQ_PEND.NACK` (and `DONE`, as every STOP does);
2. drops, without bus activity, every following entry up to and including the next one
   with `STOP` (`STATUS.DROP` reads 1 meanwhile; none, if the not-acknowledged entry
   carried `STOP`), so the rest of that transaction never reaches the bus;
3. continues with the entries after it.

A `CMD_FLUSH` or an `ABORT` also ends a drop, and a not-acknowledge that ends an aborted
transaction starts none. `STATUS.IDLE` can read 1 during a drop; a new transaction
pushed then is dropped too, until the expected STOP entry. Probing an address is thus a
one-entry transaction whose outcome is `NACK` set or not when `DONE` rises.

### Actions

Writing 1 to a bit of `ACTION`:

| Bit | Action | Effect |
|---|---|---|
| `[0]` | `CMD_FLUSH` | Empties the command FIFO and ends a drop. The entry in progress completes |
| `[1]` | `RX_FLUSH` | Empties the receive FIFO |
| `[2]` | `ABORT` | Ends the transaction and flushes the command FIFO. The byte in progress completes (a byte being read is answered with NACK); a START already sent is followed by its address byte (a START right before a STOP is not a legal message); a repeated START still in its set-up becomes the STOP. When a target is left transmitting (a read byte was acknowledged, or a read address), the controller reads one more byte, answers NACK and drops it. Then a STOP if the bus is owned. A START still waiting for the bus is cancelled without bus activity; a recovery in progress completes. Wait for `STATUS.IDLE`: `DONE` rises only when a STOP was sent |
| `[3]` | `RECOVER` | Bus recovery (below); taken only while `STATUS.IDLE` is 1 and the bus is not owned, otherwise ignored |

### Bus recovery

A target that missed clock edges (a reset of the controller in the middle of a read,
for instance) can hold `SDA` low, waiting for the rest of a byte. `RECOVER` clocks it
out, as UM10204 §3.1.16 describes: the controller pulls `SCL` low for `SCL_LOW`
cycles and releases it for `SCL_HIGH` cycles from `SCL` seen high, and repeats while
the `SDA` it samples at the end of the high phase is low, nine clocks at most. When
`SDA` is high it sends a STOP (from `SCL`
low: `SDA` pulled low, `SCL` released, `SDA` released) and sets `DONE`; if `SDA` is still
low after the ninth clock it releases both lines, flushes the command FIFO and sets
`BUS_ERR`. A target released in the middle of a byte may still be sending 1 bits when
the STOP comes: if it pulls `SDA` low again under the STOP, the STOP does not complete
and ends in `BUS_ERR` at the timeout; a second `RECOVER` then clocks the rest of the
byte. A recovery runs whatever `CTRL.EN`, is covered by the timeout like any wait for
`SCL`, and is judged on the state before the write (`RECOVER` with `CMD_FLUSH` in one
write is ignored while entries are queued).

---

## Register map

All registers are 32 bits. Offsets not listed read 0 and ignore writes. A write to a
register updates the byte lanes `PSTRB` selects (`IRQ_PEND` W1C, the `IRQ_EN` aliases
and `ACTION` act on the selected lanes); `CMD` accepts whole words only. Reads return
the whole word. (`IHI0024D` §3.2.1: "An APB peripheral might support a limited set of
access types, which must be documented for the programmer.")

| Offset | Name | Access | Reset | Meaning |
|---|---|---|---|---|
| `0x00` | `INFO` | RO | — | Build parameters (see below) |
| `0x04` | `CTRL` | RW | `0` | `[0]` `EN`: take entries from the command FIFO; `[9]` `DBG_POP` (see *Debugger accesses*) |
| `0x10` | `TIMING0` | RW | `0xFFFF_FFFF` | `[15:0]` `SCL_LOW`, `[31:16]` `SCL_HIGH` (see *Timing counts*) |
| `0x14` | `TIMING1` | RW | `0` | `[15:0]` `SDA_HOLD`, `[19:16]` `FILT` |
| `0x18` | `TIMEOUT` | RW | `0` | `[15:0]` timeout in units of 256 cycles; 0 = none |
| `0x1C` | `STATUS` | RO | `0x4C00_0000` | see below |
| `0x20` | `THRESH` | RW | `0` | `[8:0]` `CMD_THR`, `[24:16]` `RX_THR` (stored on 9 bits whatever the depth) |
| `0x24` | `IRQ_EN` | RW | `0` | Interrupt enables, one bit per `IRQ_PEND` bit |
| `0x28` | `IRQ_EN_SET` | WO | — | Writing 1 sets the `IRQ_EN` bit; reads 0 |
| `0x2C` | `IRQ_EN_CLR` | WO | — | Writing 1 clears the `IRQ_EN` bit; reads 0 |
| `0x30` | `IRQ_PEND` | RO / RW1C | see below | Interrupt causes (see below) |
| `0x34` | `CMD` | WO | — | A whole-word write pushes an entry (see *Entries*); reads 0 |
| `0x38` | `RXDATA` | RO | `0` | `[7:0]`: a read pops the receive FIFO; reads 0 when empty |
| `0x3C` | `ACTION` | WO | — | Writing 1: `[0]` `CMD_FLUSH`, `[1]` `RX_FLUSH`, `[2]` `ABORT`, `[3]` `RECOVER`; reads 0 |
| `0x60` | `MDELEG` | RW (M-mode only) | `MDELEG_RST` | Privilege gates (see *Access protection*) |

The timing reset values are the slowest bus, valid at any clock; software sets the real
ones before it enables the controller.

**`STATUS`**

| Bits | Field | Meaning |
|---|---|---|
| `[8:0]` | `CMD_LVL` | Command FIFO level (entries) |
| `[24:16]` | `RX_LVL` | Receive FIFO level (bytes) |
| `[25]` | `DROP` | Dropping the rest of a not-acknowledged transaction |
| `[26]` | `SCL` | Filtered level of `SCL`, as last sampled (see below) |
| `[27]` | `SDA` | Filtered level of `SDA`, as last sampled |
| `[28]` | `OWNED` | The bus is owned: a START was sent and its STOP was not |
| `[29]` | `STALL` | Owned, waiting for an entry (FIFO empty or `EN` = 0) or for receive room, with `SCL` held low |
| `[30]` | `IDLE` | No entry, action or recovery in progress, the bus not owned and the command FIFO empty |
| `[31]` | `BUSY` | The controller has work that needs clock edges (see *Clock request*) |

The input stage samples the lines only on clock edges, so with the clock gated
(*Clock request*) `SCL` and `SDA` keep the levels sampled last: after a STOP both read
1, during a stall `SCL` reads 0, and a level changed by a target while the controller
is idle shows once the controller has run for `FILT` + 3 cycles (an entry, an action).

**`IRQ_PEND`**

| Bit | Name | Kind | Set when |
|---|---|---|---|
| `[0]` | `CMD_LOW` | level, RO | command FIFO level ≤ `CMD_THR` |
| `[1]` | `RX_HIGH` | level, RO | receive FIFO level ≥ `RX_THR` and `RX_THR` ≥ 1 |
| `[2]` | `DONE` | sticky, RW1C | a STOP of the controller completed, `SDA` seen high (the end of a transaction, a not-acknowledge, an `ABORT`, a recovery) |
| `[3]` | `CMD_OVF` | sticky, RW1C | a whole-word write to `CMD` found the FIFO full (entry dropped) |
| `[4]` | `RX_UDF` | sticky, RW1C | a read of `RXDATA` found the FIFO empty |
| `[5]` | `CMD_ERR` | sticky, RW1C | an entry without `START` was taken while the bus was not owned (entry dropped) |
| `[6]` | `NACK` | sticky, RW1C | a target answered a written byte with NACK |
| `[7]` | `BUS_ERR` | sticky, RW1C | a timeout, or `SDA` still low after a recovery |

The two level causes clear themselves as software fills or drains the FIFOs; writes of 1
to them are ignored. A sticky cause set in the same cycle as its W1C stays set. From reset
`CMD_LOW` reads 1 (empty FIFO, threshold 0), harmless while `IRQ_EN` is 0. Use
`CMD_THR` < depth and 1 ≤ `RX_THR` ≤ depth. At the end of a read, up to `RX_THR` − 1
bytes may never raise `RX_HIGH`: software drains them on `DONE`.

A blocking transfer pushes its entries, waits for `DONE` or `BUS_ERR`, then reads `NACK`
and the received bytes. Against a level-triggered PLIC gateway, a handler services the
FIFOs until the level cause drops, clears the sticky causes, then completes. `irq_o` is an
AND-OR of registers in the gated `pclk_i` domain; every cause is raised on an edge the IP
itself requested, so the line is stable whenever the clock is gated.

**`INFO`**

| Bits | Field | Value |
|---|---|---|
| `[3:0]` | `CMD_FIFO_AW` | The parameter |
| `[7:4]` | `RX_FIFO_AW` | The parameter |
| `[16]` | `DBG` | `DBG_PMASTER_MASK` is not 0: debugger reads of `RXDATA` follow `DBG_POP` |
| `[31:28]` | `VERSION` | `1` |

### Debugger accesses

A transfer whose `pmaster_i` has any bit of `DBG_PMASTER_MASK` set is a debugger access
(the aRVern Debug Module tags its system-bus accesses with `HMASTER` bit 3, which
`ahb_apb_bridge` forwards on `pmaster_o`). With `CTRL.DBG_POP = 0`, a debugger read of
`RXDATA` returns the byte at the head of the receive FIFO without popping it and without
setting `RX_UDF` (0 when the FIFO is empty), so a memory view in a debugger does not
disturb a transaction. With `CTRL.DBG_POP = 1` a debugger read pops like a core read.
Every other register, and every debugger write, behaves as for the core. A debugger
access passes `MDELEG` like any other: the aRVern Debug Module presents Machine mode.

---

## Access protection

`MDELEG` sits at `0x60`, with the layout, encoding and behaviour of
[`apb_periph_example`](../../apb_periph_example/doc/apb_periph_example.md#mdeleg-register-layout):
`WR_PRIV[1:0]`, `RD_PRIV[3:2]`, `RESP[8]`; a refused access changes nothing (a refused
`RXDATA` read pops nothing, a refused `CMD` write pushes nothing and sets no flag, a
refused `ACTION` write acts on nothing), reads 0 and gets `PSLVERR` with `RESP = 1`.
Behind `ahb_apb_bridge` a `PSLVERR` is the AHB ERROR of the transfer, which an aRVern hart
takes as a resumable data-bus NMI.

---

## Clock request

```
pclk_en_o = psel_i | STATUS.BUSY | (command FIFO not empty & CTRL.EN)
```

`BUSY` is "the controller has work that needs clock edges": from the take of an entry, an
action or a recovery until it has ended, except while it stalls. A stall (owned bus,
waiting for an entry or for receive room) holds `SCL` low in a flop and needs no edge: the
bus transfer that pushes the entry or pops the byte brings the edges. An entry waiting at
the head of the FIFO with the controller enabled requests the clock, during a receive
stall too. With the controller idle and no transfer, nothing in the IP changes. The
request depends on registered state and `PSEL` only, never on the transfer's address
or data.

Every effect of a bus transfer — a register write, a FIFO push or pop, a flush, a W1C —
completes on the edge that ends the transfer's ACCESS cycle. Every event the controller
raises (`DONE`, `NACK`, `BUS_ERR`, a receive push) is raised on the edge that ends the
work causing it, so no edge is ever needed that the request does not cover. The request
carries no reset term; the SoC reset generator requests every clock during reset.

While the clock is gated the input stage holds its last samples; it catches up within
`FILT` + 4 cycles of a restart. The waits that follow a restart (`tBUF` before a START,
`SCL` seen low before `SDA` moves, `SCL` seen high after a release) outlast that with
`SCL_LOW` > `FILT` + 4, and a recovery decides on the `SDA` sampled after a full clock.

`pclk_en_o` must reach the ICG that gates `pclk_i`: in the one-gate topology of
`ahb_apb_bridge`, OR it into the gate enable, or give the IP a gate of its own. Without
it a transaction stops whenever the bus is idle.

---

## Integration

Each line is an open-drain pad with a pull-up to the bus supply (on the board, or the
pad's own when strong enough for the bus capacitance and speed):

```verilog
assign pad_scl = scl_pd ? 1'b0 : 1'bz;   // or: output value 0, output enable = scl_pd
assign pad_sda = sda_pd ? 1'b0 : 1'bz;
apb_i2c u_i2c ( ... .scl_i (pad_scl), .sda_i (pad_sda),
                    .scl_pd_o (scl_pd), .sda_pd_o (sda_pd), ... );
```

On pins shared with [`apb_gpio`](../../apb_gpio/doc/apb_gpio.md#alternate-functions),
the controller is an alternate function: its slot takes `alt<k>_o_i = 0` and
`alt<k>_oe_i = *_pd_o` on the two pins, and `scl_i` / `sda_i` take the pads directly.
Software hands the pins over with `ALT_SEL` / `ALT_EN`; with `ALT_EN` cleared the same
pins are plain GPIO again (a bit-banged bus, for instance).

`pclk_i` must be fast enough for the counts of the wanted mode: the counts need
`SCL_HIGH` ≥ 1 after the `FILT` + 4 cycles of the input stage are taken out of the high
time, in practice `f_pclk` ≥ 8 MHz for Fast-mode Plus, 4 MHz for Fast-mode and 1 MHz for
Standard-mode.

---

## Software

[`sw/`](../sw/README.md) holds a C driver with the call shapes of the bit-banged I2C layer of
[`apb_gpio`](../../apb_gpio/sw/README.md), so a device driver can run on either:
`apb_i2c_init`, `apb_i2c_set_rate` (counts from `f_pclk`, the wanted `f_SCL` and a rise
time, within the UM10204 minimums of the mode the rate falls in), `apb_i2c_write`,
`apb_i2c_read`, `apb_i2c_write_read` (write, repeated START, read), `apb_i2c_probe` and
`apb_i2c_recover`, with the status codes `OK`, `ERR_PARAM`, `ERR_NACK`, `ERR_BUS`,
`ERR_ABSENT` and `ERR_TIMEOUT`.

---

## Verification

`bench/verilog/tb_apb_i2c.v` drives the IP from an APB4 requester (`apb_tasks.v`:
transfers back to back or separated by idle cycles, random bus values while `PSEL` is
low, a `PMASTER` per transfer) with the bus clock gated by `pclk_en_o` alone. Each line is
a wired AND of the pull-down requests of the IP, two targets and the bench, released to 1
after a rise time and pulled to 0 after a fall time (`SCL` may fall slower than `SDA`).
Written from this document and UM10204:

- **`i2c_target.v`**: an EEPROM-like target (address, register pointer, memory) with
  programmable clock stretching after every falling edge and after each acknowledge,
  not-acknowledge of its address or of the n-th data byte, `SCL` / `SDA` stuck low, and a
  *wedge* (holding `SDA` low as a target that missed clock edges, released only by
  clocks); it counts protocol errors (a START or STOP inside a byte, while transmitting,
  a transmitted 1 read back as 0).
- **`i2c_monitor.v`**: a passive decoder that logs every START, repeated START, STOP and
  byte with its acknowledge, ignores pulses shorter than 50 ns, and checks the UM10204
  minimums of the mode under test (`tLOW`, `tHIGH`, `tHD;STA`, `tSU;STA`, `tSU;DAT`,
  `tSU;STO`, `tBUF`) and the absence of data changes while `SCL` is high.

Always-on checks cover `PSLVERR` and `PRDATA` outside an ACCESS cycle, `PREADY`,
`pclk_en_o` against its formula every cycle, X on any output, and a sticky cause set in
the cycle of its W1C staying set; every test ends with no target protocol error and no
monitor violation unless it provokes them.

Tests (`sim_configs.py`, `DEFAULT_TESTS`): `reset_values`, `reg_rdwr`, `mdeleg_access`,
`pclk_gating` (idle, an entry with `EN` = 0, command and receive stalls), `fifo_errors`,
`thresholds`, `flush`, `dbg_access`, `w1c_race`, `fifo_walk` (every storage bit both
ways, the write pointer wrapped), `write_basic` (all three modes),
`read_count` (1 to 256-byte entries, split reads), `write_read_rs`, `nack_drop` (absent
address, refused address, data byte, a drop across an empty FIFO, ended by its STOP entry
or `CMD_FLUSH`), `probe_scan` (every address 0x08-0x77), `cmd_err`, `clock_stretch`,
`rx_full_stall`, `timeout` (stretch beyond `TIMEOUT`, stuck `SCL`, START on a busy bus,
`TIMEOUT` = 0), `recover` (a wedged target, `SDA` stuck for good, refused while not idle,
`SDA` already high), `abort` and `abort_corner` (waiting START, mid-byte, command stall,
mid-read, receive stall, after a START, during a repeated START's set-up, a target left
transmitting, an abort before a not-acknowledge), `scl_stuck_high` (an `SCL` that cannot be
pulled low, `TIMEOUT` lowered during a wait), `hold_slow_fall` (`SDA` held until `SCL` is
seen low), `spike_filter`, `timing_counts` (phases measured against the counts),
`slow_counts` (a recovery at the reset timing, a `TIMEOUT` rewritten during a wait),
`reset_in_operation` and `random_stress`.

The sweep runs the tests over the 10 configurations of `sim_configs.py`: FIFO depths 2,
256 and unequal; window width 7 and 16; `MDELEG_RST` open and Supervisor; debugger mask
none; both reset styles; a free-running bus clock; slow edges (300 ns rise, 100 ns fall)
and an `SCL` falling 200 ns slower than `SDA`. The 45 mandatory functional cover bins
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
primitives. `scl_i` and `sda_i` reach only synchronisers and are false paths; the two
pull-down requests and `irq_o` are flop outputs.
