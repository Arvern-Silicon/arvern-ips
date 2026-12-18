#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    rtl_configs.py (arv_cache)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# RTL parameterization sweep set for arv_cache (run_lint -sweep). Two tops:
# each config is applied to both, with the parameters that top has
# (spec_arv_cache.md 2).
#
# Coverage rationale, one factor at a time around the defaults (SIZE_KB=16,
# WAYS=2, LINE_WORDS=8, ADDR_W=32, LATE / LATE, no micro-tags, write-through only,
# UC_WINDOWS=2, UC_ALIAS_BIT=-1, SU_MODE_EN=1, ASYNC_RST_EN=1):
#   ASYNC_RST_EN  0 builds the arv_ipdff sync-reset branches
#   SIZE_KB       index width extremes (1, 64)
#   ADDR_W        tag width (16: the narrowest tag)
#   WAYS, LINE_WORDS, HIT_MODE + MICROTAG_N (D_HIT_MODE / D_MICROTAG_N: the D-cache's), WRITE_BACK,
#   UC_WINDOWS, UC_ALIAS_BIT, PREFETCH, SU_MODE_EN: one generate branch each,
#   then the combinations whose branches interact (write-back with the
#   registered hit, micro-tags with prefetch and 4 ways); park yield is in every
#   LATE D-cache
#----------------------------------------------------------------------------

I_PARAMS = {"SIZE_KB", "WAYS", "LINE_WORDS", "ADDR_W", "HIT_MODE", "MICROTAG_N", "PREFETCH",
            "UC_ALIAS_BIT", "FETCH_HMASTER", "SU_MODE_EN", "ASYNC_RST_EN"}
D_PARAMS = {"SIZE_KB", "WAYS", "LINE_WORDS", "ADDR_W", "D_HIT_MODE", "D_MICROTAG_N", "WRITE_BACK",
            "UC_WINDOWS", "UC_ALIAS_BIT", "SNOOP_HMASTER", "SNOOP_HMASTER_MASK", "NOALLOC_HMASTER", "NOALLOC_HMASTER_MASK", "SU_MODE_EN",
            "ASYNC_RST_EN", "PREFETCH"}

TOPS = [("arv_icache", I_PARAMS), ("arv_dcache", D_PARAMS)]
TOP_MODULE = "arv_dcache"            # single-top scripts (synthesis) default to the D side

CONFIGS = [
    # label            parameter overrides
    ("default",        {}),
    ("sync_rst",       {"ASYNC_RST_EN": 0}),
    ("kb1",            {"SIZE_KB": 1}),
    ("kb64",           {"SIZE_KB": 64}),
    ("addr16",         {"ADDR_W": 16, "SIZE_KB": 1}),
    ("uc0",            {"UC_WINDOWS": 0}),
    ("s2_w1",          {"WAYS": 1}),
    ("s2_w4_lw16",     {"WAYS": 4, "LINE_WORDS": 16}),
    ("s3_reg_alias",   {"D_HIT_MODE": '"REG"', "UC_ALIAS_BIT": 28, "UC_WINDOWS": 4}),
    ("s4_m_only",      {"SU_MODE_EN": 0}),
    ("s5_wb",          {"WRITE_BACK": 1}),
    ("s6_mt_pf",       {"HIT_MODE": '"REG"', "MICROTAG_N": 8, "PREFETCH": 1}),
    ("wb_reg_w4_lw16", {"WRITE_BACK": 1, "D_HIT_MODE": '"REG"', "WAYS": 4, "LINE_WORDS": 16}),
    ("mt16_pf_w4_lw16", {"HIT_MODE": '"REG"', "MICROTAG_N": 16, "PREFETCH": 1, "WAYS": 4, "LINE_WORDS": 16, "SIZE_KB": 1}),
    ("wb_m_sync",      {"WRITE_BACK": 1, "SU_MODE_EN": 0, "ASYNC_RST_EN": 0, "UC_WINDOWS": 1}),
    ("wb_mt_pf_w2",    {"WRITE_BACK": 1, "HIT_MODE": '"REG"', "MICROTAG_N": 8, "PREFETCH": 1, "WAYS": 2}),
    ("wb_w1",          {"WRITE_BACK": 1, "WAYS": 1}),
    ("ireg_pf_w2",     {"HIT_MODE": '"REG"', "PREFETCH": 1, "WAYS": 2}),
    ("dmt8_pf_wb_w2",  {"D_HIT_MODE": '"REG"', "D_MICROTAG_N": 8, "PREFETCH": 1, "WRITE_BACK": 1, "WAYS": 2}),
    ("dmt16_w1_kb1",   {"D_HIT_MODE": '"REG"', "D_MICROTAG_N": 16, "SIZE_KB": 1, "WAYS": 1}),
    ("dmt8",           {"D_HIT_MODE": '"REG"', "D_MICROTAG_N": 8}),
    ("mt_reg_pf_w2",   {"HIT_MODE": '"REG"', "MICROTAG_N": 8, "D_HIT_MODE": '"REG"', "PREFETCH": 1, "WAYS": 2}),
    ("noalloc_wb",     {"WRITE_BACK": 1, "NOALLOC_HMASTER": "4'h5", "NOALLOC_HMASTER_MASK": "4'hF"}),
    ("reg_w1",         {"D_HIT_MODE": '"REG"', "WAYS": 1}),
    ("dp",             {"PREFETCH": 1}),
    ("dp_wb_w4_win2",  {"PREFETCH": 1, "WRITE_BACK": 1, "WAYS": 4, "UC_WINDOWS": 2}),
    ("dp_reg_w2_lw16", {"PREFETCH": 1, "D_HIT_MODE": '"REG"', "WAYS": 2, "LINE_WORDS": 16}),
    ("dp_w1_kb1_alias", {"PREFETCH": 1, "SIZE_KB": 1, "UC_ALIAS_BIT": 27, "ADDR_W": 28, "WAYS": 1}),
]


def for_top(overrides, params):
    """The overrides a top accepts (D_HIT_MODE is the D-cache's HIT_MODE)."""
    ren = {"D_HIT_MODE": "HIT_MODE", "D_MICROTAG_N": "MICROTAG_N"}
    return dict(((ren.get(k, k)), v) for k, v in overrides.items() if k in params)


# Single-top tool flows (VC Static lint, Design Compiler: gen_rtl_params.py):
# one (label, top, params) entry per config and top, D side first. A config
# that overrides only the other top's parameters yields an entry identical to
# that top's "default" (e.g. s6_mt_pf_d, s5_wb_i).
TOOL_CONFIGS = []
for _label, _params in CONFIGS:
    TOOL_CONFIGS.append((_label + "_d", "arv_dcache", for_top(_params, D_PARAMS)))
    TOOL_CONFIGS.append((_label + "_i", "arv_icache", for_top(_params, I_PARAMS)))
del _label, _params
