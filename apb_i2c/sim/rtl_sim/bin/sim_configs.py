#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    sim_configs.py (apb_i2c)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# Single source of truth for the apb_i2c simulation test list and sweep set.
#
# Each SIM_CONFIGS entry is (label, defines, test_list):
#   - label     : config name used for log file names and the summary table
#   - defines   : dict of {DEFINE_NAME: value} -- forwarded to iverilog via -D
#   - test_list : ordered list of test names (file basenames in sim/rtl_sim/src/)
#
# The defines drive the testbench parameterization (tb_apb_i2c.v):
#   I2C_TB_CMD_FIFO_AW, I2C_TB_RX_FIFO_AW, I2C_TB_ADDRW, I2C_TB_MDELEG_RST
#   (decimal), I2C_TB_DBG_MASK (decimal), I2C_TB_ASYNC_RST_EN -> the DUT
#   parameters; I2C_TB_FREE_CLK=1 runs the bus clock ungated; I2C_TB_TR,
#   I2C_TB_TF and I2C_TB_TF_SCL are the line rise and fall times (ns).
#
# Every test adapts to the parameters it runs under (the FIFO depths,
# MDELEG_RST, the line edges, ...); a test that has nothing to check
# in a config prints SIMULATION SKIPPED (counted separately, never as a
# failure).
#
#   run_all          -> REGRESSION_CONFIGS; logs <test>.log for the default
#                       config, <test>--<label>.log otherwise
#   run_all -sweep   -> every SIM_CONFIGS entry (bin/run_sweep.py)
#   run_all -cov     -> every SIM_CONFIGS pair under Verilator (bin/runcov)
#   run <test> -config <label>  -> one test in one config
#----------------------------------------------------------------------------

DEFAULT_TESTS = [
    # registers, protection, clock
    "reset_values",
    "reg_rdwr",
    "mdeleg_access",
    "pclk_gating",
    "fifo_errors",
    "thresholds",
    "flush",
    "dbg_access",
    "w1c_race",
    "fifo_walk",
    # bus
    "write_basic",
    "read_count",
    "write_read_rs",
    "nack_drop",
    "probe_scan",
    "cmd_err",
    "clock_stretch",
    "rx_full_stall",
    "timeout",
    "recover",
    "abort",
    "abort_corner",
    "scl_stuck_high",
    "hold_slow_fall",
    "spike_filter",
    "timing_counts",
    "slow_counts",
    # system
    "reset_in_operation",
    "random_stress",
]

SIM_CONFIGS = [
    ("default",          {},                                                          DEFAULT_TESTS),
    ("sync_rst",         {"I2C_TB_ASYNC_RST_EN": 0},                                  DEFAULT_TESTS),
    ("fifo2",            {"I2C_TB_CMD_FIFO_AW": 1, "I2C_TB_RX_FIFO_AW": 1},           DEFAULT_TESTS),
    ("fifo256",          {"I2C_TB_CMD_FIFO_AW": 8, "I2C_TB_RX_FIFO_AW": 8},           DEFAULT_TESTS),
    ("open",             {"I2C_TB_MDELEG_RST": 0},                                    DEFAULT_TESTS),
    ("dbg_none",         {"I2C_TB_DBG_MASK": 0},                                      DEFAULT_TESTS),
    ("free_clk",         {"I2C_TB_FREE_CLK": 1},                                      DEFAULT_TESTS),
    ("slow_edges",       {"I2C_TB_TR": 300, "I2C_TB_TF": 100},                        DEFAULT_TESTS),
    ("slow_scl",         {"I2C_TB_TF_SCL": 200},                                      DEFAULT_TESTS),
    ("mixed",            {"I2C_TB_ADDRW": 16, "I2C_TB_ASYNC_RST_EN": 0,
                          "I2C_TB_MDELEG_RST": 261, "I2C_TB_CMD_FIFO_AW": 2,
                          "I2C_TB_RX_FIFO_AW": 5},                                    DEFAULT_TESTS),
]

REGRESSION_CONFIGS = ["default", "sync_rst", "fifo2"]

TB_TOP = "tb_apb_i2c"

MANDATORY_COVER_BINS = [
    "write", "read", "pslverr", "partial_strobe", "silent_drop", "smode_admitted",
    "umode_admitted", "pclk_gated", "reset_in_operation",
    "start", "repeated_start", "stop", "byte", "read_byte", "read_count",
    "nack_addr", "nack_data", "nack_drop", "clock_stretch", "rx_stall", "cmd_stall",
    "en_cleared_owned", "timeout_scl", "timeout_free", "recover", "recover_fail",
    "abort_wait", "abort_byte", "abort_free", "abort_read",
    "cmd_ovf", "cmd_err", "rx_udf", "sparse_cmd", "w1c_event_race",
    "dbg_peek", "dbg_pop", "cmd_low_irq", "rx_high_irq", "cmd_full", "rx_full",
    "spike_filtered", "standard_mode", "fast_mode", "fast_mode_plus",
]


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
    # Used by run / run_all:
    #   sim_configs.py defines <label>      -> "-D K=V ..."
    #   sim_configs.py tests <label>        -> "t1 t2 ..."
    #   sim_configs.py regression           -> "label1 label2 ..."
    #   sim_configs.py labels               -> every label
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
