#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    sim_configs.py (apb_uart)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# Single source of truth for the apb_uart simulation test list and sweep set.
#
# Each SIM_CONFIGS entry is (label, defines, test_list):
#   - label     : config name used for log file names and the summary table
#   - defines   : dict of {DEFINE_NAME: value} -- forwarded to iverilog via -D
#   - test_list : ordered list of test names (file basenames in sim/rtl_sim/src/)
#
# The defines drive the testbench parameterization (tb_apb_uart.v):
#   UART_TB_LANES_MAX, UART_TB_CS_NR, UART_TB_RX_EN, UART_TB_POLL_EN,
#   UART_TB_TX_FIFO_AW, UART_TB_RX_FIFO_AW, UART_TB_ADDRW, UART_TB_MDELEG_RST
#   (decimal), UART_TB_DBG_MASK (decimal), UART_TB_ASYNC_RST_EN -> the DUT
#   parameters; UART_TB_FREE_CLK=1 runs the bus clock ungated.
#
# Every test adapts to the parameters it runs under (lanes, selects, RX_EN,
# POLL_EN, the FIFO depths, MDELEG_RST, ...); a test that has nothing to check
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
    "fifo_walk",
    "flush",
    "dbg_access",
    "w1c_race",
    # serial
    "tx_basic",
    "rx_basic",
    "formats",
    "baud_frac",
    "rx_errors",
    "glitch",
    "rx_timeout",
    "flow_ctrl",
    "loopback",
    "break_tx",
    "break_idle",
    "rx_enable_stale",
    "baud_tolerance",
    "slow_counts",
    "rx_disable",
    # system
    "reset_in_operation",
    "random_stress",
]

SIM_CONFIGS = [
    ("default",          {},                                                          DEFAULT_TESTS),
    ("sync_rst",         {"UART_TB_ASYNC_RST_EN": 0},                                 DEFAULT_TESTS),
    ("fifo2",            {"UART_TB_TX_FIFO_AW": 1, "UART_TB_RX_FIFO_AW": 1},          DEFAULT_TESTS),
    ("fifo256",          {"UART_TB_TX_FIFO_AW": 8, "UART_TB_RX_FIFO_AW": 8},          DEFAULT_TESTS),
    ("open",             {"UART_TB_MDELEG_RST": 0},                                   DEFAULT_TESTS),
    ("dbg_none",         {"UART_TB_DBG_MASK": 0},                                     DEFAULT_TESTS),
    ("free_clk",         {"UART_TB_FREE_CLK": 1},                                     DEFAULT_TESTS),
    ("mixed",            {"UART_TB_ADDRW": 16, "UART_TB_ASYNC_RST_EN": 0,
                          "UART_TB_MDELEG_RST": 261, "UART_TB_TX_FIFO_AW": 2,
                          "UART_TB_RX_FIFO_AW": 5},                                   DEFAULT_TESTS),
]

REGRESSION_CONFIGS = ["default", "sync_rst", "fifo2"]

TB_TOP = "tb_apb_uart"

MANDATORY_COVER_BINS = [
    "write", "read", "pslverr", "partial_strobe", "silent_drop", "smode_admitted",
    "umode_admitted", "pclk_gated", "reset_in_operation",
    "tx_char", "rx_char", "tx_5bits", "tx_6bits", "tx_7bits", "tx_8bits",
    "rx_5bits", "rx_6bits", "rx_7bits", "rx_8bits", "parity_even", "parity_odd", "stop2",
    "frac_baud", "back_to_back", "framing_error", "parity_error", "break_rx", "break_tx",
    "rx_overrun", "tx_ovf", "rx_udf", "rx_timeout", "false_start", "cts_hold", "rts_stop",
    "loopback", "dbg_peek", "dbg_pop", "tx_low_irq", "rx_high_irq", "tx_done",
    "w1c_event_race", "tx_full", "rx_full", "sparse_txdata", "rx_disabled_mid_char",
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
