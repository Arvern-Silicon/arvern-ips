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
# Module Description : Design-specific VC Static lint waivers for arv_cache (arv_dcache, arv_icache).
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

# ---------------------------------------------------------------------------
# arv_cache design waivers. Both tops are linted with this file: scope a
# waiver to one of them on $::env(VCLINT_TOP) (arv_dcache / arv_icache), and
# gate one that covers RTL elaborated only in some configs on RTL_PARAM_*
# (string parameters hold the bare value: $RTL_PARAM_HIT_MODE eq "REG").
# ---------------------------------------------------------------------------

# arv_dcache with uncached windows: the window-size registers (arv_ipdff,
# RST_VAL 2) mix set and reset from one reset, by design. The I-cache and a
# D-cache with UC_WINDOWS = 0 have no such flop.
if {[info exists ::env(VCLINT_TOP)] && $::env(VCLINT_TOP) eq "arv_dcache" &&
    (![info exists RTL_PARAM_UC_WINDOWS] || $RTL_PARAM_UC_WINDOWS != 0)} {
    waive_hdl -add dff_mixed_rstval_setreset \
              -comment "arv_ipdff with a mixed RST_VAL: mixed set/reset from one reset is by design" \
              -tag CODING_TREE_SETRST_ORIG \
              -filter {Module=~arv_*dff*}
}

# Registered feedback through a flop primitive (as in arv_sdram_controller,
# ahb_interconnect and arv_dtm): a net that leaves an arv_ipdff on q_o and
# re-enters it on d_i through an expression in the port map (the event
# counters, pointers). The loop is closed through the flop, never
# combinationally.
waive_hdl -add ipdff_registered_feedback \
          -comment "q_o -> inline expression -> d_i on the same flop instance: registered feedback, not a combinational loop" \
          -tag CODING_INST_CONNECTED_INPUT_OUTPUT

# ---------------------------------------------------------------------------
# CONN_NET_FANIN_DEADLOOP on the maintenance walk's line counter
# (g_walk_wt.m_left_nxt) is a false positive: the counter is loaded with the
# registered range length (m_lines) at a range command and counted down once
# per set; the tool reports no input reaching it. regs_maint and the random
# maintenance traffic run ranges of 1 to every set, and coverage shows every
# bit of m_left / m_left_nxt toggling. CONDITIONAL on the shapes the tool
# reports it in, measured over the sweep: a write-through D-cache (WRITE_BACK
# 0) with one way and 8-word lines, no prefetch, and micro-tags ("REG" with
# MICROTAG_N > 0). The I-cache and the other D-cache shapes have the same walk,
# but the tool does not report it there.
# ---------------------------------------------------------------------------
set _wb 0;      if {[info exists RTL_PARAM_WRITE_BACK]}   { set _wb $RTL_PARAM_WRITE_BACK }
set _ways 2;    if {[info exists RTL_PARAM_WAYS]}         { set _ways $RTL_PARAM_WAYS }
set _lw 8;      if {[info exists RTL_PARAM_LINE_WORDS]}   { set _lw $RTL_PARAM_LINE_WORDS }
set _pf 0;      if {[info exists RTL_PARAM_PREFETCH]}     { set _pf $RTL_PARAM_PREFETCH }
set _hm "LATE"; if {[info exists RTL_PARAM_HIT_MODE]}     { set _hm $RTL_PARAM_HIT_MODE }
set _mtn 0;     if {[info exists RTL_PARAM_MICROTAG_N]}   { set _mtn $RTL_PARAM_MICROTAG_N }
if {[info exists ::env(VCLINT_TOP)] && $::env(VCLINT_TOP) eq "arv_dcache" && $_wb == 0 &&
    $_ways == 1 && $_lw == 8 && $_pf == 0 && $_hm eq "REG" && $_mtn != 0} {
    waive_hdl -add walk_count_deadloop \
              -comment "false positive: the maintenance walk counter is loaded with the range length and counted down per set; every bit toggles in coverage" \
              -tag CONN_NET_FANIN_DEADLOOP \
              -filter {Node=~*g_walk_wt.m_left_nxt*}
}
unset -nocomplain _wb _ways _lw _pf _hm _mtn

# The registered maintenance range terms (u_core/u_m_rng: line count, range
# covers every set, size not 0) reset to a mixed value, by design (the line
# count's low bit set). Both tops have the flop; in the D-cache with uncached
# windows the module-wide mixed-reset waiver above already covers it.
if {([info exists ::env(VCLINT_TOP)] && $::env(VCLINT_TOP) eq "arv_icache") ||
    ([info exists RTL_PARAM_UC_WINDOWS] && $RTL_PARAM_UC_WINDOWS == 0)} {
    waive_hdl -add m_rng_mixed_rstval \
              -comment "u_m_rng: the registered range terms reset to a mixed value by design" \
              -tag CODING_TREE_SETRST_ORIG \
              -filter {Signal=~*u_m_rng/q_o*}
}
