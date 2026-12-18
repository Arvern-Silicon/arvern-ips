# Coverage waivers — apb_usb_host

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
bench parameter capping what the DUT accepts, a default value hiding a datapath). All
three apply here: `CLK_HZ` (every timer and bit-period divider), `CTRL_EN`, `DIAG_EN`,
`ADDRW`, `MDELEG_RST` and `ASYNC_RST_EN` change what is elaborated (the builds are
`bin/sim_configs.py` `SIM_CONFIGS`, mapped to parameters in `bin/cov_const_cfg.py`).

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

### Design review verdicts — unreachable, no functional reader, parameterisation

```json
[
{"file": "apb_usb_host_sie.v", "at": "/function integer f_step/", "type": "line", "sig": "block", "why": "elaboration only: f_step is called only from localparam expressions (bit-period step and f_acc_w), so its body never executes at run time"},
{"file": "apb_usb_host_sie.v", "at": "/for (i = 0; i < 31/", "type": "line", "sig": "block", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/if (i < w) begin/", "type": "branch", "sig": "else", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/if (i < w) begin/", "type": "branch", "sig": "if", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/if (r >= hz)/", "type": "branch", "sig": "else", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/if (r >= hz)/", "type": "branch", "sig": "if", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/f_step = (2 /", "type": "branch", "sig": "cond_else", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/f_step = (2 /", "type": "branch", "sig": "cond_then", "why": "elaboration only: body of f_step, called only from localparam expressions"},
{"file": "apb_usb_host_sie.v", "at": "/function integer f_acc_w/", "type": "line", "sig": "block", "why": "elaboration only: f_acc_w sizes the phase accumulator (a localparam), never called at run time"},
{"file": "apb_usb_host_sie.v", "at": "/for (w = 30;/", "type": "line", "sig": "block", "why": "elaboration only: body of f_acc_w, called only from a localparam expression"},
{"file": "apb_usb_host_sie.v", "at": "/if (f_step(hz/", "type": "branch", "sig": "else", "why": "elaboration only: body of f_acc_w, called only from a localparam expression"},
{"file": "apb_usb_host_sie.v", "at": "/if (f_step(hz/", "type": "branch", "sig": "if", "why": "elaboration only: body of f_acc_w, called only from a localparam expression"},
{"file": "apb_usb_host_sie.v", "at": "/function [4:0/", "type": "line", "sig": "block", "why": "tool: f_crc5 is called only as the whole right-hand side of the continuous assign tok_crc. Verilator 5.052 increments the line points of such a function only in the time-0 evaluation (reduced case: a function in `wire w = f(d)` reads 0 after a coverage zero while w follows d; the same function in a data-dependent ternary leg, like f_setup in apb_usb_host_seq.v, is counted per evaluation), and the bench zeroes coverage at reset release (ARV_COV_RESET_ZERO). Functionally exercised by every token: tok_crc toggles and the device model checks each token CRC5 (usb_ls_dev.v)"},
{"file": "apb_usb_host_sie.v", "at": "/for (i = 0; i < 11/", "type": "line", "sig": "block", "why": "tool: body of f_crc5; see the function-line entry (only counted in the time-0 evaluation, zeroed at reset release)"},
{"file": "apb_usb_host_seq.v", "at": "/wire   xfer_q_unused/", "type": "toggle", "sig": "g_no_xfer_q.xfer_q_unused", "why": "unreachable: sink of the XF = 0 branch. xabq/xbusy/xres next-states are written only under XF-gated terms; xpkt_nxt = 1 is written at the C_SETUP -> C_DOUT entry, in C_DOUT, and in C_DIN under XF & sw_x. sw_x is set only by an accepted XFER_START (XF-gated), so with XF = 0 setup_b_dir() returns 1, every data stage is C_DIN and C_DOUT is never entered. The OR stays 0"}
]
```

<!-- BEGIN generated by cov_const.py: do not edit by hand -->

## Constant by construction (generated)

Bits tied to a constant in every coverage configuration (Yosys elaboration),
or, without Yosys, sized literals or parameters in their only continuous driver.
Regenerate with `../bin/cov_const.py cov/dats --write` after an RTL change; `--lint` flags any that went stale.

```json
[
{"file":"apb_usb_host.v","at":"/output wire                   pready_o/","type":"toggle","sig":"pready_o","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:243"},
{"file":"apb_usb_host.v","at":"/wire             [31:0] mdeleg/","type":"toggle","sig":"mdeleg[[][4-79]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:280"},
{"file":"apb_usb_host.v","at":"/wire             [31:0] mdeleg/","type":"toggle","sig":"mdeleg[[]1[0-9]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:280"},
{"file":"apb_usb_host.v","at":"/wire             [31:0] mdeleg/","type":"toggle","sig":"mdeleg[[]2[0-9]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:280"},
{"file":"apb_usb_host.v","at":"/wire             [31:0] mdeleg/","type":"toggle","sig":"mdeleg[[]3[01]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:280"},
{"file":"apb_usb_host.v","at":"/wire              [3:0] step/","type":"toggle","sig":"step[[]3]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:184"},
{"file":"apb_usb_host.v","at":"/wire              [6:0] sie_addr/","type":"toggle","sig":"sie_addr[[][1-6]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host.v:212"},
{"file":"apb_usb_host_seq.v","at":"/output wire       [3:0] step_o/","type":"toggle","sig":"step_o[[]3]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host_seq.v:1171"},
{"file":"apb_usb_host_seq.v","at":"/output wire       [6:0] sie_addr_o/","type":"toggle","sig":"sie_addr_o[[][1-6]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host_seq.v:1202"},
{"file":"apb_usb_host_seq.v","at":"/reg               [3:0] tecls/","type":"toggle","sig":"tecls[[]3]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host_seq.v:304"},
{"file":"apb_usb_host_seq.v","at":"/reg               [2:0] c_res/","type":"toggle","sig":"c_res[[]2]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host_seq.v:306"},
{"file":"apb_usb_host_sie.v","at":"/input  wire       [6:0] addr_i/","type":"toggle","sig":"addr_i[[][1-6]]","why":"constant by construction: tied to a constant in every coverage configuration (default, sync_rst, ctrl, diag, full, clk12, clk13m5, clk25, clk33, clk36, clk100, clk200, open, free_clk, mixed, tang, full_corner), driver at apb_usb_host_sie.v:64"}
]
```

<!-- END generated by cov_const.py -->
