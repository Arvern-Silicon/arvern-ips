<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# arv_sdram_controller

*An SDR SDRAM controller for x16 devices (one or two chips), with one to four
request/burst ports for caches and other requesters, and an AHB-Lite port for uncached
access.*

`arv_sdram_controller` connects single-data-rate SDRAM to a system: it initialises the
device, refreshes it, opens and closes rows, and turns requests of 1 to 16 32-bit words
into SDRAM commands. Its clients are caches and DMA-like requesters on **request/burst
ports**, not AHB: a request names its first word, its length and whether it wraps
(critical word first), and the data flows as two in-order streams, the read stream with
a consumer that is always ready. The memory side runs on its own clock, an integer
multiple (1 to 4) of the system clock with aligned edges, so the controller has no
synchronisers and every crossing is a timed flop-to-flop path. An APB4 register block
holds the device geometry and timings: the build parameters are their reset values, and
the controller either initialises the device at power-on or waits for software to
program it.

`arv_sdram_ahb_port` is a small AHB-Lite subordinate that drives one request port with
single transfers: the uncached window of a system, a bring-up memory test, or a system
without caches.

Out of scope: DDR devices, x8 and x32 data buses, power-down and self-refresh, the
SDRAM clock output and the DQ tristate buffers (both are the chip top's, see
*Integration*), and any privilege filtering of the request ports (the fabric's).

---

## Parameters

| Parameter | Default | Range | Meaning |
|---|---|---|---|
| `NR_PORTS` | `2` | 1–4 | Request ports. |
| `CLK_RATIO` | `3` | 1–4 | `clk_mem_i` frequency / `hclk_i` frequency: it must be the clock relation the integration provides (and the constraints describe). `1` builds a direct request path that is wrong on a faster memory clock; from 2 to 4 the logic is the same. |
| `NR_CS` | `1` | 1, 2 | SDRAM chips, sharing every line but their chip select. `2` adds the chip-select bit at the top of the address. |
| `ROW_W` | `13` | 11–14 | Row address bits (and `sdram_a_o` width): the largest device the build supports. |
| `COL_W` | `10` | 2–10 | Column address bits (16-bit columns), the largest supported. A10 is the precharge-all bit, so columns use A0–A9 only. |
| `RANK_SEQ` | `0` | 0, 1 | `NR_CS = 2`: the commands for every chip (PRECHARGE ALL, AUTO REFRESH, the mode register sets) go to each chip in turn instead of both at once. Needed by modules that decode one chip-select line into two (the second chip on its inverse); it also spreads the refresh current of the two chips. |
| `AUTO_INIT` | `1` | 0, 1 | `1`: initialise the device at power-on with the reset values (a board build that knows its part); `0`: wait until software sets `CTRL.EN` (a chip whose boot code programs the part). |
| `T_CL` | `3` | 2, 3 | CAS latency, written to the mode register. |
| `T_RCD`, `T_RP`, `T_RC`, `T_RAS`, `T_RRD` | `3, 3, 7, 5, 2` | 1–31 | Row timings, in `clk_mem_i` cycles (see *Timing parameters*). |
| `T_WR` | `2` | 1–30 | Write recovery: last write beat to PRECHARGE. |
| `T_RFC` | `9` | 1–31 | AUTO REFRESH to any command. |
| `T_MRD` | `2` | 1–31 | MODE REGISTER SET to any command. |
| `T_RDWR` | `6` | `RD_LAT`+2 – 31 | READ command to WRITE command: the DQ turnaround; the WRITE drives DQ only after the read's last beat is captured (see *Read capture*). |
| `T_REFI` | `793` | 64–4095 | AUTO REFRESH interval. |
| `INIT_WAIT` | `20313` | 1–65535 | NOP cycles with CKE high after reset, before the initialisation commands (the device's power-up wait). |
| `RD_LAT` | `4` | 2–8 | Cycles from the READ command register to the capture register holding the first beat (see *Read capture*); the register takes 2–15. |
| `EMRS_EN` | `1` | 0, 1 | Set the extended mode register during initialisation (mobile SDR). |
| `EMRS_VAL` | `0` | — | Extended mode register value on the A pins (drive strength, partial-array refresh). |
| `INIT_REF_N` | `8` | 2–31 | AUTO REFRESH commands of the initialisation: at least the part's minimum (2 for most parts, 8 for some, such as the W9825G6KH); more are always allowed. |
| `RD_FIFO_AW` | `3` | 2–4 | Read data FIFO depth, `1 << RD_FIFO_AW` words. |
| `ASYNC_RST_EN` | `1` | 0, 1 | Reset style: `1` asynchronous active-low, `0` synchronous. Behaviour is identical. |
| `AW` | derived | — | Word address width, `NR_CS-1 + 2 + ROW_W + COL_W - 1` (24 for one 64 MB chip). Do not override. |

A value outside these ranges stops simulation and lint elaboration (checks inside
`translate_off`). `T_CL` to `EMRS_VAL`, `RANK_SEQ` and the geometry (`ROW_W`, `COL_W`,
`NR_CS`) are the reset values of the configuration registers
(*Configuration registers*); the geometry parameters also size the pins and the
address, so software can program a smaller device, never a larger one.

`arv_sdram_ahb_port` has `AW` (the controller's word address width, 8–29) and
`ASYNC_RST_EN`; its ports are AHB-Lite (`hclk_i`, `hresetn_i`, `hsel_i`, `haddr_i`,
`htrans_i`, `hwrite_i`, `hsize_i`, `hwdata_i`, `hready_i`, `hreadyout_o`, `hrdata_o`,
`hresp_o`), `porst_n_i`, and one request port.

## Ports

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `hclk_i` | in | 1 | System clock. Ungated: the port logic must see every edge. |
| `hrst_n_i` | in | 1 | Power-on reset, synchronised to `hclk_i`. |
| `clk_mem_i` | in | 1 | Memory clock, `CLK_RATIO` × `hclk_i`, rising edges aligned. Never gated. |
| `mrst_n_i` | in | 1 | Power-on reset, synchronised to `clk_mem_i`. |
| `init_done_o` | out | 1 | The device is initialised (`clk_mem_i` domain, from a flop). |
| `req_valid_i` / `req_ready_o` | in / out | `NR_PORTS` | Request handshake, per port. |
| `req_addr_i` | in | `NR_PORTS` × `AW` | First word address. |
| `req_len_i` | in | `NR_PORTS` × 5 | Words, 1–16 (0 is read as 16). |
| `req_write_i` | in | `NR_PORTS` | Write request. |
| `req_wrap_i` | in | `NR_PORTS` | Wrapping burst. |
| `wvalid_i` / `wready_o` | in / out | `NR_PORTS` | Write data handshake. |
| `wdata_i`, `wstrb_i` | in | `NR_PORTS` × 32, × 4 | Write word, byte strobes. |
| `rvalid_o`, `rdata_o`, `rlast_o` | out | `NR_PORTS`, × 32, `NR_PORTS` | Read word, last word of the request. |
| `rerr_o` | out | `NR_PORTS` | Read error. Always 0: the port keeps it for back ends that can fail. |
| `rtrunc_i` | in | `NR_PORTS` | Truncate hint (level): end the port's read in progress (*Requests*). Tie low when unused. |
| `sdram_cke_o`, `sdram_cs_n_o`, `sdram_ras_n_o`, `sdram_cas_n_o`, `sdram_we_n_o`, `sdram_ba_o`, `sdram_a_o`, `sdram_dqm_o` | out | | Command, address and mask pins, each from a flop. |
| `sdram_dq_o`, `sdram_dq_oe_o` | out | 16, 16 | Write data and its output enable, from flops: one output-enable flop per pin, so each can be the output-enable register of its pin's I/O cell. |
| `sdram_dq_i` | in | 16 | Read data, captured in a flop. |
| `psel_i`, `penable_i`, `paddr_i[7:0]`, `pwrite_i`, `pwdata_i`, `pstrb_i`, `pprot_i` | in | | APB4 completer, PCLK is `hclk_i`. An integration that keeps the reset values ties `psel_i` low. |
| `pready_o`, `prdata_o`, `pslverr_o` | out | 1, 32, 1 | APB4 completer, zero wait states. |

Port `p` of a packed bus is in bits `[p*w +: w]`.

## Clocks and resets

The two clocks come from one source (a PLL's outputs from the same VCO, or a clock and
its divided copy) so that every rising edge of `hclk_i` is a rising edge of
`clk_mem_i`. The domains meet inside `arv_sdram_fifo`, at the configuration
registers and at the truncation hint `rtrunc_i`. In the FIFOs the storage and write pointer are flops of the writer's clock,
the read pointer a flop of the reader's; the writer compares against a registered copy
of the read pointer, the reader against the write pointer directly and registers what
it takes. The configuration registers are `hclk_i` flops: the engine reads their values,
`CTRL.EN` and the `REINIT` toggle directly, and the status register takes the engine's
run state and its copy of the toggle through two `hclk_i` flops (together, so `BUSY`
has no gap); the engine copies the values only while it waits to initialise, when they
are static. `rtrunc_i` comes from a requester flop and lands on a `clk_mem_i` flop. Every crossing is therefore a short
flop-to-flop path that static timing analysis checks against one `clk_mem_i` period,
provided the constraints declare `clk_mem_i` as a clock generated from `hclk_i`
(*Integration*). There is no synchroniser and no false path.

Both resets are the **power-on reset**, one synchronised copy per domain; the
configuration registers are on it too. A system or
hart reset does not reach the controller: the device stays initialised, refresh keeps
running, and its contents survive (a debugger loads a program, resets the hart, and the
program is still there). A requester's own reset (`arv_sdram_ahb_port`'s `hresetn_i`)
asserts and releases synchronously to `hclk_i`, as `arv_reset_gen` provides: logic in
its domain feeds flops on the power-on reset. A requester must therefore keep two counts across any reset
of its own that the controller does not see: the words still to arrive for a read it
issued (it drops them, up to `rlast_o`, and issues no new read before), and the words
still owed for a write it issued (it supplies them). Read latency has no fixed bound
(another port's write may pause inside its request), so waiting is not a substitute
for counting. `arv_sdram_ahb_port` keeps its one-word read count in a flop on the
power-on reset, and its writes owe nothing once accepted.

## Request ports

### Requests

A request is offered with `req_valid_i` and the request fields, held until
`req_ready_o`. `req_ready_o` may depend on `req_valid_i` (it is the arbiter's grant);
`req_valid_i` must not depend on `req_ready_o`.

- **Addresses** are word addresses. An incrementing request may cross a row or bank
  boundary. A wrapping request has a length of 2, 4, 8 or 16 and stays in the aligned
  block of that size, starting at `req_addr_i` (critical word first); other wrapping
  lengths are reserved.
- **Arbitration** is round-robin over the ports with a request, starting after the
  last port granted. A request is granted only when the request FIFO has room and no
  write data is still owed (below).
- **Ordering.** The guarantee is: a read returns the data of every write accepted
  before it, whichever port wrote it. A write-through D-side and an I-side refill need
  no other coherence step, and a write is complete, as far as any later request can
  tell, when its last word is accepted. The order between reads of different ports is
  not part of the contract (this controller executes every request in acceptance
  order; another back end may reorder reads).
- **Outstanding requests.** A port may offer its next request while words of its
  earlier reads are still to come; they return in request order, each request's last
  word with `rlast_o`. The engine chains such requests without a gap.
- **Valid held until ready.** Once offered, a request stays unchanged until accepted.
  This controller keeps no state about a request it has not granted, so it does not
  need the rule; the contract keeps it so that a back end may register its grant.
- **Truncate hint.** `rtrunc_i` asks to end the port's oldest read not yet ended: the
  controller ends it at the next READ it commands, whose word carries `rlast_o`, and
  commands no further READ for it; words already commanded return as usual. The read
  returns at least one word (a read still queued returns one), and at most one word
  more than were commanded when the hint was seen. A requester uses the hint with a
  single read outstanding on its port, holds it until `rlast_o`, counts the words to
  `rlast_o` (never to the length), and keeps it low for at least one cycle before
  offering its next read. Writes are not affected. Another back end may ignore the hint
  and return the full length. `arv_sdram_ahb_port` does not use it (tie the port's
  input low).

### Write data

The words of a write request follow it in order on the same port's `wvalid_i` /
`wready_o`. The first word is offered together with the request: a write request is
granted only when its first word can be taken in the same cycle. The later words of a
multi-word write follow; until all are taken no other request is accepted, so a port
with a write request must supply its words. A word, once offered, is held until taken. Gaps in
the stream are allowed: the controller waits inside the request, and keeps refreshing.

`wstrb_i` masks bytes (a 0 bit leaves that byte of the memory unchanged).

### Read data

Words return in order on the requesting port, `rvalid_o` high for one cycle each,
`rlast_o` with the last word of the request. There is no back-pressure: the consumer
takes every word in the cycle it is presented. Words of one request may have gaps.
`rdata_o` is shared by the ports (each port's slice carries the same flop). The read
data width per port is a property of the contract: one 32-bit word here.

## Address map

| Bits of the word address, from bit 0 | Field |
|---|---|
| `COL - 1` | column word (the device column is `{word, 1'b0}`) |
| next `ROW` | row |
| next 2 | bank |
| next 1 (two chips) | chip select |

`COL` and `ROW` are the programmed column and row bits (`GEOM`, reset `COL_W` and
`ROW_W`): with the reset values the chip select is `[AW-1]`. Address bits above the
programmed device are ignored.

The bank bits are above the row: consecutive addresses stay in one bank and row for
`2^(COL_W-1)` words (2 KB with `COL_W = 10`), and regions that are far apart (code,
data, a frame buffer) fall in different banks and keep their rows open together.

## Command engine

<details>
<summary>New to SDRAM? Banks, rows and why some accesses are slow</summary>

An SDRAM is split into four *banks*, each a grid of *rows*. Before reading or writing a
row, the bank must *open* it (ACTIVE), which copies the row into the bank's row buffer;
then any column of that row can be read or written quickly. Reaching another row of the
same bank first means *closing* the open one (PRECHARGE). So the same read can take one,
two or three steps depending on what the bank had open: a row hit, a closed bank, or a
row conflict. Keeping busy regions in different banks keeps their rows open together.

</details>

![Animation of SDRAM banks and rows: word addresses split into column, row and bank; a row hit is a READ, a closed bank needs ACTIVE first, a row conflict needs PRECHARGE and ACTIVE](anim/sdram_banks.gif "interactive:sdram-banks")

*On the [documentation website](https://arvern-silicon.com/docs/ips/arv_sdram_controller/) this figure is interactive: step through a row stream,
three regions in three banks, and two regions sharing one bank.*

- **Initialisation** in hardware, after `mrst_n_i` (`AUTO_INIT = 1`) or once software
  sets `CTRL.EN` (`AUTO_INIT = 0`; no command before): the power-up wait of NOP with
  CKE high and DQM high (`TIM2`'s value, counted from reset or from `CTRL.EN`), PRECHARGE ALL, `INIT_REF_N` AUTO REFRESH, MODE REGISTER SET (burst length 2,
  sequential, the configured CAS latency, burst write), then with the EMRS enable the
  EXTENDED MODE REGISTER SET (`BA = 2'b10`, the EMRS value). Requests accepted before
  `init_done_o` wait. With `RANK_SEQ = 1` every command of the sequence (and of each
  refresh) goes to each chip in turn.
- **Re-initialisation** (`CTRL.REINIT`): the engine completes its current request,
  lets its last read words arrive and takes a pending refresh (each chip's copy),
  closes every open row (PRECHARGE ALL), then runs the initialisation again with the
  registers' current values. Refresh goes on at the interval through its power-up wait,
  so the rows and the refresh stay within the part's limits whatever the wait. Requests the
  arbiter has already queued (at most the request FIFO's two) run after it, with the
  new values; new ones wait.
- **One word per command.** With a burst length of 2, each READ or WRITE moves one
  32-bit word (low half first). A request of any length and order is a sequence of
  column commands, at most one every two cycles; no burst is ever terminated, and the
  next word of a wrapping request is just another column address.
- **Open-row policy**, one open row per bank. A word in an open row is a READ or
  WRITE; in a closed bank, ACTIVE first; in a bank with another row open, PRECHARGE
  then ACTIVE.
- **Timing counters**: per bank tRCD, tRAS, tRC, tRP, write recovery and
  read-to-PRECHARGE; global tRRD, tRFC, tMRD, the column spacing and the
  read-to-write turnaround.
- **Refresh**: every REFI cycles (the configured interval, counted from the end of the
  initialisation) a refresh becomes pending; it is taken at the next
  word boundary, inside a request if need be (PRECHARGE ALL of the open banks, then
  AUTO REFRESH), so a stalled write stream or a slow consumer never delays it by more
  than one word.
- **Read pacing**: a READ is issued only while the read FIFO has room for it and for
  every word already in flight, so the read stream never overflows and the engine
  issues reads at the rate the system side drains them.

## Configuration registers

APB4, word offsets, 32-bit, zero wait states. Writes need a privileged access
(`pprot_i[0]`) and a whole word (`pstrb_i` = `4'hF`); otherwise `pslverr_o` and the
write is ignored. Unmapped offsets read 0. Times are in `clk_mem_i` cycles.

| Offset | Register | Fields |
|---|---|---|
| 0x00 | `CTRL` | [0] `EN`: write 1 starts the initialisation; once set it stays set (reset `AUTO_INIT`). [1] `REINIT`: write 1 to re-initialise (reads 0); a write while one is pending (until the engine starts it) is the same request, a write during an initialisation queues another |
| 0x04 | `STATUS` | [0] `INIT_DONE` (run mode), [1] `BUSY` (not in run mode, or a re-initialisation pending); both two `hclk_i` cycles after the engine |
| 0x08 | `GEOM` | [3:0] column bits (2..`COL_W`), [11:8] row bits (11..`ROW_W`), [16] two chips (`NR_CS = 2`), [17] `RANK_SEQ` (`NR_CS = 2`) |
| 0x0C | `TIM0` | [3:0] CL (2 or 3), [8:4] RCD, [13:9] RP, [18:14] RC, [23:19] RAS, [28:24] RRD |
| 0x10 | `TIM1` | [4:0] WR (1–30), [9:5] RFC, [14:10] MRD, [19:15] RDWR, [23:20] `RD_LAT` (2–15) |
| 0x14 | `TIM2` | [11:0] REFI (64–4095), [31:16] power-up wait (1–65535; counted from `CTRL.EN`, or from reset with `AUTO_INIT = 1`) |
| 0x18 | `EMRS` | [`ROW_W`−1:0] extended mode register value, [31] EMRS enable |

Every register resets to its parameter. A value out of range is written clamped and
reads back clamped: timings 1–31 unless stated, CL ≤ 2 → 2 and above → 3, a geometry
field to its range, a chip bit to 0 in a one-chip build. RDWR is used as at least
`RD_LAT` + 2 (the WRITE drives DQ only after the read's last beat is captured; see
*Read capture*). REFI must exceed max(RAS + RP, RC) + RFC + RCD + 2 (+ 2 with `RANK_SEQ`): a shorter
interval refreshes before any column command and stops every request. The engine uses the values from the next initialisation
(`EN` or `REINIT`); a write at any other time changes nothing under a running request
stream.

- **Boot with `AUTO_INIT = 0`:** program `GEOM`, `TIM0`–`TIM2` and `EMRS` for the part
  and the clock, set `CTRL.EN`, poll `STATUS.INIT_DONE`. Code and data until then live
  in on-chip memory; a request to the SDRAM before that waits.
- **Re-initialisation** (a clock change, a recalibrated `RD_LAT`, the device powered up
  again): program the new values and the power-up wait the case needs (short when the
  device stayed powered), write `CTRL.REINIT`, poll
  `STATUS.BUSY`. The current request completes first; queued and new ones run after,
  with the new values (to keep a posted write under the old geometry, wait for it to be
  written, e.g. read it back, before `REINIT`). With unchanged
  timings the contents survive; after a timing change software must assume they are
  lost (the device is not put in self-refresh).

## Timing parameters

Each `T_*` (and each timing field of the registers) is the datasheet time divided by
the `clk_mem_i` period, rounded up, except `T_REFI`: the refresh interval is a maximum,
so it is rounded down. A common 1.8 V mobile SDR part at a 9.846 ns period gives the
defaults: tRCD and tRP 3 (the slower grade; 18 ns → 2 on the fast one), tRC 63 ns → 7, tRAS 42 ns → 5,
tRRD 2, tWR 2, tRFC 80 ns → 9, tREFI 7.8125 µs (64 ms / 8192 rows) → 793, and a 200 µs
power-up wait → 20313.

## Read capture

The device samples a command on the rising edge of its clock pin, presents the first
read beat about tAC after the edge that follows `T_CL - 1` more cycles, and holds it
until tOH after the next edge. The SDRAM clock is a separate clock output whose phase
the integration chooses; `RD_LAT` is the number of `clk_mem_i` cycles between the edge
that loads the READ command into its pin register and the edge that loads the first
beat into the capture register, and `T_RDWR` the cycles between a READ and the next
WRITE, so that the device has released DQ (tHZ) before the controller drives it.

| SDRAM clock at the device | Command sampled | `RD_LAT` | `T_RDWR` |
|---|---|---:|---:|
| in phase with `clk_mem_i` (± the pin delay) | one cycle after its register loads | `T_CL + 1` | `T_CL + 3` |
| later than the command pins by more than tIS | in the cycle its register loads | `T_CL + 1` (a later window) | `T_CL + 3` |

Which phases work, and with which `RD_LAT`, follows from tAC, tOH, the pin and board
delays and the period: the read window at the capture register is one period wide
minus tAC plus tOH, and a phase that puts no `clk_mem_i` edge inside it fails at every
`RD_LAT`. The bench sweeps phase / `RD_LAT` pairs and checks that a bad pair fails
(*Verification*); on a board, the phase is found by a sweep with the memory test.

The commands and the write data set the other end of the range: a SDRAM clock edge too
close after their pins switch misses their setup at the device. One phase serves both, so
when the board's delays are long against the period, a capture `T_CL` cycles after the
READ (`RD_LAT = T_CL`) can leave a narrow range of phases between the two edges, or none.
One more cycle of `RD_LAT` moves the read window a whole period later, past the phases
the writes need: the usual choice for a board with real delays, at one memory cycle per
read.

## Latency

Measured by the `fill_latency` test (default timings), in `hclk_i` cycles from the
cycle a request is accepted to the cycle its last word is presented, controller idle
and no refresh in the way:

| | `CLK_RATIO` 1 | 2 | 3 | 4 |
|---|---:|---:|---:|---:|
| 1 word, row open | 8 | 4 | 4 | 2 |
| 1 word, bank closed | 10 | 8 | 6 | 4 |
| 1 word, other row open | 12 | 8 | 6 | 4 |
| 8 words (32 B line, wrapping), row open | 20 | 12 | 10 | 10 |
| 8 words, bank closed | 24 | 14 | 12 | 12 |
| 8 words, other row open | 28 | 16 | 14 | 12 |

At `CLK_RATIO = 1` the read words leave from the capture flops without the read FIFO
and its return register, and a request granted while the engine is idle and nothing is
queued goes straight into the engine.

Sustained single-word writes (`write_rate`, request and word offered every cycle, as a
write-through buffer drains): one per `hclk_i` cycle from `CLK_RATIO = 2` up, also
alternating between two banks; one every two cycles at `CLK_RATIO = 1`.

From `CLK_RATIO = 2` up, an 8-word fill is limited by the port's one word per `hclk_i`
cycle. A request behind another one waits for it; a refresh adds about
`(T_RP + T_RFC + T_RCD) / CLK_RATIO` cycles once every `T_REFI` memory cycles.

## AHB-Lite port

`arv_sdram_ahb_port` is an AHB-Lite subordinate on one request port, word address
`haddr_i[AW+1:2]` (the region decode is the fabric's):

- **Read** (byte, halfword, word): a one-word request issued in the data phase;
  `hreadyout_o` rises with the word. `hrdata_o` is the controller's read data flop.
- **Write**: a one-word request and its word (strobes from `hsize_i` and
  `haddr_i[1:0]`) offered in the data phase and taken together; `hreadyout_o` rises
  then. The write is posted: it reaches the device later, before any
  request accepted after it.
- Always OKAY. No privilege filtering.

`hresetn_i` resets the transfer state; `porst_n_i` (the controller's `hrst_n_i`) resets
one flop, set while a read word is owed. `hresetn_i` includes the power-on reset (it is
asserted whenever `porst_n_i` is): a power-on reset alone would leave a transfer waiting
for a word that never comes. A read left in flight by `hresetn_i` is dropped
when its word arrives, and no new read is issued before; writes are unaffected.

## Integration

- **Clocks**: `clk_mem_i` and `hclk_i` from the same PLL (or `hclk_i` divided from
  `clk_mem_i`). In the constraints, `clk_mem_i` is a generated clock of `hclk_i`
  (`-multiply_by CLK_RATIO`, or the reverse), so the crossings are analysed as
  synchronous paths; no `set_false_path`, no `set_max_delay`. The SDRAM clock pin is a
  third output of the same PLL with its own phase, declared as a generated clock on the
  pin, with `set_output_delay` / `set_input_delay` from tIS, tIH, tAC and tOH plus the
  board delays.
- **Pins**: every SDRAM output is a flop and `sdram_dq_i` is captured in a flop; map
  them to I/O-cell registers. The DQ tristate buffer is at the chip top, one per pin:
  `dq[i] = sdram_dq_oe_o[i] ? sdram_dq_o[i] : 'z`. The sixteen output-enable flops hold
  the same value: keep the synthesis tool from merging them (its duplicate-register
  removal), or they cannot all sit in their pins' I/O cells.
- **Clock gating**: neither clock may be gated while the device holds data (refresh).
- **Configuration**: the APB block on the peripheral bus (machine-mode access for
  writes), or `psel_i` tied low to keep the reset values. `STATUS` gives software the
  `init_done_o` state; a boot that cannot reach the SDRAM can tell a missing
  initialisation from a hang.
- **Ports**: one per cache side (I-cache fills, D-side fills and write buffer), one for
  the AHB port, one for a display or DMA requester.

## Verification

`sim/rtl_sim/` (Icarus by default): `./run <test> [-config <label>]`, `./run_all`
(regression configs), `./run_all -sweep` (every config in `bin/sim_configs.py`),
`./run_lint [-sweep]` (Verilator over `bin/rtl_configs.py`).

The bench (`bench/verilog/`) clocks both domains from one time base, delays the pins
by an I/O delay, clocks `sdram_model` (one per chip) from a phase-shifted SDRAM clock
and returns read data through a board delay. The model is a behavioural x16 SDR SDRAM
with a protocol and timing checker: every row and refresh timing above in cycles, the
initialisation order and wait, the refresh interval, input setup and hold in time,
DQ contention between the device and the controller, and a burst cut by a column
command. A scoreboard checks every read word against a shadow memory updated in
acceptance order, which is the controller's ordering guarantee.

| Test | What |
|---|---|
| `basic` | single words with every strobe pattern, every length incrementing, wrap lengths 2–16 from mid-block, then random traffic on every port |
| `write_stall` | a write burst whose data stops for four refresh intervals (refresh must stay on time), then random traffic with gaps in every write stream |
| `fill_latency` | the *Latency* table, each access just after a refresh with its row state prepared |
| `write_rate` | sustained single-word write rate from one port, one row and two banks, then read back |
| `reset_cycle` | power-on reset pulses between requests and in the middle of traffic: the device is initialised again and the next requests are served correctly |
| `addr_walk` | every word-address bit alone, single words and 16-word bursts (needs the model that stores every row) |
| `ahb_port` | pipelined AHB-Lite transfers of every size through `arv_sdram_ahb_port`, NONSEQ and SEQ, read-after-write, idle cycles, with random traffic on another port |
| `ahb_reset` | the AHB port's own `hresetn_i` pulsed at random during reads and writes while another port's write streams stall: no hang, and no completed read returns a word left in flight by a reset |
| `prog_init` | `AUTO_INIT = 0` with reset values unlike the device: a queued request waits and no command is issued before `CTRL.EN`; every register's reset value, the clamps at both ends, refused writes (no privilege, partial strobes); a slower, smaller part programmed and run with traffic; a re-initialisation under traffic with CL 3 → 2, `RD_LAT` − 1 and a longer RCD; every register written with alternating patterns; further re-initialisations changing each timing's parity and `RD_LAT`; the smallest geometry, with address bits above it ignored |
| `trunc` | the truncate hint on every request port: reads of 2–16 words, incrementing and wrapping, the hint raised after 0 .. len words (also while the read is queued), the read ends with `rlast_o` and no word follows; the port's next read at the earliest allowed cycle returns its full length; the same with the other ports' random traffic |

Configs (`bin/sim_configs.py`) cover `CLK_RATIO` 1–4 (one at a 7.4 ns memory period), 1–4
ports, two chips, the synchronous reset, a late SDRAM clock, a short refresh interval,
slow timings (the upper bits of every timing counter), a 4-word read FIFO against a
4:1 clock (the read credit limit binds), the full-size model, the AHB port, two chips on
a decoded chip select with `RANK_SEQ`, software programming (`prog_*`), and a CL 2 part
at a 29.5 ns period with `CLK_RATIO = 1` and long board delays (`slow_*`: the narrow range
of phases at `RD_LAT 2`, and the later, wider one at `RD_LAT 3`). Negative
configs must fail their checks for the run to pass: a capture point outside the read
window (`neg_ph4`, `neg_w9825_ph`, `neg_slow_pe14`, `neg_slow_rdl3`), a refresh interval beyond the device limit (`neg_refi`, refresh
starvation), a decoded chip select without `RANK_SEQ` (`neg_cs2_dec`), and a programmed
wrong `RD_LAT` or refresh interval (`neg_prog_rdlat`, `neg_prog_refi`).

Coverage: `./run_all -cov` builds every (config, test) pair under Verilator
(`bin/runcov`); the report covers `rtl/verilog/` and `arv_primitives`.
