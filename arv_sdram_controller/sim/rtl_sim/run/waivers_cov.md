# Coverage waivers — arv_sdram_controller

Every entry here removes a coverage point from the report. Read this before adding
one; the tooling checks the *syntax*, but nothing can check the *argument*, and a
wrong argument is how a real hole gets hidden.

## THE RULE

> Waive only what is **UNREACHABLE**, and state the mechanism that makes it so.

| you wrote | what it actually is |
|---|---|
| "no test covers it" | a **gap** — write the test |
| "never reached in this regression" | an **observation**, and a circular one: that is what the report just told you |

Waived points **leave the denominator**, so waiving an uncovered point *does* raise
the reported percentage. Nothing in the tooling prevents that — this rule is the
only thing keeping the number honest. A good reason names the signal, line or
parameter that makes the code impossible to reach, so a reviewer can re-check it
without re-deriving it.

## Before you waive

Read the three traps in `arv_dtm/sim/rtl_sim/run/waivers_cov.md` (a config tie-off, a
bench parameter capping what the DUT accepts, a default value hiding a datapath).
`NR_PORTS`, `NR_CS`, `RD_FIFO_AW`, `RD_LAT`, the `T_*` timings, `EMRS_EN` and
`ASYNC_RST_EN` change what is elaborated (the builds are `bin/sim_configs.py`
`SIM_CONFIGS`, mapped to parameters in `bin/cov_const_cfg.py`).

This file covers the Verilator line/branch/toggle flow (`run_all -cov`,
`../bin/cov_report.py`).

## Format

Waivers live in ```json fences; everything outside a fence is prose. Prose may
use `sh`/`text`/`verilog` fences freely — but a fence whose first character is
`[` or `{` and which is *not* labelled `json` is an **error**, not a skip. That
is the one silent-loss case: its waivers would vanish and the report would just
look worse.

| field | meaning |
|---|---|
| `file` | source file basename |
| `at` | line number, `"/literal substring/"`, or `"re/regex/"`. **Prefer the literal** — Verilog is full of `( ) [ ]` and a regex silently mismatches; a line number drifts when the file is edited above it |
| `type` | `line` \| `branch` \| `toggle` \| `all` |
| `sig` | optional fnmatch glob. **`[..]` is a character class**, so a whole bus is `foo[[]*` — `foo[*]` matches a literal asterisk and therefore nothing |
| `why` | **mandatory.** The generated `<MECHANISM>` placeholder is rejected by the loader |

Do not hand-write entries. Generate them:

```sh
../bin/cov_report.py cov/dats --suggest <file>:<line> [type]
```

or press **waiver** / **+ section** on a hole in `./cov_view`. Both derive the
anchor from source, escape the glob, fold bit ranges (verified to match only the
uncovered bits), and refuse to propose anything already covered.

Then validate:

```sh
../bin/cov_report.py cov/dats --lint
```

`STALE` means it matches nothing — investigate, do not delete. `BROAD` means it
also swallows **covered** points, hiding real coverage; narrow it with `sig=`.

---
## Waivers

### Design review verdicts — unreachable

```json
[
{"file": "arv_sdram_engine.v", "at": "/wire                    cfg_unused =/", "type": "toggle", "sig": "cfg_unused", "why": "constant by construction: cfg_unused = |cfg_q[O_IW +: 16], the copied power-up wait, which is never 0: its reset value INIT_WAIT is 1..65535 (CHECK_INIT_WAIT) and a TIM2 write of 0 is clamped to 1 (arv_sdram_regs)"},
{"file": "arv_sdram_regs.v", "at": "/wire  [3:0] colb_q, rowb_q;/", "type": "toggle", "sig": "rowb_q[[]3[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set"},
{"file": "arv_sdram_regs.v", "at": "/output wire  [90+ROW_W-1:0] cfg_o/", "type": "toggle", "sig": "cfg_o[[]5[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set; cfg_o[5] is that bit (layout ..., colb [9:6], rowb [5:2], cs2 [1], rs [0])"},
{"file": "arv_sdram_controller.v", "at": "/wire     [90+ROW_W-1:0] cfg;/", "type": "toggle", "sig": "cfg[[]5[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set; cfg[5] is that bit, from arv_sdram_regs cfg_o"},
{"file": "arv_sdram_engine.v", "at": "/input  wire [90+ROW_W-1:0] cfg_i,/", "type": "toggle", "sig": "cfg_i[[]5[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set; cfg_i[5] is that bit"},
{"file": "arv_sdram_engine.v", "at": "/wire        [CFG_W-1:0] cfg_q;/", "type": "toggle", "sig": "cfg_q[[]5[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set; cfg_q is the engine's copy of cfg_i (reset to CFG_RST, P_ROWB = ROW_W, also in 11..15)"},
{"file": "arv_sdram_engine.v", "at": "/wire              [3:0] c_rowb  = cfg_q/", "type": "toggle", "sig": "c_rowb[[]3[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set; c_rowb = cfg_q[O_ROWB +: 4]"},
{"file": "arv_sdram_engine.v", "at": "/wire        [GEO_W-1:0] geo_q;/", "type": "toggle", "sig": "geo_q[[]2[0-9][]]", "why": "constant by construction: the row mask ~(ones << c_rowb), with c_rowb in 11..15 (the GEOM row-bits clamp): mask bits 0..10 are always 1 (geometry bits 20..30 in the widest build, COL_W 10 and ROW_W 13: {two chips, row mask, bank shift, row shift}, row mask from bit 20)"},
{"file": "arv_sdram_engine.v", "at": "/wire        [GEO_W-1:0] geo_q;/", "type": "toggle", "sig": "geo_q[[]30[]]", "why": "constant by construction: the row mask ~(ones << c_rowb), with c_rowb in 11..15 (the GEOM row-bits clamp): mask bits 0..10 are always 1 (geometry bits 20..30 in the widest build, COL_W 10 and ROW_W 13: {two chips, row mask, bank shift, row shift}, row mask from bit 20)"},
{"file": "arv_sdram_engine.v", "at": "/output wire [(2*COL_W)+(2*ROW_W)-13:0] geo_o,/", "type": "toggle", "sig": "geo_o[[]2[0-9][]]", "why": "constant by construction: the row mask ~(ones << c_rowb), with c_rowb in 11..15 (the GEOM row-bits clamp): mask bits 0..10 are always 1 (geometry bits 20..30 in the widest build, COL_W 10 and ROW_W 13: {two chips, row mask, bank shift, row shift}, row mask from bit 20)"},
{"file": "arv_sdram_engine.v", "at": "/output wire [(2*COL_W)+(2*ROW_W)-13:0] geo_o,/", "type": "toggle", "sig": "geo_o[[]30[]]", "why": "constant by construction: the row mask ~(ones << c_rowb), with c_rowb in 11..15 (the GEOM row-bits clamp): mask bits 0..10 are always 1 (geometry bits 20..30 in the widest build, COL_W 10 and ROW_W 13: {two chips, row mask, bank shift, row shift}, row mask from bit 20)"},
{"file": "arv_sdram_controller.v", "at": "/wire        [GEO_W-1:0] eng_geo;/", "type": "toggle", "sig": "eng_geo[[]2[0-9][]]", "why": "constant by construction: the row mask ~(ones << c_rowb), with c_rowb in 11..15 (the GEOM row-bits clamp): mask bits 0..10 are always 1 (geometry bits 20..30 in the widest build, COL_W 10 and ROW_W 13: {two chips, row mask, bank shift, row shift}, row mask from bit 20)"},
{"file": "arv_sdram_controller.v", "at": "/wire        [GEO_W-1:0] eng_geo;/", "type": "toggle", "sig": "eng_geo[[]30[]]", "why": "constant by construction: the row mask ~(ones << c_rowb), with c_rowb in 11..15 (the GEOM row-bits clamp): mask bits 0..10 are always 1 (geometry bits 20..30 in the widest build, COL_W 10 and ROW_W 13: {two chips, row mask, bank shift, row shift}, row mask from bit 20)"},
{"file": "arv_sdram_engine.v", "at": "/wire        [COL_W-2:0] col_m_q;/", "type": "toggle", "sig": "col_m_q[[]0[]]", "why": "constant by construction: the column mask ~(ones << (c_colb - 1)), with c_colb at least 2 (the GEOM column-bits clamp): the shift is at least 1, so mask bit 0 is always 1"},
{"file": "arv_sdram_engine.v", "at": "/wire        [CFG_W-1:0] cfg_cp  =/", "type": "toggle", "sig": "cfg_cp[[]5[]]", "why": "constant by construction: the row-bits field (GEOM[11:8], WARL clamp_r(..., 11, ROW_W) in arv_sdram_regs, ROW_W at most 15 in a 4-bit field) holds 11..15, each with bit 3 set; cfg_cp[5] is that bit (layout ..., colb [9:6], rowb [5:2], cs2 [1], rs [0])"},
{"file":"arv_sdram_controller.v","at":"/wire rd_full_unused;/","type":"toggle","sig":"*rd_full_unused","why":"unreachable: the engine issues a READ only while rd_iss_q - rd_rptr_i < depth (rd_credit), rd_rptr_i is the same writer-side copy u_rd_fifo compares against, and a word is pushed only after its READ was issued, so wptr - rptr_w stays below the depth and full_o never rises"},
{"file":"arv_sdram_ahb_port.v","at":"/wire                    rerr_unused/","type":"toggle","sig":"rerr_unused","why":"constant by construction: rerr_unused = rerr_i, whose only driver is arv_sdram_controller's rerr_o, assigned 1'b0 in every build (g_rport)"},
{"file":"arv_sdram_ahb_port.v","at":"/output wire             hresp_o/","type":"toggle","sig":"hresp_o","why":"constant by construction: assign hresp_o = 1'b0 (the port always answers OKAY)"},
{"file":"arv_sdram_ahb_port.v","at":"/output wire       [4:0] req_len_o/","type":"toggle","sig":"req_len_o[[][0-4]]","why":"constant by construction: assign req_len_o = 5'd1 (single transfers only)"},
{"file":"arv_sdram_ahb_port.v","at":"/output wire             req_wrap_o/","type":"toggle","sig":"req_wrap_o","why":"constant by construction: assign req_wrap_o = 1'b0 (single transfers only)"},
{"file":"arv_sdram_ahb_port.v","at":"/input  wire             rerr_i/","type":"toggle","sig":"rerr_i","why":"constant by construction: its only driver is arv_sdram_controller's rerr_o, assigned 1'b0 in every build (g_rport); the wrapper sinks it into port_unused"},
{"file":"arv_sdram_ahb_port.v","at":"/input  wire       [2:0] hsize_i/","type":"toggle","sig":"hsize_i[[]2]","why":"unreachable: the port is a 32-bit AHB-Lite subordinate; AMBA AHB forbids a transfer size wider than the data bus, so a compliant manager never drives HSIZE >= 3 and bit 2 stays 0"}
]
```

<!-- BEGIN generated by cov_const.py: do not edit by hand -->

## Constant by construction (generated)

Bits tied to a constant in every coverage configuration (Yosys elaboration),
or, without Yosys, sized literals or parameters in their only continuous driver.
Regenerate with `../bin/cov_const.py cov/dats --write` after an RTL change; `--lint` flags any that went stale.

```json
[
{"file":"arv_ipdff.v","at":"/input  wire [WIDTH-1:0] d_i/","type":"toggle","sig":"d_i[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_ipdff.v:33"},
{"file":"arv_ipdff.v","at":"/output reg  [WIDTH-1:0] q_o/","type":"toggle","sig":"q_o[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_ipdff.v:34"},
{"file":"arv_sdram_controller.v","at":"/output wire      [NR_PORTS-1:0] rerr_o/","type":"toggle","sig":"rerr_o[[][0-3]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_controller.v:90"},
{"file":"arv_sdram_controller.v","at":"/output wire                     pready_o/","type":"toggle","sig":"pready_o","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_controller.v:101"},
{"file":"arv_sdram_controller.v","at":"/wire     [90+ROW_W-1:0] cfg/","type":"toggle","sig":"cfg[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_controller.v:444"},
{"file":"arv_sdram_engine.v","at":"/input  wire [90+ROW_W-1:0] cfg_i/","type":"toggle","sig":"cfg_i[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:95"},
{"file":"arv_sdram_engine.v","at":"/wire        [CFG_W-1:0] cfg_q/","type":"toggle","sig":"cfg_q[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:231"},
{"file":"arv_sdram_engine.v","at":"/wire        [CFG_W-1:0] cfg_cp/","type":"toggle","sig":"cfg_cp[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:232"},
{"file":"arv_sdram_engine.v","at":"/wire              [1:0] c_cl/","type":"toggle","sig":"c_cl[[]1]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:246"},
{"file":"arv_sdram_engine.v","at":"/wire        [ROW_W-1:0] mrs_val/","type":"toggle","sig":"mrs_val[[][0-35-9]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:618"},
{"file":"arv_sdram_engine.v","at":"/wire        [ROW_W-1:0] mrs_val/","type":"toggle","sig":"mrs_val[[]1[0-2]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:618"},
{"file":"arv_sdram_engine.v","at":"/wire        [ROW_W-1:0] a10/","type":"toggle","sig":"a10[[][0-9]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:619"},
{"file":"arv_sdram_engine.v","at":"/wire        [ROW_W-1:0] a10/","type":"toggle","sig":"a10[[]1[0-2]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:619"},
{"file":"arv_sdram_engine.v","at":"/wire        [ROW_W-1:0] col_a/","type":"toggle","sig":"col_a[[]0]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:620"},
{"file":"arv_sdram_engine.v","at":"/wire        [ROW_W-1:0] col_a/","type":"toggle","sig":"col_a[[]1[0-2]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:620"},
{"file":"arv_sdram_engine.v","at":"/wire        [NR_CS-1:0] cs_all /","type":"toggle","sig":"cs_all[[][01]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:622"},
{"file":"arv_sdram_engine.v","at":"/wire           [TG_W-1:0] tag_new/","type":"toggle","sig":"tag_new[[]3]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:707"},
{"file":"arv_sdram_engine.v","at":"/wire [TG_W-1:0] up/","type":"toggle","sig":"g_tag[[]15].up[[][0-3]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:717"},
{"file":"arv_sdram_engine.v","at":"/wire [TG_W-1:0] inj/","type":"toggle","sig":"g_tag[[]0].inj[[][0-3]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:718"},
{"file":"arv_sdram_engine.v","at":"/wire [TG_W-1:0] inj/","type":"toggle","sig":"g_tag[[]1].inj[[][0-3]]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_engine.v:718"},
{"file":"arv_sdram_regs.v","at":"/output wire                 pready_o/","type":"toggle","sig":"pready_o","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_regs.v:208"},
{"file":"arv_sdram_regs.v","at":"/output wire  [90+ROW_W-1:0] cfg_o/","type":"toggle","sig":"cfg_o[[]102]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_regs.v:185"},
{"file":"arv_sdram_regs.v","at":"/wire  [1:0] cl_q/","type":"toggle","sig":"cl_q[[]1]","why":"constant by construction: tied to a constant in every coverage configuration (default, r1_p1, r1_p4, r2, r4_p4, r4_fast, p3, cs2, sync_rst, ph7, refi200, no_emrs, ahb, ahb_r1, ahb_p3_r4, r4_rdfifo2, full_mem, full_mem_r1, cs2_dec_rs, cs2_rs, neg_cs2_dec, full_mem_cs2, ahb_full, slow_timing, slow_cs2, prog_sw, prog_cs2_r1, neg_prog_rdlat, neg_prog_refi, w9825_101, w9825_135, neg_w9825_ph, neg_ph4, neg_refi), driver at arv_sdram_regs.v:141"}
]
```

<!-- END generated by cov_const.py -->
