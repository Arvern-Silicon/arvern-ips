<p align="center">
  <img src="../../arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="180">
</p>

# arv_cache

*Instruction and data caches for the aRVern core: AHB-Lite subordinates on the core's
two buses, filled through the request/burst port of `arv_sdram_controller` (or any
memory with its protocol).*

| At a glance | |
|---|---|
| Tops | `arv_icache` (instruction port), `arv_dcache` (data port) |
| Interfaces | AHB-Lite subordinate to the core; request/burst port to memory; APB4 registers |
| Geometry | 1 to 64 KB; 1, 2 or 4 ways; 8- or 16-word lines |
| Hits | no wait state (`HIT_MODE = "LATE"`), or one wait state from a register, mostly given back by micro-tags (`"REG"`) |
| Misses | critical word first, streaming fill, optional next-line prefetch; one miss at a time |
| Writes | write-through with a 4-entry write buffer; with `WRITE_BACK = 1`, write-back selected at run time (`CTRL.WB`) |
| RAMs | outside the cache, on its RAM port (SRAM macros or FPGA block RAM) |

Two tops share one core (`arv_cache_core`):

- `arv_icache` sits on the core's instruction port. It acts on the core's discard
  notice (a wrong-path fetch completes at once and fills nothing), on the FENCE.I
  invalidate pulse and on the snoop notices of the data side.
- `arv_dcache` sits on the core's data port. It is write-through with a write buffer;
  with `WRITE_BACK = 1` it can also run write-back with write-allocate, selected at run
  time (`CTRL.WB`).
  It snoops the debugger's stores for the instruction cache, serves uncached windows
  and a non-allocating manager class, and answers the core's FENCE.I clean handshake.

Both tops have hits from the tag compare (`HIT_MODE = "LATE"`, no wait state) or registered
(`"REG"`, `HREADYOUT` from a flop: one wait state, none on a micro-tag hit with
`MICROTAG_N` micro-tags); a streaming fill buffer and an optional next-line prefetch;
1, 2 or 4 ways (pseudo-LRU, per-way lock), lines of 8 or 16 words, 1 to 64 KB, an uncached alias bit, an APB4 register block (enable, invalidate-all, range
maintenance, counters, a capability word, a performance-event output for the core's
`hpm_platform_events_i`, privilege delegation). Tag, valid, dirty and replacement
state are flops; the tag and data RAMs are outside the cache, on its RAM port (SRAM
macros or FPGA block RAM; `bench/verilog/arv_cache_ram.v` is a behavioural model of them).

Out of scope: coherence with managers that bypass the data cache (software maintenance
covers them), cache-management instructions (Zicbom / Zicbop), parity / ECC, and more
than one outstanding miss.

---

## How a cache works

<details>
<summary>New to caches? Why a processor needs one</summary>

A core can fetch an instruction and load a word every cycle, but a large memory such
as an SDRAM takes several cycles to return the first word of a request. Without a
cache the core would wait on nearly every access. A cache is a small, fast memory
next to the core that keeps copies of recently used parts of memory. It works because
programs are predictable:

- **Temporal locality:** a word used now is likely to be used again soon (the
  instructions of a loop, a counter).
- **Spatial locality:** the words next to it are likely to be used soon (the next
  instruction, the next element of an array).

So a cache copies memory in whole *lines* (32 or 64 bytes in arv_cache), not single
words, and keeps the lines used most recently.

</details>

Every access asks one question: is the line holding this address in the cache? The
address answers most of it by itself. It splits into three fields:

- **offset**: the byte inside the line (the low bits: 5 for 8-word lines);
- **index**: the *set* the line must live in (the next bits);
- **tag**: the remaining bits, stored with the line to tell which part of memory it
  holds.

A set holds `WAYS` lines. On each access the cache reads the one set the index names
and compares the tag of each of its ways with the address's tag, all at once. A valid
way with a matching tag is a **hit**. Otherwise it is a **miss**: the cache picks a way
of the set (the *victim*), reads the whole line from memory into it and writes its tag.

![Animation of a cache lookup: the address splits into tag, index and offset; one set is read and its tags compared; a hit returns the word, a miss evicts a victim and fills the line, critical word first](anim/cache_lookup.gif "interactive:cache-lookup")

*On the [documentation website](https://arvern-silicon.com/docs/ips/arv_cache/) this animation is interactive: step through it, change
the number of ways, or load your own addresses.*

More ways cost more tag comparators and a wider way mux on the hit path, but give
fewer *conflict misses*: lines whose addresses share an index evict each other, even
while the rest of the cache is empty. In a direct-mapped cache (one way), two such lines
used in turn miss every time; with two ways both stay. The animation shows both cases.

How arv_cache applies these ideas:

| Idea | In arv_cache | See |
|---|---|---|
| Address split | `SETS = SIZE_KB × 1024 / (4 × LINE_WORDS × WAYS)`, `TAG_W = ADDR_W − log2(SETS) − log2(LINE_WORDS) − 2` | [Cache memories](#cache-memories) |
| Victim | an invalid way first, then pseudo-LRU (one bit per set for 2 ways, a 3-bit tree for 4); never a locked way | [Misses](#misses) |
| Fill | critical word first; the access completes in the cycle after its word arrives, and the line fills behind it | [Streaming fill](#streaming-fill-featfs_en--1) |
| Hit time | the tag compare drives `HREADYOUT`: no wait state (`"LATE"`), or one from a register (`"REG"`), mostly given back by micro-tags | [Hits](#hits) |
| Writes | through a write buffer, or write-back with dirty bits (`WRITE_BACK = 1`, `CTRL.WB`) | [Data side](#data-side) |

> [!TIP]
> On real software, `CNT_ACC` counts the read accesses, `CNT_MISS` the line fills and
> `CNT_FILL_CYC` the read stall cycles (see [Registers](#registers)): the read hits are
> about `CNT_ACC − CNT_MISS` (with write-back, store-allocate fills count in `CNT_MISS`
> too).

## Parameters

| Parameter | Top | Default | Range | Meaning |
|---|---|---|---|---|
| `SIZE_KB` | both | `16` | 1–64 (power of 2) | Capacity. Sets = `SIZE_KB`·1024 / (4·`LINE_WORDS`·`WAYS`), at least 2. |
| `WAYS` | both | `2` | 1, 2, 4 | Associativity. 2: one LRU bit per set; 4: tree pseudo-LRU (3 bits per set). |
| `LINE_WORDS` | both | `8` | 8, 16 | Words per line (32 or 64 bytes). |
| `ADDR_W` | both | `32` | 16–32 | Address bits compared in the tags (the cached range is `2^ADDR_W` bytes). |
| `UC_ALIAS_BIT` | both | `-1` | −1, 0..31 | `HADDR` bit that marks the uncached alias of the cached region (−1: none). The bit is cleared towards memory. |
| `SU_MODE_EN` | both | `1` | 0, 1 | `0` for an M-only core: every APB access is a machine access and `MDELEG` is a constant. |
| `ASYNC_RST_EN` | both | `1` | 0, 1 | Reset style: `1` asynchronous active-low, `0` synchronous. |
| `PREFETCH` | both | `0` | 0, 1 | `1`: next-line prefetch into the cache (*Prefetch*), enabled at run time by `FEAT.PF_EN` (reset 1); it needs streaming fills (`FEAT.FS_EN = 1`). |
| `HIT_MODE` | both | `"LATE"` | `"LATE"`, `"REG"` | Hit timing (*Hits*). |
| `MICROTAG_N` | both | `0` | 0, 8, 16 | Micro-tags with `HIT_MODE = "REG"` (0: every read hit takes its wait state); ignored with `"LATE"`. |
| `FETCH_HMASTER` | I | `4'h0` | 4 bits | `HMASTER` of the core's instruction port: the discard notice applies to its transfers only. |
| `WRITE_BACK` | D | `0` | 0, 1 | `1`: write-back capable (dirty bits, write-back buffer, WFI clean); `CTRL.WB` selects write-back at run time, reset write-through. |
| `UC_WINDOWS` | D | `2` | 0–4 | Run-time uncached windows (`WIN[n]`). |
| `SNOOP_HMASTER`, `SNOOP_HMASTER_MASK` | D | `4'h9`, `4'hF` | 4 bits each | Managers whose stores are snooped for the instruction cache (the debugger's system bus access). |
| `NOALLOC_HMASTER`, `NOALLOC_HMASTER_MASK` | D | `4'h0`, `4'h0` | 4 bits each | Managers served without allocating and not snooped (a DMA on the data bus); mask 0: none (*Snoop and the debugger*). |

A value outside these ranges stops simulation and lint elaboration (checks inside
`translate_off`), with three exceptions that are not checked: the upper bound of
`SIZE_KB` (only the set count is tested: a power of two, at least 2), `UC_ALIAS_BIT`
below −1 (taken as −1) and `SU_MODE_EN`.

Choosing the build options:

- `SIZE_KB`, `WAYS`: the largest RAM the system affords; 2 ways unless the RAM count
  or the hit path's way mux does not fit (1), or the workload thrashes 2 ways (4).
- `LINE_WORDS`: 8; 16 when the memory's first-word latency is long against a burst
  and the code or data runs sequentially.
- `HIT_MODE`, `MICROTAG_N`: `"LATE"` unless the hit path does not close timing. The
  path runs from the RAM output through the tag compare to `hreadyout_o` and on
  through the manager's response to its next address in the same cycle (on the aRVern
  core, the data port's `HREADYOUT` reaches the instruction fetch address). `"REG"`
  takes it off the RAM; micro-tags (8, or 16 for code or data with more hot lines)
  give back most of the wait states.
- `PREFETCH`: 1 for code or data that runs sequentially through memory with a long
  latency, when the prefetch candidate's logic closes timing.
- `WRITE_BACK`: 1 when stores to the same lines dominate the memory traffic and
  software selects write-back (`CTRL.WB`); it adds the dirty-line logic to the D-cache
  outputs.
- Park yield is built in every `"LATE"` D-cache (`FEAT.PY_EN`, reset 1).

Every option changes logic depth, never behaviour seen by software,
except where the table says so; the integrator checks the result with static timing
analysis for the target technology.

## Ports

| Group | Signals |
|---|---|
| Clock and resets | `hclk_i` (free-running, or gated with `hclk_en_o`), `hrst_n_i` (hart / system reset: the AHB side, the registers, valid and replacement state), `porst_n_i` (power-on reset: memory-port bookkeeping, write buffer, dirty bits, write-back and parked-store buffers). `hrst_n_i` is released synchronously to `hclk_i`; asserted without `porst_n_i` (a warm reset), it is asserted synchronously too, as `arv_reset_gen` does: logic in its domain enables the power-on-reset dirty state, and an asynchronous warm reset could clear a dirty bit without its write-back |
| Clock request | `hclk_en_o`: 1 in every cycle whose clock edge the cache needs: an address phase presented to it, a transfer, fill, drain, write-back, maintenance walk or prefetch in progress, an APB access, the cycle after a pulse it drives (snoop, `hpm_event_o`) and (I-cache) the cycle of an invalidate or snoop pulse it receives. The cache's own clock may be gated with it (a latch clock gate), and an architectural clock gate in front of other logic may use it. A synchronous-reset build (`ASYNC_RST_EN = 0`) needs its clock while a reset is asserted |
| AHB-Lite subordinate | `hsel_i`, `haddr_i[31:0]`, `htrans_i`, `hsize_i`, `hwrite_i` (the I-cache answers a write with the two-cycle ERROR response), `hprot_i`, `hmaster_i[3:0]`, `hwdata_i`, `hready_i`, `hreadyout_o`, `hrdata_o`, `hresp_o` |
| Memory port | `mreq_valid_o` / `mreq_ready_i`, `mreq_addr_o[ADDR_W-3:0]` (word), `mreq_len_o[4:0]` (0 = 16), `mreq_write_o`, `mreq_wrap_o`; `mwvalid_o` / `mwready_i`, `mwdata_o`, `mwstrb_o`; `mrvalid_i`, `mrdata_i`, `mrlast_i`, `mrerr_i`; `mrtrunc_o` (truncate hint) |
| Cache memories | `tag_en_o[WAYS-1:0]`, `tag_we_o[WAYS-1:0]`, `tag_addr_o`, `tag_wdata_o`, `tag_rdata_i[WAYS*TAG_W-1:0]`; `data_en_o[WAYS-1:0]`, `data_we_o[WAYS*4-1:0]`, `data_addr_o`, `data_wdata_o[31:0]`, `data_rdata_i[WAYS*32-1:0]` (see [Cache memories](#cache-memories)) |
| APB4 completer | `psel_i`, `penable_i`, `paddr_i[7:0]`, `pwrite_i`, `pwdata_i`, `pstrb_i`, `pprot_i`, `psmode_i`, `pready_o`, `prdata_o`, `pslverr_o`; PCLK is HCLK |
| Performance event | `hpm_event_o`: the event `CTRL.HPM_SEL` selects, from a flop |
| I-cache sideband | `cache_inst_discard_i`, `cache_inst_inval_i` (from the core); `snoop_valid_i`, `snoop_addr_i[31:0]` (from the D-cache) |
| D-cache sideband | `wbuf_empty_o` (to the core's `cache_data_wbuf_empty_i`), `clean_req_i` / `clean_ack_o` (from / to the core's `cache_data_clean_req_o` / `cache_data_clean_ack_i`), `wfi_clean_i` (from the core's `cache_data_wfi_clean_o`; write-back builds), `snoop_valid_o`, `snoop_addr_o[31:0]` (to the I-cache), `late_err_o` |

`late_err_o` is the tie-off of a write error: the memory port has no write response,
so it is always 0 (the register fields exist for back ends that would add one).

## Cache memories

The tag and data RAMs are not part of the cache: the integrator places them next to
it, on the RAM port. Per way, one tag RAM (`SETS` words of `TAG_W` bits) and one data
RAM (`SETS × LINE_WORDS` words of 32 bits, byte write enables), with

- `SETS = SIZE_KB × 1024 / (4 × LINE_WORDS × WAYS)`,
- `TAG_W = ADDR_W − log2(SETS) − log2(LINE_WORDS) − 2`,
- `tag_addr_o` = the set (`log2(SETS)` bits), `data_addr_o` = {set, word}
  (`log2(SETS × LINE_WORDS)` bits).

Every way's RAM of a kind shares the address and the write data; each has its own
enable (`tag_en_o[w]`, `data_en_o[w]`). A read enables every way; a write enables only
the way written (`tag_we_o[w]`, or `data_we_o[4w+3:4w]` per byte), the others are not
enabled. Read data are concatenated by way (way 0 in the low bits).

Each RAM must be a single-port synchronous RAM that

- reads in one cycle: address and enable in a cycle, data on the output in the next
  one;
- holds its output while it is not enabled: a cycle without the way's enable leaves
  the last value on the output.

After a write, the written way's output may be anything (the old value, the written
data, or undefined) until the way is read again: the cache never uses it. The second
property (an output held while disabled) is needed in every hit mode (`REG` also uses an output held over several idle
cycles); a RAM that does not hold its output while disabled needs a
holding register in front of `*_rdata_i`.
A RAM that powers up with an unknown content needs no initialisation: valid bits
are flops, reset with `hrst_n_i`.

In the `LATE` hit mode, `tag_rdata_i` and `data_rdata_i` reach `hreadyout_o` and
`hrdata_o` in the same cycle, through the tag compare and the way select: the RAM's
clock-to-output, about `log2(TAG_W) + log2(WAYS) + 3` gate levels and the
manager's input path share the cycle.

`bench/verilog/arv_cache_ram.v` models one cache's RAMs with these properties
(same port names, inputs and outputs swapped); FPGA tools infer block RAM from it.

## The memory port

The memory port follows the protocol of `arv_sdram_controller`'s request ports. A
request is held, unchanged,
until accepted. A read returns its words in order, without back-pressure, the last
with `mrlast_i`; a write's first word goes with the request and the others follow on
`mwvalid_o` / `mwready_i`. The caches issue:

| Request | Shape |
|---|---|
| Line fill | `LINE_WORDS` words, wrapping, from the requested word (critical word first) |
| Uncached read | 1 word |
| Write-buffer drain | 1 word with its strobes |
| Write-back of a line (D, write-back) | `LINE_WORDS` words, incrementing from the line's first word, all strobes |
| Prefetch (`PREFETCH`) | `LINE_WORDS` words, incrementing from the next line's first word |

A read word never reaches `hrdata_o` or `hreadyout_o` in its arrival cycle: a transfer
waiting for it completes in the next cycle, from a register.

What the caches rely on from the back end, and what they leave unused:

- **Ordering:** a read returns the data of every write accepted before it (on any
  port). Nothing else: the caches assume no order between their reads and another
  port's.
- **One read at a time:** each cache has at most one read outstanding; it issues no
  read while words of an earlier one are owed. Back-to-back requests, which the port
  allows, are not used.
- **Held until accepted:** a request, once offered, stays on the port unchanged until
  accepted, across a hart reset too (a copy of its fields is kept on the power-on
  reset). Each cache counts the read words still owed on the power-on reset: after a
  hart reset it drops them, up to the last, before issuing a new read. A write-back
  buffer's words are on the power-on reset too and are always delivered.
- **Truncate hint:** a cache that abandons a read still owed words (a fill killed by an
  invalidation, a walk or a discard after its requested word, a discarded fill or
  uncached read, a hart reset) raises `mrtrunc_o` until the read's last word
  (`mrlast_i`), and drops the words that still arrive. It counts the words to
  `mrlast_i`: a back end that ignores the hint returns them all. The hint is low for a
  cycle before the cache's next read.
- **One word per read beat** (32-bit `mrdata_i`).
- **Initialisation:** a request before the back end is ready just waits; the caches do
  not see its status (software reads it from the back end, `STATUS.INIT_DONE` of
  `arv_sdram_controller`).

## Hits

Address phase: the index addresses every way's tag and data RAM; the request is
registered. Data phase, per way: valid and tag compare; the word through a one-hot
way mux.

- `LATE`: `hreadyout_o` is the tag compare; a hit completes with no wait state.
- `REG`: `hreadyout_o` is always a flop output. A read hit takes one wait state: the
  tag compare is registered, then the read completes as a hit with the held RAM output
  (and, D side, any parked bytes) or starts the miss. A D-side store completes from
  flops (write buffer not full, no parked word).
- `REG` with micro-tags (`MICROTAG_N` > 0): the address-phase `HADDR` of a read is
  also compared with `MICROTAG_N` registered {line, way} entries; on a match the read
  completes with no wait state, `hreadyout_o` from that flop and the way from the
  entry. A read hit without a match enters its line in a micro-tag (round-robin). An
  invalidation clears every micro-tag; a line replacement clears the one naming the
  victim.

The choice is a timing trade-off. In `LATE` mode one cycle holds the RAM's
clock-to-output, the tag compare, `hreadyout_o` and the manager's use of it for its
next address. `REG` cuts that path at a flop and pays a wait state on every read hit;
micro-tags give it back for the lines in use, as long as they fit in `MICROTAG_N`
entries.

![Animation of hit timing: a loop of loads that all hit; with LATE every load takes one cycle, with REG every load takes a wait state, and with micro-tags the wait state disappears once the loop's lines are in the micro-tags](anim/hit_timing.gif "interactive:hit-timing")

*On the [documentation website](https://arvern-silicon.com/docs/ips/arv_cache/) this animation is interactive: compare the four hit
modes on three workloads.*

`REG` requires RAMs whose outputs hold while not read (see
[Cache memories](#cache-memories)).

An uncached access (cache disabled, alias bit, `WIN[n]`) never hits, even when the
line is resident.

## Misses

One miss at a time. With streaming fills (`FEAT.FS_EN = 1`, the reset value) the
transfer completes with its own word and the line fills behind it (*Streaming fill*
below); with `FEAT.FS_EN = 0` it waits for the whole line.

1. The D-side waits for the write buffer to drain, so a later load always sees earlier
   stores.
2. The victim: an invalid way first, then the pseudo-LRU choice; a locked way is never
   a victim (at a tree node whose side is fully locked the other side is taken). With
   every way locked a miss is served uncached.
3. Write-back mode, dirty victim: the line is copied into the one-line write-back
   buffer (`LINE_WORDS` + 1 cycles); the fill request goes first, the write-back after.
4. Fill: every word is written into the data RAM as it arrives; tag and valid with the
   last word. A word with `mrerr_i` leaves the line invalid and the transfer ends with
   ERROR if it was the requested word.
5. The requested word is read back from the RAM and the transfer completes
   (`FEAT.FS_EN = 0`).

The victim is invalid from the fill request's acceptance: an invalidation of its set
from then on keeps the new line invalid.

### Streaming fill (`FEAT.FS_EN = 1`)

The words of a line fill arrive into a one-line fill buffer, each marked as it
arrives. Each word is also written into the data RAM in its arrival cycle when the
RAM is not read in that cycle, otherwise later, in a cycle without a read; the tag and
the valid bit are written once every word is in the RAM (the line is *committed*).

- The missed transfer completes in the cycle after its word arrives (ERROR if that
  word came with `mrerr_i`).
- During the fill, an access to the line being filled completes from the buffer once
  its word has arrived; an access to another resident line completes as a hit; a
  miss waits until the line is committed (one fill at a time). A D-side store to the
  line being filled waits for the commit.
- A word with `mrerr_i` is never marked: the line is not committed, and an access to
  that word waits for the end of the fill and misses again.
- An invalidation reaching the line being filled (`INV_ALL`, FENCE.I, a snoop or a
  maintenance command on its set) or a hart reset ends the buffer at once: nothing more
  is served from it, the line is not committed, an access waiting on it misses again.
- The line is made the most recently used when its fill starts; a read served from the
  buffer updates the replacement state as a hit does, and never enters a micro-tag.
- An uncached access and the next miss start once the line is committed. A
  maintenance walk runs alongside; one that invalidates the line's set ends the
  buffer. A fill for a write-back store's allocation is a blocking fill.
- The commit writes the tag, and the valid bit is set in the next cycle, so the valid
  bits depend on no address-phase signal (the commit itself waits for a cycle without
  an address phase). A miss waiting for the commit starts one cycle later, and a
  transfer on the line (a store waiting for the commit, a word not yet arrived) reads
  the tags again after the buffer ends; an invalidation in the commit cycle leaves the
  line invalid, one in the next cycle clears the bit after it is set.
  `STATUS.FILL_BUSY` and the clock request stay 1 until the bit is set.

Every transfer returns the same data and response as with `FEAT.FS_EN = 0`; only the
number of wait states differs. Writing `FEAT.FS_EN = 0` makes every later fill
blocking.

### Discard (I)

While its own data phase is a fetch (`hmaster_i` = `FETCH_HMASTER`), the I-cache acts on
`cache_inst_discard_i`: the transfer completes at once (data don't care, OKAY); a notice that
arrives while the cache replaces a line or answers an ERROR completes it one cycle later, with that
response. A fill
request not yet offered is withdrawn; one already offered is held until accepted, and
its words are then dropped without evicting anything; a fill in flight drops its
remaining words and the line stays invalid. With streaming fills this applies only
to the fetch that started the fill, before its word has arrived: once that word has
arrived the fill no longer belongs to a transfer, and a later discarded fetch (even one
waiting for a word of that fill) just completes while the fill goes on.
A discarded fetch of a resident line may or may not update the replacement state.

### Prefetch (`PREFETCH = 1`, `FEAT.PF_EN`)

The prefetch fills line L+1 into the cache itself, through the fill buffer
(*Streaming fill*). A candidate L+1 is set by a cached read miss on L filled through
the buffer, and by the first access to a line of the prefetch table (the last two lines
prefetched; the access removes it from the table). On the I side a miss sets one only
when L follows the line of the previous fill through the buffer, or the last prefetched
line used: straight-line code, not a jump, whose next line is seldom needed and would evict code that is (the D side
prefetches after every miss: data that misses is often followed by its next line).
Two candidates wait, oldest first; a third replaces the younger, and one already
waiting is not added again.

1. The oldest candidate's tags are read in a cycle without an address phase, a store
   in its data phase or a commit. A resident line is dropped; otherwise the result
   stands until a tag of that set is written.
2. The fill starts once the fill buffer is free and the port is free as for a miss
   (D: write buffer empty, no parked word; nothing owed), with no store and no transfer
   on the line in its address or data phase, and (micro-tags) no address phase on
   the line's set. The victim is chosen as for a miss and invalidated, together with
   any micro-tag naming it; the line becomes the most recently used, and the request is
   offered.
3. From then on it is a streaming fill without a transfer: an access to the line takes
   its words from the buffer, a store to it waits for the commit, a miss waits for the
   buffer to end. A word with `mrerr_i` or an invalidation of the set leaves the line
   uncommitted, with no response to anyone. A discard notice never ends it: a
   discarded fetch waiting for one of its words just completes.

A candidate is dropped when the cache or `FEAT.FS_EN` is disabled, every way is locked,
the victim is dirty (write-back), the line lies past the top of the `ADDR_W` space or
in the uncached alias, or it overlaps an enabled uncached window. Prefetch fills are not
counted in `CNT_MISS` nor in the fill event; `CNT_PF` counts them and `CNT_PF_USE`
the first uses of table lines (`HPM_SEL` 5 and 6 give the same events), so software can
measure how well the prefetch works for an application and set `PF_EN`.

## Data side

<details>
<summary>Write-through or write-back?</summary>

A store has to reach memory eventually; the policy decides when. **Write-through**
sends every store to memory: memory always holds the latest data, but every store
costs a memory request, and a burst of stores waits on the write buffer.
**Write-back** keeps stores in the cache and marks the line *dirty*; the line goes to
memory only when it is evicted or cleaned, as one burst. It wins when the same lines
are stored to again and again, and loses when each word is stored once: a store miss
first reads the line it is about to overwrite (*write-allocate*).

</details>

![Animation of the two write policies: stores go through a 4-entry write buffer to memory one word at a time in write-through mode; in write-back mode they mark the cached line dirty, and dirty lines are written back as bursts on eviction or clean](anim/write_policy.gif "interactive:write-policy")

*On the [documentation website](https://arvern-silicon.com/docs/ips/arv_cache/) this animation is interactive: switch the policy and
the memory latency, and compare time and memory traffic.*

### Write buffer and write-through

Four entries {word address, data, strobes}, drained in order as single-word
writes. A store to the word of the youngest entry merges into it (not into the head,
which may be on the port, and never for a snooped store); a store to a full buffer
waits. In write-through mode every store enters the buffer; a store hit also writes the
line through a parked word. In `LATE` mode it is written into the data RAM in the
next cycle, taking the RAM from a load's read if need be (that load reads again, two
wait states); with `FEAT.PY_EN = 1` (park yield) it waits for a cycle without
a load's RAM read, or until the next store's data phase. A load of the parked word
takes its bytes meanwhile.

`wbuf_empty_o` (flops) is 0 from the cycle after a buffered store's data phase until
the buffer is empty, no line copy or write-back is buffered and no maintenance walk is
in progress or pending.

### Write-back

Write-back mode needs `WRITE_BACK = 1` and `CTRL.WB = 1`.

- A store hit writes the line (parked word) and sets its dirty bit. A store miss
  allocates the line (a fill, as for a load), then writes it. If the fill fails, the
  store goes to the write buffer instead (stores never answer ERROR).
- Uncached stores, stores with every way locked, and snooped stores go through the
  write buffer; a snooped store that hits also updates the line (it is written through,
  so a debugger patch reaches memory).
- Every maintenance operation walks its sets. In each set the dirty lines are written
  back one by one; invalidate and flush then clear every way of the set. Invalidate
  therefore loses no data. `CTRL.INV_ALL` is the same walk. A transfer that arrives
  meanwhile waits, then reads its tag and word again; between two sets (or once a
  line's copy has started) the walk lets one waiting cached transfer through, so a
  long walk does not hold the core (at most once per set after copies only, so that a
  stream of stores to the walked set cannot hold the walk there). An uncached transfer waits for the end of the walk,
  and nothing is let through while an `INV_ALL` or a hart-reset write-back waits for
  the walker (a transfer already let through completes first). A store let through to a set already walked leaves its line dirty
  (it comes after the command).
- With no line made dirty since the last whole-cache walk and no write-back store in
  progress, a whole-cache invalidation (`INV_ALL`, or `MAINT_CMD` invalidate or flush
  over every set) clears every line at once, as in a write-through build, and a clean
  does nothing.
- A walk is done (`STATUS.MAINT_BUSY` falls) once its last line written back has left
  the write-back buffer: the memory port has taken every word of it.
- FENCE.I: on `clean_req_i` the cache writes every dirty line back (a whole-cache clean
  holding the AHB side, skipped when no line was made dirty since the last whole-cache
  walk), then raises
  `clean_ack_o` until the request falls. A write-through build answers at once
  (`clean_ack_o` = `clean_req_i`).
- WFI clean (write-back builds, `FEAT.WC_EN = 1`, reset 0): while `wfi_clean_i` is high
  (the core sleeps in WFI with its buses drained) and a line may be dirty, the cache
  runs a whole-cache clean walk: it writes the dirty lines back and keeps them valid.
  It lets transfers through between sets like the other walks, and stops at the next
  set boundary once `wfi_clean_i` falls or `WC_EN` is cleared; the sets it did not reach
  stay dirty, and the next sleep starts again from the first set. `STATUS.MAINT_BUSY`
  reads 1 while it runs. A `MAINT_CMD` written then (software did not start this walk)
  is not ignored: it waits, the walk stops at the next set boundary, and the command
  runs; `MAINT_BUSY` reads 1 until it is done. The cache keeps its clock request
  (`hclk_en_o`) up while a clean is wanted. It trades memory
  traffic during the sleep for fewer write-backs later (evictions, a flush before a
  power-down): software chooses with `WC_EN`.
- After a hart reset every line is invalid but dirty lines are kept: when one may
  exist, the walker first writes them all back, holding the AHB side.
- Switching `CTRL.WB` from 1 to 0 needs a clean first; so does disabling the cache.

### Uncached regions

- The alias bit (`UC_ALIAS_BIT`): the SoC maps the cached region a second time with
  that bit set.
- `WIN[n]` (`UC_WINDOWS` > 0): an aligned power-of-two block, compared on the
  address-phase `HADDR`, enabled per window.

An uncached load is a one-word read after the write buffer drains (it completes the
cycle after its word arrives); an uncached store
goes through the write buffer like any store. Software must not keep a modified copy
of a line it also accesses uncached.

### Snoop and the debugger

An access from a manager matching `SNOOP_HMASTER` under `SNOOP_HMASTER_MASK` never
allocates: a load hit is served from the line, a load miss is a one-word read; a store
hit updates the line, a store miss goes to the write buffer only. For every such store
`snoop_valid_o` / `snoop_addr_o` pulse for one cycle when the store reaches the memory
port, so that the I-cache invalidates the set holding that address.

An access from a manager matching `NOALLOC_HMASTER` under `NOALLOC_HMASTER_MASK` (a
DMA on the data bus) is served the same way, without the snoop pulse: it never
allocates and its stores reach memory, so its traffic neither evicts the core's lines
nor waits for a fill. `SNOOP_HMASTER` takes precedence when both match. With the mask
0 (the default) there is no such class.

The default `SNOOP_HMASTER = 4'h9` (mask `4'hF`) matches the reference integrations. The
aRVern core flags its Debug Module's system-bus accesses on the one-bit `data_hmaster_o`;
the fabric places that bit on `HMASTER` bit 3 (tag `4'h8`, set by `M_HMASTER_TAG` /
`M_NX_HMASTER_TAG` of `ahb_interconnect`) beside the data port's manager ID 1 (the
fabric's default numbering), so a debugger access carries `4'h8 | 4'h1`. With another manager ID on the data port, set `SNOOP_HMASTER` to
that ID ORed with `4'h8`, or `SNOOP_HMASTER_MASK` to `4'h8` when no other manager sets
bit 3.

## Registers

APB, word offsets; unmapped offsets read 0 and ignore writes.

| Offset | Register | Fields |
|---|---|---|
| 0x00 | `CTRL` | [0] `EN`; [1] `INV_ALL` (write 1: every line invalid, reads 0); [2] `WB` (`WRITE_BACK = 1`: write-back); [6:4] `HPM_SEL`; [7] `FREEZE` (1: every counter holds) |
| 0x04 | `STATUS` | [0] `WBUF_EMPTY` (D); [1] `FILL_BUSY`; [2] `MAINT_BUSY`; [3] `LATE_ERR` (D, write 1 clears; reads 0 in this implementation, see `late_err_o`) |
| 0x08 | `ERR_ADDR` | D: address of the first failed buffered write (reads 0 in this implementation, see `late_err_o`) |
| 0x0C | `MDELEG` | [1:0] minimum privilege for writes, [3:2] for reads (0 user, 1 supervisor, 3 machine; 2 reads as 3), [8] `RESP`: 1 = a denied access answers PSLVERR, 0 = it is ignored (reads 0). Readable and writable from M-mode only; reset M-only with PSLVERR. A constant when `SU_MODE_EN = 0` |
| 0x10 | `MAINT_ADDR` | range start (byte address) |
| 0x14 | `MAINT_SIZE` | range length in bytes |
| 0x18 | `MAINT_CMD` | [1:0] 1 invalidate, 2 clean, 3 flush (0: the write is ignored, whatever `[2]` holds); [2] the whole cache. A write starts it; `STATUS.MAINT_BUSY` until done (the last write-back taken by the memory port); a command written while busy is ignored, except during a WFI clean (it then waits and runs) |
| 0x1C | `LOCK` | [`WAYS`−1:0] per-way lock (`WAYS` > 1) |
| 0x20 | `CNT_ACC` | read accesses completed |
| 0x24 | `CNT_MISS` | line fills from memory started |
| 0x28 | `CNT_FILL_CYC` | read stall cycles: every cycle a read transfer waits, except the hit's own wait state (`HIT_MODE` `"REG"`): a fill or an uncached read, and also the write buffer draining before a fill, a write-back, a maintenance walk, the memory port busy with the other side, a re-read after a parked store |
| 0x2C | `CNT_WBUF_STALL` | D: cycles a store waits for the write buffer: the buffer full, or (`HIT_MODE` `"REG"`) the parked store word written first; a store whose allocation failed, the buffer full |
| 0x30 | `FEAT` | per-feature run-time enables, each present only in a build with its feature (otherwise reads 0, writes ignored): [0] `FS_EN`: streaming fills. A change takes effect at the next miss; a fill in progress completes as it started. [1] `PY_EN` (D, `HIT_MODE = "LATE"`): a parked store word yields the data RAM to loads; takes effect at once. [2] `PF_EN` (`PREFETCH = 1`): next-line prefetch; 0 drops the candidates, a prefetch fill in progress completes. [3] `WC_EN` (D, write-back builds, reset 0): clean the dirty lines while the core sleeps in WFI ([Write-back](#write-back)). |
| 0x34 | `CNT_PF` | `PREFETCH`: prefetch fills started |
| 0x38 | `CNT_PF_USE` | `PREFETCH`: first accesses to a line of the prefetch table (a prefetched line used while still among the last two prefetched; an access that misses does not count) |
| 0x3C | `CAP` | read-only build description: [0] D-cache; [2:1] log2 `WAYS`; [4:3] log2 `LINE_WORDS` − 2; [7:5] log2 `SIZE_KB`; [9:8] hits (0 `LATE`, 1 `REG` with micro-tags, 2 `REG` without); [11:10] log2 `MICROTAG_N` − 2 (with micro-tags, else 0); [13:12] write-back (0 none, 2 `WRITE_BACK = 1`; 1 not used); [16:14] `UC_WINDOWS`; [17] `PREFETCH`; [18] park yield present (D, `LATE`); [19] uncached alias bit present; [20] WFI clean (`FEAT.WC_EN`) present |
| 0x40 + 8n | `WIN[n].BASE` | D: an address inside window n |
| 0x44 + 8n | `WIN[n].CFG` | D: [0] enable, [12:8] size as a power of two in bytes (2–31; below 2 reads 2) |
| 0x60 | `CNT_WB` | D, write-back builds: line write-backs started (walks and evictions) |

Every register honours `PSTRB`: a write changes only the byte lanes its strobes mark, and a write
with no strobe changes nothing. The counters are 32 bits; a write to one (any strobe) clears it. Reset: disabled (every access
uncached, nothing allocates), every line invalid, `LOCK = 0`, `WB = 0`,
`HPM_SEL = 0`, `FREEZE = 0`, windows disabled, `FEAT` = every present feature on except `WC_EN`
(`FS_EN`, `PY_EN`, `PF_EN` = 1). Every register is on `hrst_n_i`, so a hart or warm reset
(`ndmreset`, for example) also returns `CTRL.EN`, `FEAT`, `LOCK`, `WIN`, `MDELEG` and the
counters to their reset values: the cache comes out of it disabled, and software enables it
again. `FEAT` is separate from `CTRL` so that software writing `CTRL` whole keeps
the features as they are.

Disabling the cache (`CTRL.EN = 0`) keeps its lines. While it is disabled, stores go to
memory without updating them, so software invalidates the cache (`CTRL.INV_ALL` or a
maintenance command) before enabling it again, unless no store reached a cached address
in between.

Maintenance: invalidate, clean and flush act on every set the range touches (all ways
of each set), one set per cycle at least; a range covering every set, or the whole
cache, also runs over all sets (a write-through build, or a write-back one with
nothing dirty, clears them in one cycle). In a
write-through cache clean does nothing and flush is invalidate.

### Performance event

| `HPM_SEL` | I-cache | D-cache | Kind |
|---|---|---|---|
| 0 | fill from memory started | fill from memory started | pulse |
| 1 | read access completed | read access completed | pulse |
| 2 | read stall cycles (as `CNT_FILL_CYC`) | read stall cycles (as `CNT_FILL_CYC`) | level |
| 3 | discarded fetch | store wait cycles (write buffer) | pulse / level |
| 4 | uncached access | uncached access | pulse |
| 5 | prefetch fill started (`PREFETCH`, else 0) | prefetch fill started (`PREFETCH`, else 0) | pulse |
| 6 | first use of a prefetched line (as `CNT_PF_USE`) | first use of a prefetched line (as `CNT_PF_USE`) | pulse |
| 7 | 0 | line write-back started (write-back builds, else 0) | pulse |

The core counts one per cycle its `hpm_platform_events_i` input is 1, so a pulse
counts events and a level counts cycles; one cache uses one input.

## Integration with the aRVern core

Build the core with `CACHE_IF_EN = 1` (see the core's integration guide, cache
sideband). Connect:

| Core | Cache |
|---|---|
| `cache_inst_discard_o` | `arv_icache.cache_inst_discard_i` |
| `cache_inst_inval_o` | `arv_icache.cache_inst_inval_i` |
| `cache_data_wbuf_empty_i` | `arv_dcache.wbuf_empty_o` |
| `cache_data_clean_req_o` / `cache_data_clean_ack_i` | `arv_dcache.clean_req_i` / `clean_ack_o` |
| `cache_data_wfi_clean_o` | `arv_dcache.wfi_clean_i` (tie 0 when unused: no WFI clean) |
| `hpm_platform_events_i[k]` | `hpm_event_o` of either cache (optional) |

and `arv_dcache.snoop_valid_o` / `snoop_addr_o` to the I-cache's `snoop_valid_i` /
`snoop_addr_i`. Each cache is a subordinate for the cached region on its bus; the two
memory ports go to two request ports of `arv_sdram_controller` (whose ordering rule
makes the I-cache refill see the D-side's writes). The APB blocks go on the system's
peripheral bus. FENCE.I and FENCE then keep their RISC-V meaning in every
configuration.

A system with several managers on the data side (DMA) that bypass the D-cache must
clean or invalidate the lines they share, through `MAINT_*`.

## Verification

The IP bench (`bench/verilog/tb_arv_cache.v`) drives both caches with random AHB
managers (fetch, data and debugger tags) with discards, FENCE.I, FENCE, the clean
handshake, APB maintenance and resets of both domains, and checks:

- every load against a shadow of program-order stores; every fetch exactly when its
  word was not stored since the last FENCE.I, old or new when stored once;
- a residency and replacement model (hit / miss of every read, the exact victim, the
  write-back of the right lines);
- the memory port protocol and contents (every word written against the stores, no
  read of a word still buffered or held in a dirty line), the write buffer's order and
  merging, the snoop pulses, `wbuf_empty_o`, `hclk_en_o`;
- both back ends: `arv_sdram_controller` with an SDRAM model, and a native-port memory
  with random latencies and read errors.

`sim/rtl_sim/bin/sim_configs.py` lists the configurations; `run_all` runs the
regression set, `run_all -sweep` all of them.
