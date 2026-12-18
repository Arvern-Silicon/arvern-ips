#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    sim_configs.py (arv_sdram_controller)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# Single source of truth for the arv_sdram_controller simulation test list
# and sweep set.
#
# Each SIM_CONFIGS entry is (label, defines, test_list). The defines drive
# tb_arv_sdram_controller.v:
#   CLK_RATIO, NR_PORTS, NR_CS (with NR_CS_2 for two chips), RD_LAT, T_RDWR,
#   T_REFI, RD_FIFO_AW, EMRS_EN, ASYNC_RST_EN -> the DUT parameters
#   MODEL_REFI      the model's refresh-gap limit (default T_REFI + 40)
#   T_RCD .. T_MRD  row timings, to the DUT and the model
#   MEM_ROWB        row bits the model and the shadow store (8; 13 = all)
#   ROW_W, COL_W    device organisation (13, 10: the DE25 part)
#   M_TAC .. M_TIH  the model's read / input timing (ns; the DE25 part)
#   TM   memory clock period (ns); PH DRAM_CLK delay after clk_mem (ns);
#   TCO  I/O register to pin; TBRD board delay of the read data
#   T_CL            CAS latency (DUT; the model takes it from the mode register)
#   AHB_PORT        the last request port is arv_sdram_ahb_port
#   EXPECT_RD_FAIL  the run passes only if reads fail and the model is clean
#                   (a capture point outside the data window must be caught)
#   EXPECT_MODEL_FAIL  the run passes only if the model reports errors
#                   (a turnaround one cycle short must be caught)
#
#   run_all          -> REGRESSION_CONFIGS
#   run_all -sweep   -> every SIM_CONFIGS entry (bin/run_sweep.py)
#   run <test> -config <label>
#----------------------------------------------------------------------------

DEFAULT_TESTS = [
    "basic",
    "write_stall",
    "fill_latency",
    "reset_cycle",
    "write_rate",
    "trunc",
]

AHB_TESTS = [
    "ahb_port",
    "ahb_reset",
    "trunc",
]

SLOW = {"COL_W": 9, "EMRS_EN": 0, "MEM_ROWB": 13, "CLK_RATIO": 1, "NR_PORTS": 2, "TM": 29.538, "T_CL": 2,
        "T_RCD": 1, "T_RP": 1, "T_RC": 3, "T_RAS": 2, "T_RRD": 2, "T_WR": 2, "T_RFC": 3, "T_MRD": 2,
        "T_RDWR": 5, "T_REFI": 264, "RD_LAT": 2, "TCO": 1.5, "TBRD": 6.9,
        "M_TAC": 6.0, "M_TOH": 3.0, "M_TLZ": 1.0, "M_THZ": 6.0, "M_TIS": 1.5, "M_TIH": 0.8}

SIM_CONFIGS = [
    # (label,          defines,                                             test_list)
    # DE25 build: 3 x hclk, two ports, one chip, DRAM_CLK in phase
    ("default",        {},                                                  DEFAULT_TESTS),
    ("r1_p1",          {"CLK_RATIO": 1, "NR_PORTS": 1},                     DEFAULT_TESTS),
    ("r1_p4",          {"CLK_RATIO": 1, "NR_PORTS": 4},                     DEFAULT_TESTS),
    ("r2",             {"CLK_RATIO": 2},                                    DEFAULT_TESTS),
    ("r4_p4",          {"CLK_RATIO": 4, "NR_PORTS": 4},                     DEFAULT_TESTS),
    # 4 x hclk at 135 MHz: the narrow capture window
    ("r4_fast",        {"CLK_RATIO": 4, "TM": 7.386},                       DEFAULT_TESTS),
    ("p3",             {"NR_PORTS": 3},                                     DEFAULT_TESTS),
    ("cs2",            {"NR_CS": 2, "NR_CS_2": 1, "NR_PORTS": 3},           DEFAULT_TESTS),
    ("sync_rst",       {"ASYNC_RST_EN": 0},                                 DEFAULT_TESTS),
    # DRAM_CLK 7 ns late: the device samples in the cycle the command leaves
    ("ph7",            {"PH": 7.0},                                         DEFAULT_TESTS),
    ("refi200",        {"T_REFI": 200},                                     DEFAULT_TESTS),
    # standard (non-mobile) SDR: no extended mode register
    ("no_emrs",        {"EMRS_EN": 0},                                      ["basic", "reset_cycle"]),
    # AHB-Lite port on the last request port
    ("ahb",            {"AHB_PORT": 1},                                     AHB_TESTS),
    ("ahb_r1",         {"AHB_PORT": 1, "CLK_RATIO": 1},                     AHB_TESTS),
    ("ahb_p3_r4",      {"AHB_PORT": 1, "NR_PORTS": 3, "CLK_RATIO": 4,
                        "ASYNC_RST_EN": 0},                                 AHB_TESTS),
    # Read credits: a 4-word read FIFO against a 4:1 memory clock
    ("r4_rdfifo2",     {"CLK_RATIO": 4, "RD_FIFO_AW": 2},                   DEFAULT_TESTS),
    # every row stored by the model: the address walk
    ("full_mem",       {"MEM_ROWB": 13},                                    ["addr_walk", "basic"]),
    ("full_mem_r1",    {"MEM_ROWB": 13, "CLK_RATIO": 1, "NR_PORTS": 4},     ["addr_walk"]),
    # RANK_SEQ with a decoded chip select (the second chip on the inverse of the first); the
    # negative control (no RANK_SEQ) must fail: its second chip is never initialised
    ("cs2_dec_rs",     {"NR_CS": 2, "NR_CS_2": 1, "NR_PORTS": 3, "CS_DECODED": 1, "RANK_SEQ": 1}, DEFAULT_TESTS),
    ("cs2_rs",         {"NR_CS": 2, "NR_CS_2": 1, "NR_PORTS": 3, "RANK_SEQ": 1},  DEFAULT_TESTS),
    ("neg_cs2_dec",    {"NR_CS": 2, "NR_CS_2": 1, "NR_PORTS": 3, "CS_DECODED": 1, "EXPECT_MODEL_FAIL": 1}, ["basic"]),
    ("full_mem_cs2",   {"MEM_ROWB": 13, "NR_CS": 2, "NR_CS_2": 1, "NR_PORTS": 4}, ["addr_walk"]),
    ("ahb_full",       {"AHB_PORT": 1, "MEM_ROWB": 13},                     ["ahb_port"]),
    # slow timings: the upper bits of every timing counter
    ("slow_timing",    {"T_RCD": 17, "T_RP": 9, "T_RC": 31, "T_RAS": 20, "T_RRD": 17,
                        "T_WR": 7, "T_RFC": 30, "T_MRD": 5, "T_RDWR": 17,
                        "MODEL_REFI": 950},                                 DEFAULT_TESTS),
    ("slow_cs2",       {"T_RCD": 17, "T_RP": 9, "T_RC": 31, "T_RAS": 20, "T_RRD": 17,
                        "T_WR": 7, "T_RFC": 30, "T_MRD": 5, "T_RDWR": 17,
                        "MODEL_REFI": 950, "NR_CS": 2, "NR_CS_2": 1},       ["basic"]),
    # software programming (AUTO_INIT 0): reset values unlike the device, a slower part with 512 columns and
    # 12 row bits on a 1024-column / 13-row build; the negative controls program a wrong RD_LAT / REFI
    ("prog_sw",        {"PROG_CFG": 1, "AUTO_INIT": 0, "T_RCD": 17, "T_RP": 9, "T_RC": 31, "T_RAS": 20, "T_RRD": 17, "T_WR": 7, "T_RFC": 30, "T_MRD": 5, "T_RDWR": 17, "T_REFI": 600, "MODEL_REFI": 750,
                        "COL_W": 9, "DUT_COL_W": 10, "DEV_ROWB": 12},        ["prog_init"]),
    ("prog_cs2_r1",    {"PROG_CFG": 1, "AUTO_INIT": 0, "NR_CS": 2, "NR_CS_2": 1, "NR_PORTS": 3, "RANK_SEQ": 1,
                        "CLK_RATIO": 1, "T_REFI": 600},                    ["prog_init"]),
    ("neg_prog_rdlat", {"PROG_CFG": 1, "AUTO_INIT": 0, "T_RCD": 17, "T_RP": 9, "T_RC": 31, "T_RAS": 20, "T_RRD": 17, "T_WR": 7, "T_RFC": 30, "T_MRD": 5, "T_RDWR": 17, "T_REFI": 600, "MODEL_REFI": 750,
                        "COL_W": 9, "DUT_COL_W": 10, "DEV_ROWB": 12, "PROG_RDL_ADJ": 1, "NR_PORTS": 4, "EXPECT_RD_FAIL": 1}, ["prog_init"]),
    ("neg_prog_refi",  {"PROG_CFG": 1, "AUTO_INIT": 0, "PROG_REFI": 900, "T_REFI": 600, "EXPECT_MODEL_FAIL": 1}, ["prog_init"]),
    # Negative builds: the checks must fire
    # W9825G6KH-class 3.3 V SDR (Tang Console): 512 columns, no extended mode
    # register, two chips, the full-size model; row timings in cycles of each
    # clock, the device read / input timing (-6 grade; verify against the
    # board part's datasheet)
    ("w9825_101",      {"COL_W": 9, "EMRS_EN": 0, "NR_CS": 2, "NR_CS_2": 1, "MEM_ROWB": 13,
                        "TM": 9.9, "T_RCD": 2, "T_RP": 2, "T_RAS": 5, "T_RC": 7, "T_RRD": 2,
                        "T_WR": 2, "T_RFC": 7, "T_MRD": 2, "T_REFI": 780,
                        "M_TAC": 5.0, "M_TOH": 3.0, "M_TLZ": 1.0, "M_THZ": 5.0,
                        "M_TIS": 1.5, "M_TIH": 0.8},                        ["basic", "addr_walk", "reset_cycle"]),
    ("w9825_135",      {"COL_W": 9, "EMRS_EN": 0, "NR_CS": 2, "NR_CS_2": 1, "MEM_ROWB": 13,
                        "TM": 7.407, "T_RCD": 3, "T_RP": 3, "T_RAS": 6, "T_RC": 9, "T_RRD": 2,
                        "T_WR": 2, "T_RFC": 9, "T_MRD": 2, "T_REFI": 1050,
                        "M_TAC": 5.0, "M_TOH": 3.0, "M_TLZ": 1.0, "M_THZ": 5.0,
                        "M_TIS": 1.5, "M_TIH": 0.8},                        ["basic", "addr_walk", "reset_cycle"]),
    # the same at 135 MHz with DRAM_CLK 3 ns late: the capture point leaves the
    # data window and reads must fail
    ("neg_w9825_ph",   {"COL_W": 9, "EMRS_EN": 0, "NR_CS": 2, "NR_CS_2": 1,
                        "TM": 7.407, "T_RCD": 3, "T_RP": 3, "T_RAS": 6, "T_RC": 9, "T_RRD": 2,
                        "T_WR": 2, "T_RFC": 9, "T_MRD": 2, "T_REFI": 1050,
                        "M_TAC": 5.0, "M_TOH": 3.0, "M_TLZ": 1.0, "M_THZ": 5.0,
                        "M_TIS": 1.5, "M_TIH": 0.8, "PH": 3.0, "EXPECT_RD_FAIL": 1}, ["basic"]),
    ("neg_ph4",        {"PH": 4.0, "EXPECT_RD_FAIL": 1},                    ["basic"]),
    # A CL 2 part at 33.855 MHz with CLK_RATIO 1 and long board delays: TBRD 6.9 ns puts the read
    # edge of RD_LAT 2 where a board measured it (the SDRAM clock 13 VCO steps of 1.231 ns after
    # clk_mem reads right, 14 does not). RD_LAT 3 moves the capture a period later: the clock
    # 16 to 24 steps late reads right, 14 does not.
    ("slow_pe13",      dict(SLOW, PH=16.003),                               ["basic", "addr_walk"]),
    ("neg_slow_pe14",  dict(SLOW, PH=17.234, EXPECT_RD_FAIL=1),             ["basic"]),
    ("slow_rdl3_pe16", dict(SLOW, PH=19.696, RD_LAT=3),                     ["basic", "addr_walk", "reset_cycle"]),
    ("slow_rdl3_pe20", dict(SLOW, PH=24.620, RD_LAT=3, ASYNC_RST_EN=0),     ["basic"]),
    ("slow_rdl3_pe24", dict(SLOW, PH=29.000, RD_LAT=3),                     ["basic"]),
    ("neg_slow_rdl3",  dict(SLOW, PH=17.234, RD_LAT=3, EXPECT_RD_FAIL=1),   ["basic"]),
    # refresh interval beyond the model's limit: the starvation check must fire
    ("neg_refi",       {"T_REFI": 1500, "MODEL_REFI": 833, "EXPECT_MODEL_FAIL": 1}, ["basic"]),
]

# Configs run by a plain `run_all` (the regression); `run_all -sweep` runs all.
REGRESSION_CONFIGS = ["default", "r1_p1", "r4_p4", "cs2", "sync_rst", "ph7", "ahb", "ahb_r1",
                      "r4_rdfifo2", "full_mem", "full_mem_r1", "slow_timing", "neg_ph4", "neg_refi",
                      "w9825_101", "w9825_135", "neg_w9825_ph", "cs2_dec_rs", "cs2_rs", "neg_cs2_dec",
                      "prog_sw", "prog_cs2_r1", "neg_prog_rdlat", "neg_prog_refi",
                      "slow_pe13", "neg_slow_pe14", "slow_rdl3_pe16", "slow_rdl3_pe20", "slow_rdl3_pe24",
                      "neg_slow_rdl3"]

TB_TOP = "tb_arv_sdram_controller"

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
