# VC Static Lint — ahb_apb_bridge

Signoff-grade structural lint for ahb_apb_bridge. It complements the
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
| 1 | `default` | `ahb_apb_bridge` | (defaults) |
| 2 | `one` | `ahb_apb_bridge` | SLV_NR=1 ADDRW=8 (one completer owning the window) |
| 3 | `s4_mixed` | `ahb_apb_bridge` | SLV_NR=4 ADDRW=12, mixed window sizes with gaps |
| 4 | `s16` | `ahb_apb_bridge` | SLV_NR=16 ADDRW=16 |
| 5 | `aw31` | `ahb_apb_bridge` | SLV_NR=2 ADDRW=31 |
| 6 | `aw4` | `ahb_apb_bridge` | SLV_NR=2 ADDRW=4 (a one-word window) |
| 7 | `sync_rst` | `ahb_apb_bridge` | ASYNC_RST_EN=0 |

## Status

Clean on every config. No design-specific waivers: the only waived points are
the family's deliberate `*_unused` sink wires.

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
