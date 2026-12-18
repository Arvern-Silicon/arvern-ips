#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    rtl_configs.py (arv_sdram_controller)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# Single source of truth for the arv_sdram_controller RTL parameterization
# sweep set (run_lint -sweep, run_vclint, run_syn -rtl_config).
#
# Coverage rationale, one factor at a time around the defaults (NR_PORTS=2,
# CLK_RATIO=3, NR_CS=1, ROW_W=13, COL_W=10, T_CL=3, RD_LAT=4, RD_FIFO_AW=3,
# EMRS_EN=1, ASYNC_RST_EN=1) plus corners:
#   ASYNC_RST_EN  0 builds the arv_ipdff sync-reset branches
#   NR_PORTS      1 (PID_W bits unused, no arbitration) .. 4 (the widest
#                 grant / mux trees); 3 is the non-power-of-2 round robin
#   NR_CS         2 adds the chip-select address bit (g_cs2) and 8 banks
#   CLK_RATIO     a bench / constraint parameter: the RTL is the same
#   ROW_W, COL_W  address field widths, the A10 position check
#   T_CL, RD_LAT  the mode register value and the tag pipeline length
#   RD_FIFO_AW    read credit and FIFO pointer widths
#   EMRS_EN       0 removes the EXTENDED MODE REGISTER step
#----------------------------------------------------------------------------

CONFIGS = [
    # label            parameter overrides
    ("default",        {}),
    ("sync_rst",       {"ASYNC_RST_EN": 0}),
    ("p1",             {"NR_PORTS": 1}),
    ("p3",             {"NR_PORTS": 3}),
    ("p4_cs2",         {"NR_PORTS": 4, "NR_CS": 2}),
    ("cs2_rs",         {"NR_CS": 2, "RANK_SEQ": 1}),
    ("cl2",            {"T_CL": 2, "RD_LAT": 3, "T_RDWR": 5}),
    ("small",          {"ROW_W": 11, "COL_W": 8, "RD_FIFO_AW": 2, "EMRS_EN": 0}),
    ("big",            {"ROW_W": 14, "RD_FIFO_AW": 4, "RD_LAT": 8, "T_RDWR": 10}),
    ("w9825",          {"COL_W": 9, "NR_CS": 2, "EMRS_EN": 0, "T_RCD": 2, "T_RP": 2}),
    ("r1",             {"CLK_RATIO": 1, "RD_LAT": 2, "T_RDWR": 5}),     # the integrations' ratio (memory clock = hclk)
]
TOP_MODULE = "arv_sdram_controller"
