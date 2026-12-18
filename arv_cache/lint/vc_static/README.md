# VC Static Lint — arv_cache

Signoff-grade structural lint for arv_cache, both tops (`arv_dcache`, `arv_icache`). It complements the
Verilator lint in `sim/rtl_sim/run/run_lint`; neither replaces the other.

## Usage

Run from this directory, with `vc_static_shell` on PATH:

```bash
./run_vclint                      # config 1 (default_d: arv_dcache, RTL defaults)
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

The config table is `TOOL_CONFIGS` in `sim/rtl_sim/bin/rtl_configs.py`. It lists
each entry of `CONFIGS` (the set the Verilator lint sweep applies to both tops)
once per top, `<label>_d` on `arv_dcache` then `<label>_i` on `arv_icache`, each
with only the parameters that top has. A config that overrides only the other top's
parameters therefore lints that top at its defaults (`uc0_i`, `s5_wb_i`,
`dmt8_i`, `noalloc_wb_i`). The translation to Tcl is
`sim/rtl_sim/bin/gen_rtl_params.py`, which also emits the `RTL_PARAM_*` values
that `rules.tcl` and `waivers.tcl` branch on. Reset style matters most: the two reset rules are mutually exclusive, and the `ASYNC_RST_EN=0` configs need the
opposite one from the defaults. String parameters such as `HIT_MODE` (`D_HIT_MODE` in the config table, for the
D-cache) reach `elaborate` as their hex value under the top's own parameter name,
`-parameters "HIT_MODE=64'h524547,..."`;
their `RTL_PARAM_*` hold the bare value (`REG`).

Configs (`./run_vclint -list_configs`):

| # | label | top | overrides |
|---|-------|-----|-----------|
| 1 | `default_d` | `arv_dcache` | (defaults) |
| 2 | `default_i` | `arv_icache` | (defaults) |
| 3 | `sync_rst_d` | `arv_dcache` | ASYNC_RST_EN=0 |
| 4 | `sync_rst_i` | `arv_icache` | ASYNC_RST_EN=0 |
| 5 | `kb1_d` | `arv_dcache` | SIZE_KB=1 |
| 6 | `kb1_i` | `arv_icache` | SIZE_KB=1 |
| 7 | `kb64_d` | `arv_dcache` | SIZE_KB=64 |
| 8 | `kb64_i` | `arv_icache` | SIZE_KB=64 |
| 9 | `addr16_d` | `arv_dcache` | ADDR_W=16 SIZE_KB=1 |
| 10 | `addr16_i` | `arv_icache` | ADDR_W=16 SIZE_KB=1 |
| 11 | `uc0_d` | `arv_dcache` | UC_WINDOWS=0 |
| 12 | `uc0_i` | `arv_icache` | (defaults) |
| 13 | `s2_w1_d` | `arv_dcache` | WAYS=1 |
| 14 | `s2_w1_i` | `arv_icache` | WAYS=1 |
| 15 | `s2_w4_lw16_d` | `arv_dcache` | LINE_WORDS=16 WAYS=4 |
| 16 | `s2_w4_lw16_i` | `arv_icache` | LINE_WORDS=16 WAYS=4 |
| 17 | `s3_reg_alias_d` | `arv_dcache` | HIT_MODE="REG" UC_ALIAS_BIT=28 UC_WINDOWS=4 |
| 18 | `s3_reg_alias_i` | `arv_icache` | UC_ALIAS_BIT=28 |
| 19 | `s4_m_only_d` | `arv_dcache` | SU_MODE_EN=0 |
| 20 | `s4_m_only_i` | `arv_icache` | SU_MODE_EN=0 |
| 21 | `s5_wb_d` | `arv_dcache` | WRITE_BACK=1 |
| 22 | `s5_wb_i` | `arv_icache` | (defaults) |
| 23 | `s6_mt_pf_d` | `arv_dcache` | PREFETCH=1 |
| 24 | `s6_mt_pf_i` | `arv_icache` | HIT_MODE="REG" MICROTAG_N=8 PREFETCH=1 |
| 25 | `wb_reg_w4_lw16_d` | `arv_dcache` | HIT_MODE="REG" LINE_WORDS=16 WAYS=4 WRITE_BACK=1 |
| 26 | `wb_reg_w4_lw16_i` | `arv_icache` | LINE_WORDS=16 WAYS=4 |
| 27 | `mt16_pf_w4_lw16_d` | `arv_dcache` | LINE_WORDS=16 PREFETCH=1 SIZE_KB=1 WAYS=4 |
| 28 | `mt16_pf_w4_lw16_i` | `arv_icache` | HIT_MODE="REG" LINE_WORDS=16 MICROTAG_N=16 PREFETCH=1 SIZE_KB=1 WAYS=4 |
| 29 | `wb_m_sync_d` | `arv_dcache` | ASYNC_RST_EN=0 SU_MODE_EN=0 UC_WINDOWS=1 WRITE_BACK=1 |
| 30 | `wb_m_sync_i` | `arv_icache` | ASYNC_RST_EN=0 SU_MODE_EN=0 |
| 31 | `wb_mt_pf_w2_d` | `arv_dcache` | PREFETCH=1 WAYS=2 WRITE_BACK=1 |
| 32 | `wb_mt_pf_w2_i` | `arv_icache` | HIT_MODE="REG" MICROTAG_N=8 PREFETCH=1 WAYS=2 |
| 33 | `wb_w1_d` | `arv_dcache` | WAYS=1 WRITE_BACK=1 |
| 34 | `wb_w1_i` | `arv_icache` | WAYS=1 |
| 35 | `ireg_pf_w2_d` | `arv_dcache` | PREFETCH=1 WAYS=2 |
| 36 | `ireg_pf_w2_i` | `arv_icache` | HIT_MODE="REG" PREFETCH=1 WAYS=2 |
| 37 | `dmt8_pf_wb_w2_d` | `arv_dcache` | HIT_MODE="REG" MICROTAG_N=8 PREFETCH=1 WAYS=2 WRITE_BACK=1 |
| 38 | `dmt8_pf_wb_w2_i` | `arv_icache` | PREFETCH=1 WAYS=2 |
| 39 | `dmt16_w1_kb1_d` | `arv_dcache` | HIT_MODE="REG" MICROTAG_N=16 SIZE_KB=1 WAYS=1 |
| 40 | `dmt16_w1_kb1_i` | `arv_icache` | SIZE_KB=1 WAYS=1 |
| 41 | `dmt8_d` | `arv_dcache` | HIT_MODE="REG" MICROTAG_N=8 |
| 42 | `dmt8_i` | `arv_icache` | (defaults) |
| 43 | `mt_reg_pf_w2_d` | `arv_dcache` | HIT_MODE="REG" PREFETCH=1 WAYS=2 |
| 44 | `mt_reg_pf_w2_i` | `arv_icache` | HIT_MODE="REG" MICROTAG_N=8 PREFETCH=1 WAYS=2 |
| 45 | `noalloc_wb_d` | `arv_dcache` | NOALLOC_HMASTER=4'h5 NOALLOC_HMASTER_MASK=4'hF WRITE_BACK=1 |
| 46 | `noalloc_wb_i` | `arv_icache` | (defaults) |
| 47 | `reg_w1_d` | `arv_dcache` | HIT_MODE="REG" WAYS=1 |
| 48 | `reg_w1_i` | `arv_icache` | WAYS=1 |
| 49 | `dp_d` | `arv_dcache` | PREFETCH=1 |
| 50 | `dp_i` | `arv_icache` | PREFETCH=1 |
| 51 | `dp_wb_w4_win2_d` | `arv_dcache` | PREFETCH=1 UC_WINDOWS=2 WAYS=4 WRITE_BACK=1 |
| 52 | `dp_wb_w4_win2_i` | `arv_icache` | PREFETCH=1 WAYS=4 |
| 53 | `dp_reg_w2_lw16_d` | `arv_dcache` | HIT_MODE="REG" LINE_WORDS=16 PREFETCH=1 WAYS=2 |
| 54 | `dp_reg_w2_lw16_i` | `arv_icache` | LINE_WORDS=16 PREFETCH=1 WAYS=2 |
| 55 | `dp_w1_kb1_alias_d` | `arv_dcache` | ADDR_W=28 PREFETCH=1 SIZE_KB=1 UC_ALIAS_BIT=27 WAYS=1 |
| 56 | `dp_w1_kb1_alias_i` | `arv_icache` | ADDR_W=28 PREFETCH=1 SIZE_KB=1 UC_ALIAS_BIT=27 WAYS=1 |

## Status

Clean on all 56 configs, default stage set (`-rtl_sweep`): 0 errors, 0 warnings,
0 stale waivers. The design waivers in `waivers.tcl` are argued in place; the
conditional ones are registered only in the configurations where their finding
exists, so that the stale count stays meaningful.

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
