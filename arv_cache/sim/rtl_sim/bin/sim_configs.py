#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    sim_configs.py (arv_cache)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# Single source of truth for the arv_cache simulation test list and sweep set.
#
# Each SIM_CONFIGS entry is (label, defines, test_list). The defines drive
# tb_arv_cache.v:
#   SIZE_KB (I_SIZE_KB, D_SIZE_KB), WAYS, LINE_WORDS, MICROTAG_N, PREFETCH,
#   UC_WINDOWS, UC_ALIAS_BIT, SU_MODE_EN, ASYNC_RST_EN
#                   -> the cache parameters of the same name
#   HIT_MICROTAG    I HIT_MODE = "REG" with MICROTAG_N micro-tags (default 8); HIT_REG_I: none
#   D_HIT_MT        the same for the D-cache (D_MICROTAG_N, default 8); D_HIT_REG: none
#                   (default "LATE" on both)
#   WP_WT_WB        WRITE_BACK = 1, the bench sets CTRL.WB (default write-through only)
#   PY_ON           D FEAT.PY_EN set before every test (default 1; park yield is in every
#                   LATE D-cache)
#   CLK_RATIO       arv_sdram_controller clk_mem / hclk (1..4, default 3)
#   BACKEND_NATIVE  mem_native_model instead of the controller + sdram_model
#   REGION_WB       word-address bits of the cached region (14 = 64 KB)
#   DISCARD_MAX_LAT cycles a discarded fetch may take to complete after the
#                   notice (default 1; 0 = the same cycle, the strict reading)
#   TM              memory clock period (ns)
#
# Build stages (spec_arv_cache.md 10): only the stage-1 configs are in
# REGRESSION_CONFIGS; the s<N>_ entries are for the later stages and enter the
# regression when their RTL stage lands.
#
#   run_all          -> REGRESSION_CONFIGS
#   run_all -sweep   -> every SIM_CONFIGS entry (bin/run_sweep.py)
#   run <test> -config <label>
#----------------------------------------------------------------------------

# Stage 1 (direct-mapped, WT, LATE, 32-byte lines), any back end
DEFAULT_TESTS = [
    "basic_i",
    "basic_d",
    "enable_disable",
    "random_mix",
    "discard",
    "fencei",
    "fence_drain",
    "sba_snoop",
    "hart_reset",
    "regs_maint",
    "regs_walk",
    "regs_cap",
    "regs_strb",
    "walk_yield",
    "wfi_clean",
    "por_restart",
    "ahb_attrs",
    "stream_fill",
    "feat_fs",
    "commit_vp",
]

# The native back end only: read-error injection, long random latencies
NATIVE_ONLY_TESTS = [
    "fill_error",
    "ws_backend",
    "wbuf_merge",
]

NATIVE_TESTS = DEFAULT_TESTS + NATIVE_ONLY_TESTS

SIM_CONFIGS = [
    # (label,          defines,                                             test_list)
    # stage 1: DE25 build, 3 x hclk SDRAM clock
    ("default",        {},                                                  DEFAULT_TESTS + ["park_yield"]),
    ("r1",             {"CLK_RATIO": 1},                                    DEFAULT_TESTS),
    ("native",         {"BACKEND_NATIVE": 1},                               NATIVE_TESTS),
    # 1 KB caches: 32 sets, every test evicts constantly
    ("kb1",            {"SIZE_KB": 1},                                      DEFAULT_TESTS),
    ("sync_rst",       {"ASYNC_RST_EN": 0},                                 DEFAULT_TESTS),
    # each cache on a clock gated by its own hclk_en_o (the request must cover every edge it needs)
    ("gclk",           {"GATED_HCLK": 1},                                   DEFAULT_TESTS),
    ("gclk_sync",      {"GATED_HCLK": 1, "ASYNC_RST_EN": 0},                DEFAULT_TESTS),
    ("gclk_native",    {"GATED_HCLK": 1, "BACKEND_NATIVE": 1},              NATIVE_TESTS),
    # stage 1, sweep only
    ("kb1_native",     {"SIZE_KB": 1, "BACKEND_NATIVE": 1},                 ["random_mix", "discard", "fill_error", "ws_backend"]),
    ("native_sync",    {"BACKEND_NATIVE": 1, "ASYNC_RST_EN": 0},            ["hart_reset", "discard", "fill_error"]),
    ("r2",             {"CLK_RATIO": 2},                                    ["random_mix", "discard", "hart_reset"]),
    ("r4",             {"CLK_RATIO": 4},                                    ["random_mix", "discard", "hart_reset"]),
    ("i2_d16",         {"I_SIZE_KB": 2, "D_SIZE_KB": 16},                   ["random_mix", "fencei"]),
    ("wbuf_native",    {"BACKEND_NATIVE": 1},              ["fence_drain", "random_mix", "ws_backend", "wbuf_merge"]),
    # strict reading of "completes at once" (spec 5.4): same cycle as the notice
    ("disc0",          {"DISCARD_MAX_LAT": 0},                              ["discard"]),
    ("disc0_native",   {"DISCARD_MAX_LAT": 0, "BACKEND_NATIVE": 1},         ["discard", "ws_backend"]),
    # stage 2: associativity, line length
    ("s2_w2",          {"WAYS": 2},                                         DEFAULT_TESTS + ["lock_ways"]),
    ("s2_w4_kb1",      {"WAYS": 4, "SIZE_KB": 1},                           DEFAULT_TESTS + ["lock_ways"]),
    ("s2_w4",          {"WAYS": 4},                                         ["random_mix", "lock_ways", "sba_snoop"]),
    ("s2_w2_native",   {"WAYS": 2, "BACKEND_NATIVE": 1},                    NATIVE_TESTS + ["lock_ways"]),
    ("s2_lw16",        {"LINE_WORDS": 16},                                  DEFAULT_TESTS),
    ("s2_lw16_native", {"LINE_WORDS": 16, "BACKEND_NATIVE": 1},             NATIVE_TESTS),
    # stage 3: registered D hit, uncached alias
    ("s3_dreg",        {"D_HIT_REG": 1},                                    DEFAULT_TESTS),
    ("s3_win2",        {"UC_WINDOWS": 2},                                   DEFAULT_TESTS + ["uncached_window"]),
    ("s3_win4_dreg_w2",{"UC_WINDOWS": 4, "D_HIT_REG": 1, "WAYS": 2},        DEFAULT_TESTS + ["uncached_window", "lock_ways"]),
    ("s3_dreg_native", {"D_HIT_REG": 1, "BACKEND_NATIVE": 1},               NATIVE_TESTS),
    ("s3_alias",       {"UC_ALIAS_BIT": 28},                                DEFAULT_TESTS + ["uncached_alias"]),
    ("s3_alias_native",{"UC_ALIAS_BIT": 28, "BACKEND_NATIVE": 1},           ["uncached_alias", "fill_error", "random_mix"]),
    # stage 4: M-only register block
    ("s4_m_only",      {"SU_MODE_EN": 0},                                   DEFAULT_TESTS),
    # stage 5: write-back
    ("s5_wb",          {"WP_WT_WB": 1},                                        DEFAULT_TESTS + ["wb_basic"]),
    ("s5_wb_w2",       {"WP_WT_WB": 1, "WAYS": 2},                             DEFAULT_TESTS + ["wb_basic", "lock_ways"]),
    ("s5_wb_w4_kb1",   {"WP_WT_WB": 1, "WAYS": 4, "SIZE_KB": 1},               DEFAULT_TESTS + ["wb_basic", "lock_ways"]),
    ("s5_wb_py0",      {"WP_WT_WB": 1, "PY_ON": 0},                         DEFAULT_TESTS + ["wb_basic"]),
    ("s5_wb_native",   {"WP_WT_WB": 1, "BACKEND_NATIVE": 1},                   NATIVE_TESTS + ["wb_basic"]),
    ("s5_wb_dreg_lw16",{"WP_WT_WB": 1, "D_HIT_REG": 1, "LINE_WORDS": 16, "BACKEND_NATIVE": 1}, NATIVE_TESTS + ["wb_basic"]),
    # stage 5, sweep only
    ("s5_wb_lw16_kb1", {"WP_WT_WB": 1, "LINE_WORDS": 16, "SIZE_KB": 1},     ["random_mix", "wb_basic", "hart_reset"]),
    ("s5_wtwb_w2_nat", {"WP_WT_WB": 1, "WAYS": 2, "BACKEND_NATIVE": 1},     ["random_mix", "wb_basic", "ws_backend", "fill_error"]),
    ("s5_wb_r1_sync",  {"WP_WT_WB": 1, "CLK_RATIO": 1, "ASYNC_RST_EN": 0, "SU_MODE_EN": 0}, ["random_mix", "wb_basic", "hart_reset", "regs_maint"]),
    # stage 6: micro-tags, prefetch
    ("s6_mt",          {"HIT_MICROTAG": 1},                                 DEFAULT_TESTS + ["microtag"]),
    ("s6_mt16_w4_kb1", {"HIT_MICROTAG": 1, "MICROTAG_N": 16, "WAYS": 4, "SIZE_KB": 1}, DEFAULT_TESTS + ["microtag", "lock_ways"]),
    ("s6_pf",          {"PREFETCH": 1},                                     DEFAULT_TESTS + ["prefetch"]),
    ("s6_pf_mt_w2_nat",{"PREFETCH": 1, "HIT_MICROTAG": 1, "WAYS": 2, "BACKEND_NATIVE": 1}, NATIVE_TESTS + ["prefetch", "microtag", "lock_ways"]),
    # stage 6, sweep only
    ("s6_mt8_w2_lw16", {"HIT_MICROTAG": 1, "MICROTAG_N": 8, "WAYS": 2, "LINE_WORDS": 16}, ["microtag", "random_mix", "sba_snoop"]),
    ("s6_pf_lw16_kb1", {"PREFETCH": 1, "LINE_WORDS": 16, "SIZE_KB": 1},     ["prefetch", "random_mix", "discard", "hart_reset"]),
    ("s6_pf_mt_w1_kb1", {"PREFETCH": 1, "HIT_MICROTAG": 1, "MICROTAG_N": 8, "LINE_WORDS": 16, "SIZE_KB": 1}, ["prefetch", "microtag", "random_mix", "discard"]),
    ("s6_pf_mt_w4",    {"PREFETCH": 1, "HIT_MICROTAG": 1, "WAYS": 4},       ["prefetch", "microtag", "random_mix", "fencei", "sba_snoop"]),
    # the cached region at 0xFFFF_0000 (every address bit above it set), native back end
    ("hi_nat",         {"REGION_HI": 1, "BACKEND_NATIVE": 1},               NATIVE_TESTS),
    ("hi_all_w4_nat",  {"REGION_HI": 1, "BACKEND_NATIVE": 1, "PREFETCH": 1, "HIT_MICROTAG": 1, "MICROTAG_N": 8, "WP_WT_WB": 1, "WAYS": 4, "UC_WINDOWS": 2},
                       NATIVE_TESTS + ["prefetch", "microtag", "lock_ways", "wb_basic", "uncached_window"]),
    # ... with 1 KB and 4 ways: the widest tag (every high address bit in every way)
    ("hi_w4_kb1_nat",  {"REGION_HI": 1, "BACKEND_NATIVE": 1, "SIZE_KB": 1, "WAYS": 4, "WP_WT_WB": 1, "PREFETCH": 1, "HIT_MICROTAG": 1, "MICROTAG_N": 8},
                       NATIVE_TESTS + ["prefetch", "microtag", "lock_ways", "wb_basic"]),
    # the RAM output random after every write (the contract allows any value until the next read)
    ("qwr_rand",       {"ARV_CACHE_RAM_Q_WRITE_RANDOM": 1},                DEFAULT_TESTS),
    ("qwr_rand_mt_reg",{"ARV_CACHE_RAM_Q_WRITE_RANDOM": 1, "HIT_MICROTAG": 1, "D_HIT_REG": 1, "WP_WT_WB": 1, "WAYS": 2}, DEFAULT_TESTS + ["microtag", "wb_basic"]),
    # FEAT.FS_EN = 0 (FS_ON): the blocking fill
    ("fs0",            {"FS_ON": 0},                                  DEFAULT_TESTS),
    ("fs0_w2_native",  {"FS_ON": 0, "WAYS": 2, "BACKEND_NATIVE": 1},   NATIVE_TESTS + ["lock_ways"]),
    ("fs0_all_wb",     {"FS_ON": 0, "PREFETCH": 1, "HIT_MICROTAG": 1, "WP_WT_WB": 1, "D_HIT_REG": 1, "WAYS": 2, "UC_WINDOWS": 2},
                       DEFAULT_TESTS + ["prefetch", "microtag", "wb_basic", "lock_ways", "uncached_window"]),
    ("s6_all_wb",      {"PREFETCH": 1, "HIT_MICROTAG": 1, "WP_WT_WB": 1, "D_HIT_REG": 1, "WAYS": 2, "UC_WINDOWS": 2},
                       DEFAULT_TESTS + ["prefetch", "microtag", "wb_basic", "lock_ways", "uncached_window"]),
    ("gclk_all_wb",    {"GATED_HCLK": 1, "PREFETCH": 1, "HIT_MICROTAG": 1, "WP_WT_WB": 1, "D_HIT_REG": 1, "WAYS": 2, "UC_WINDOWS": 2},
                       DEFAULT_TESTS + ["prefetch", "microtag", "wb_basic", "lock_ways", "uncached_window"]),
    # park yield (every LATE D-cache; FEAT.PY_EN set before every test unless PY_ON = 0)
    ("py_w2_native",   {"WAYS": 2, "BACKEND_NATIVE": 1},                    NATIVE_TESTS + ["park_yield", "lock_ways"]),
    ("py_wb_w2",       {"WP_WT_WB": 1, "WAYS": 2},                          DEFAULT_TESTS + ["park_yield", "wb_basic", "lock_ways"]),
    ("py_fs0_kb1",     {"FS_ON": 0, "SIZE_KB": 1},                          DEFAULT_TESTS + ["park_yield"]),
    # sweep only: the RAM output random after every write; REG (no PY_EN bit); PY_EN off
    ("py_qwr_w2",      {"ARV_CACHE_RAM_Q_WRITE_RANDOM": 1, "WAYS": 2},      DEFAULT_TESTS + ["park_yield"]),
    ("py_dreg",        {"D_HIT_REG": 1},                                    ["park_yield", "random_mix", "feat_fs"]),
    ("py_off",         {"PY_ON": 0},                                        ["park_yield", "random_mix", "feat_fs"]),
    # D_PREFETCH (the D-cache PREFETCH): D FEAT.PF_EN set before every test (DP_ON)
    ("dp",             {"D_PREFETCH": 1, "DP_ON": 1},   DEFAULT_TESTS + ["d_prefetch"]),
    ("dp_w2_native",   {"D_PREFETCH": 1, "DP_ON": 1, "WAYS": 2, "BACKEND_NATIVE": 1},
                       NATIVE_TESTS + ["d_prefetch", "lock_ways"]),
    ("dp_wb_w4_win2",  {"D_PREFETCH": 1, "DP_ON": 1, "WP_WT_WB": 1, "WAYS": 4, "UC_WINDOWS": 2},
                       DEFAULT_TESTS + ["d_prefetch", "wb_basic", "lock_ways", "uncached_window"]),
    ("dp_py_lw16_kb1", {"D_PREFETCH": 1, "DP_ON": 1, "LINE_WORDS": 16, "SIZE_KB": 1},
                       DEFAULT_TESTS + ["d_prefetch", "park_yield"]),
    # sweep only: RAM output random after writes; REG hits with 16-word lines; WT_WB;
    # built but off; FS_EN = 0 (no prefetch)
    ("dp_qwr_w2",      {"D_PREFETCH": 1, "DP_ON": 1, "ARV_CACHE_RAM_Q_WRITE_RANDOM": 1, "WAYS": 2},
                       DEFAULT_TESTS + ["d_prefetch"]),
    ("dp_dreg_lw16",   {"D_PREFETCH": 1, "DP_ON": 1, "D_HIT_REG": 1, "LINE_WORDS": 16, "WAYS": 2},
                       DEFAULT_TESTS + ["d_prefetch", "lock_ways"]),
    ("dp_wtwb",        {"D_PREFETCH": 1, "DP_ON": 1, "WP_WT_WB": 1, "WAYS": 2}, DEFAULT_TESTS + ["d_prefetch", "wb_basic"]),
    # every option at once, write-back; blocking fills (FS_EN = 0) with the uncached alias
    ("all_pf_wb",      {"PREFETCH": 1, "D_PREFETCH": 1, "DP_ON": 1, "HIT_MICROTAG": 1, "WP_WT_WB": 1, "D_HIT_REG": 1, "WAYS": 2, "UC_WINDOWS": 2},
                       DEFAULT_TESTS + ["prefetch", "d_prefetch", "microtag", "wb_basic", "lock_ways", "uncached_window"]),
    ("fs0_alias",      {"FS_ON": 0, "UC_ALIAS_BIT": 28}, DEFAULT_TESTS + ["uncached_alias"]),
    # the I-cache HIT_MODE "REG" without micro-tags
    ("ireg",           {"HIT_REG_I": 1},                                    DEFAULT_TESTS),
    ("ireg_pf_w2_kb1", {"HIT_REG_I": 1, "PREFETCH": 1, "WAYS": 2, "SIZE_KB": 1, "D_HIT_REG": 1}, DEFAULT_TESTS + ["prefetch", "lock_ways"]),
    # a second manager class (NOALLOC_HMASTER 5): never allocates, written through, no I-cache snoop
    ("noalloc_wb",     {"NOALLOC_HM": 5, "WP_WT_WB": 1, "WAYS": 2},              DEFAULT_TESTS + ["wb_basic"]),
    ("noalloc_wt_nat", {"NOALLOC_HM": 5, "BACKEND_NATIVE": 1},               NATIVE_TESTS),
    # the D-cache micro-tags
    ("dmt",            {"D_HIT_MT": 1},                                     DEFAULT_TESTS + ["d_microtag"]),
    ("dmt8_wb_w2",     {"D_HIT_MT": 1, "D_MICROTAG_N": 8, "WP_WT_WB": 1, "WAYS": 2}, DEFAULT_TESTS + ["d_microtag", "wb_basic", "lock_ways"]),
    ("dmt16_pf_kb1",   {"D_HIT_MT": 1, "D_MICROTAG_N": 16, "D_PREFETCH": 1, "DP_ON": 1, "SIZE_KB": 1, "LINE_WORDS": 16}, DEFAULT_TESTS + ["d_microtag", "d_prefetch"]),
    ("dmt_both_nat",   {"D_HIT_MT": 1, "HIT_MICROTAG": 1, "MICROTAG_N": 8, "D_MICROTAG_N": 8, "WP_WT_WB": 1, "WAYS": 2, "BACKEND_NATIVE": 1, "UC_WINDOWS": 2},
                       NATIVE_TESTS + ["d_microtag", "microtag", "wb_basic", "uncached_window"]),
    # PREFETCH on both caches
    ("pf_both_w2",     {"PREFETCH": 1, "D_PREFETCH": 1, "DP_ON": 1, "WAYS": 2}, DEFAULT_TESTS + ["prefetch", "d_prefetch"]),
    # native back end (region at the top of the map: address bit 31 toggles against the other subordinate)
    # with 16-word lines, micro-tags and prefetch on both sides
    ("mt_pf_lw16_nat",  {"PREFETCH": 1, "D_PREFETCH": 1, "DP_ON": 1, "HIT_MICROTAG": 1, "MICROTAG_N": 16, "D_HIT_MT": 1, "D_MICROTAG_N": 16,
                        "LINE_WORDS": 16, "WAYS": 2, "BACKEND_NATIVE": 1}, NATIVE_TESTS + ["prefetch", "d_prefetch", "microtag", "d_microtag"]),
    ("dp_off",         {"D_PREFETCH": 1},               ["d_prefetch", "random_mix", "feat_fs"]),
    ("dp_fs0",         {"D_PREFETCH": 1, "DP_ON": 1, "FS_ON": 0}, ["d_prefetch", "random_mix", "feat_fs"]),
]

# Configs run by a plain `run_all` (the regression); `run_all -sweep` runs all.
REGRESSION_CONFIGS = ["default", "r1", "native", "kb1", "sync_rst", "disc0",
                      "gclk", "gclk_sync", "gclk_native", "gclk_all_wb",
                      "s2_w2", "s2_w4_kb1", "s2_lw16", "s2_lw16_native",
                      "s3_dreg", "s3_win2", "s3_win4_dreg_w2", "s3_dreg_native", "s3_alias",
                      "s4_m_only",
                      "s5_wb", "s5_wb_w2", "s5_wb_w4_kb1", "s5_wb_py0", "s5_wb_native", "s5_wb_dreg_lw16",
                      "s6_mt", "s6_mt16_w4_kb1", "s6_pf", "s6_pf_mt_w2_nat", "s6_all_wb",
                      "qwr_rand", "qwr_rand_mt_reg", "fs0", "fs0_w2_native", "fs0_all_wb",
                      "py_w2_native", "py_wb_w2", "py_fs0_kb1",
                      "dp", "dp_w2_native", "dp_wb_w4_win2", "dp_py_lw16_kb1",
                      "s6_pf_mt_w1_kb1", "pf_both_w2", "all_pf_wb", "fs0_alias", "ireg", "ireg_pf_w2_kb1", "noalloc_wb", "noalloc_wt_nat", "dmt", "dmt8_wb_w2", "dmt16_pf_kb1", "dmt_both_nat", "mt_pf_lw16_nat"]

TB_TOP = "tb_arv_cache"

MANDATORY_COVER_BINS = []


def config(label):
    """Return (label, defines, tests) for a config label."""
    for entry in SIM_CONFIGS:
        if entry[0] == label:
            return entry
    raise KeyError(label)


def defines_args(label):
    """iverilog -D arguments for a config label, as one string."""
    return " ".join("-D %s=%s" % kv for kv in sorted(config(label)[1].items()))


if __name__ == "__main__":
    import sys
    if len(sys.argv) >= 2 and sys.argv[1] == "defines":
        print(defines_args(sys.argv[2]))
    elif len(sys.argv) >= 2 and sys.argv[1] == "tests":
        print(" ".join(config(sys.argv[2])[2]))
    elif len(sys.argv) >= 2 and sys.argv[1] == "regression":
        print(" ".join(REGRESSION_CONFIGS))
    elif len(sys.argv) >= 2 and sys.argv[1] == "labels":
        print(" ".join(e[0] for e in SIM_CONFIGS))
    else:
        sys.exit("usage: sim_configs.py defines|tests <label> | regression | labels")
