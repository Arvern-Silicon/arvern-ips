#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Module:    waivers.tcl
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# File Name          : waivers.tcl
# Module Description : Design-specific VC Static lint waivers for apb_uart.
#----------------------------------------------------------------------------
# Sourced by vc_lint.tcl after check_hdl, so waived violations are classified
# as they are found. Waived items still appear in report.lint_waived.txt.
#
# `waive_hdl -not_applied` runs after the check and run_vclint reports the count
# as `stale=` -- a non-zero stale count means a waiver matched nothing and
# should be removed or re-scoped. Gate a waiver on RTL_PARAM_* (from
# results/rtl_params.tcl, generated out of rtl_configs.py) when the RTL it
# covers is only elaborated in some configs, so the stale signal stays honest.
#----------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# The aRVern *_unused sink-wire convention (shared with the core, see
# arvern/lint/vc_static/waivers.tcl). A wire whose name ends in _unused exists
# precisely to document a signal that is deliberately not consumed -- an
# unloaded net is the intended state, not a finding.
#
# Scope note: waives by signal name only, so it covers every tag that can fire
# on such a net (CONN_NET_UNLOADED, CONN_INTERNAL_NET_UNLOADED,
# CONN_PORT_UNLOADED). Nothing without the suffix is waived.
# ---------------------------------------------------------------------------
waive_hdl -add unused_sink_wires \
          -comment "Deliberate *_unused sink wires: unloaded by design (aRVern convention)" \
          -filter {Signal=~*_unused*}

# Synchronous-reset builds: the second stage of arv_synchronizer (the RX and
# CTS input synchronisers) has no reset by design.
if {[info exists RTL_PARAM_ASYNC_RST_EN] && $RTL_PARAM_ASYNC_RST_EN == 0} {
    waive_hdl -add sync_stage2_no_reset \
              -comment "arv_synchronizer sync_q: unreset by design under ASYNC_RST_EN=0 -- a reset mux in the meta->sync path would degrade MTBF" \
              -filter {Tag=~CODING_FF_NO_RST_SET && Signal=~*_sync/sync_q}
}

# CTRL resets to 0x00C (DBITS = 3: eight data bits, the common frame): the
# arv_ipdff of CTRL mixes set and reset bits from one reset.
waive_hdl -add ctrl_mixed_rstval \
          -comment "u_ctrl resets to CTRL = 0x00C (8 data bits): mixed set/reset from one reset is by design" \
          -tag CODING_TREE_SETRST_ORIG \
          -filter {Signal=~*u_ctrl/q_o*}

# False positive: the transmitter's tick-in-bit counter t_tk counts 0..15 in
# every bit and wraps (both its flops and the tick generator are always
# enabled, the "dead loads" the report names); every bit of it toggles in
# coverage in every configuration. Reported only with a 2-word transmit FIFO.
if {[info exists RTL_PARAM_TX_FIFO_AW] && $RTL_PARAM_TX_FIFO_AW == 1} {
    waive_hdl -add tx_tick_count_deadloop \
              -comment "false positive: t_tk counts 0..15 per sent bit and wraps; every bit toggles in coverage" \
              -tag CONN_NET_FANIN_DEADLOOP \
              -filter {Node=~*u_core/t_tk_n*}
}

# MDELEG_RST with a privilege field reset to Supervisor (01): the arv_ipdff of
# that field mixes set and reset bits from one reset.
if {[info exists RTL_PARAM_MDELEG_RST]
    && [regexp {'[hH]([0-9a-fA-F]+)} $RTL_PARAM_MDELEG_RST -> _mdeleg_rst_hex]} {
    scan $_mdeleg_rst_hex %x _mdeleg_rst
    if {(($_mdeleg_rst & 3) == 1) || ((($_mdeleg_rst >> 2) & 3) == 1)} {
        waive_hdl -add dff_mixed_rstval_setreset \
                  -comment "arv_ipdff with a mixed RST_VAL (MDELEG field reset to Supervisor): mixed set/reset from one reset is by design" \
                  -tag CODING_TREE_SETRST_ORIG \
                  -filter {Module=~arv_*dff*}
    }
}
