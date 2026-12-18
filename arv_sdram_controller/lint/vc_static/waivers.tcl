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
# Module Description : Design-specific VC Static lint waivers for arv_sdram_controller.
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
# The waivers below concern the controller hierarchy; the arv_sdram_ahb_port top
# (run_vclint -top arv_sdram_ahb_port) has no such structure.
set _top arv_sdram_controller
if {[info exists ::env(VCLINT_TOP)] && $::env(VCLINT_TOP) ne ""} { set _top $::env(VCLINT_TOP) }
if {$_top eq "arv_sdram_controller"} {
waive_hdl -add dff_mixed_rstval_setreset \
          -comment "arv_ipdff with a mixed RST_VAL (pin command register deselected = all ones; refresh / power-up counters loaded with their period): mixed set/reset from one reset is by design" \
          -tag CODING_TREE_SETRST_ORIG \
          -filter {Module=~arv_*dff*}

# Registered feedback through a flop primitive (as in ahb_interconnect and
# arv_dtm): a net that leaves an arv_ipdff on q_o and re-enters it on d_i
# through an expression in the port map (counters, the current-word register),
# and the read FIFO's valid_o into its own pop_i (the pop moves the read
# pointer flop). The loop is closed through a flop, never combinationally.
waive_hdl -add ipdff_registered_feedback \
          -comment "q_o -> inline expression -> d_i on the same flop instance, or a FIFO valid_o -> pop_i: registered feedback, not a combinational loop" \
          -tag CODING_INST_CONNECTED_INPUT_OUTPUT

# The CKE pin register: low in the power-on reset, high from the first edge
# after it. The tied input is the mechanism (a one-shot), as the core's
# post-reset one-shot flops.
if {![info exists RTL_PARAM_ASYNC_RST_EN] || $RTL_PARAM_ASYNC_RST_EN} {
    # with a synchronous reset the reset mux is the flop's input: nothing tied
    waive_hdl -add cke_oneshot_ff \
              -comment "u_cke: CKE low during the power-on reset and high afterwards; d_i = en_i = 1 is the mechanism" \
              -filter {Tag=~SYN_FF_CONST_INP && Signal=~*u_cke/q_o}
}
}
unset -nocomplain _top

# ---------------------------------------------------------------------------
# CONN_NET_FANIN_DEADLOOP on the read FIFO's read pointer
# (g_rd_fifo.u_rd_fifo/rptr_nxt[RD_FIFO_AW:1]) is a false positive: the pointer
# advances on every pop of a returned read word; the tool reports no input
# reaching its upper bits. Every regression config reads more words than the
# FIFO holds, and coverage shows every bit of rptr / rptr_nxt toggling.
# CONDITIONAL on CLK_RATIO > 1, the builds with the read FIFO.
# ---------------------------------------------------------------------------
if {![info exists RTL_PARAM_CLK_RATIO] || $RTL_PARAM_CLK_RATIO > 1} {
    waive_hdl -add rd_fifo_rptr_deadloop \
              -comment "false positive: the read FIFO pointer advances on every pop; every bit toggles in coverage" \
              -tag CONN_NET_FANIN_DEADLOOP \
              -filter {Node=~*g_rd_fifo.u_rd_fifo/rptr_nxt*}
}

# ---------------------------------------------------------------------------
# CONN_NET_FANOUT_DEADLOOP on the per-bank tRCD counter's upper bits
# (u_engine/g_bank[0].cw[4:2], rcdw_q) is not dead logic: the counter loads
# T_RCD - 1 on an ACTIVE and gates READ / WRITE until it reaches 0. With the
# default T_RCD (3) the loaded value fits in two bits, so bits [4:2] stay 0 and
# the tool finds no change on them reaching an output; a longer T_RCD (or a
# programmed one) sets them. Reported in the NR_PORTS = 1 build only.
# ---------------------------------------------------------------------------
if {[info exists RTL_PARAM_NR_PORTS] && $RTL_PARAM_NR_PORTS == 1} {
    waive_hdl -add rcd_counter_upper_bits \
              -comment "tRCD counter bits [4:2]: 0 with the default T_RCD, set by a longer one; the counter gates READ / WRITE" \
              -tag CONN_NET_FANOUT_DEADLOOP \
              -filter {Node=~*g_bank*.cw*}
}
