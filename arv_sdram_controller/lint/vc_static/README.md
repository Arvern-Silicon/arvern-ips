# VC Static Lint — arv_sdram_controller

Signoff-grade structural lint for arv_sdram_controller. It complements the
Verilator lint in `sim/rtl_sim/run/run_lint`; neither replaces the other.

## Usage

Run from this directory, with `vc_static_shell` on PATH:

```bash
./run_vclint                      # config 1 (RTL defaults): structural + netlist + quick-lint
./run_vclint -rtl_config <N|name> # lint one config from sim/rtl_sim/bin/rtl_configs.py
./run_vclint -rtl_sweep           # lint every config; summary only
./run_vclint -list_configs        # print the config table
./run_vclint -lang                # add the LANGUAGE_CHECK stage (slower, noisier)
./run_vclint -top <module>        # lint a submodule instead of the config's top
./run_vclint -raw                 # ignore rules.tcl -- report every enabled rule
./run_vclint -i                   # leave vc_static_shell open for interactive triage
./run_vclint -h                   # full option list
```

Reports land in `results/`; a `-rtl_config` run also snapshots them to
`results_sweep/<label>/`. `-rtl_sweep` writes only
`results_sweep/sweep_summary.log`, one line per config — to investigate a row,
re-run that config on its own with `-rtl_config`.

The config table is `sim/rtl_sim/bin/rtl_configs.py`, the single source of
truth shared with the Verilator lint sweep (where one exists); each entry
names the top module and the parameter overrides to elaborate. The
translation to Tcl is `sim/rtl_sim/bin/gen_rtl_params.py`, which also emits
the `RTL_PARAM_*` values that `rules.tcl` and `waivers.tcl` branch on. Reset style matters most:
the two reset rules are mutually exclusive, and the
`sync_rst` configs need the opposite one from the defaults.

Configs (`./run_vclint -list_configs`):

| # | label | top | overrides |
|---|-------|-----|-----------|
| 1 | `default` | `arv_sdram_controller` | (defaults) |
| 2 | `sync_rst` | `arv_sdram_controller` | ASYNC_RST_EN=0 |
| 3 | `p1` | `arv_sdram_controller` | NR_PORTS=1 |
| 4 | `p3` | `arv_sdram_controller` | NR_PORTS=3 |
| 5 | `p4_cs2` | `arv_sdram_controller` | NR_PORTS=4 NR_CS=2 |
| 6 | `cs2_rs` | `arv_sdram_controller` | NR_CS=2 RANK_SEQ=1 |
| 7 | `cl2` | `arv_sdram_controller` | T_CL=2 RD_LAT=3 T_RDWR=5 |
| 8 | `small` | `arv_sdram_controller` | ROW_W=11 COL_W=8 RD_FIFO_AW=2 EMRS_EN=0 |
| 9 | `big` | `arv_sdram_controller` | ROW_W=14 RD_FIFO_AW=4 RD_LAT=8 T_RDWR=10 |
| 10 | `w9825` | `arv_sdram_controller` | COL_W=9 NR_CS=2 EMRS_EN=0 T_RCD=2 T_RP=2 |
| 11 | `r1` | `arv_sdram_controller` | CLK_RATIO=1 RD_LAT=2 T_RDWR=5 |

## Status

All 11 configs: 0 errors, 0 warnings, `stale=0`. Deliberately unconsumed signals are
sunk into `*_unused` wires. Design waivers in `waivers.tcl`: the documented mixed
set/reset reset values of the controller's flops, registered feedback through an
`arv_ipdff` port map (counters, the current-word register, the read FIFO's `valid_o` into
its own `pop_i`), the CKE pin's one-shot register, a `CONN_NET_FANIN_DEADLOOP` false
positive on the read FIFO's read pointer (`CLK_RATIO > 1` builds) and a
`CONN_NET_FANOUT_DEADLOOP` report on the upper bits of the per-bank tRCD counter, which a
longer `T_RCD` sets (`NR_PORTS = 1` build). Each is argued in place.

`stale=0` is the signal to protect: it means every waiver in `waivers.tcl`
matched something. A non-zero count means a waiver has gone stale or is scoped
to a configuration that is not being linted. The invariant holds for the
default run of a config: house rule policy, default stages, the config's own
top. It is not meant to hold under `-raw` or `-top <submodule>`.

## Policy files

- `rules.tcl` — per-tag enable/disable, identical in every IP and derived
  from `arvern/lint/vc_static/rules.tcl` (the core's copy additionally
  enables `CODING_PARAMETER_NOT_USED` for `-lang` runs); it is house
  policy, not design-specific. Keep the copies in step.
- `waivers.tcl` — design waivers for this IP, commented in place.
