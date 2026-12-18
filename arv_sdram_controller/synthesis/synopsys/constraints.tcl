#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Module:    constraints
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# File Name          : constraints.tcl
# Module Description : Timing constraints: the memory clock, the system
#                      clock generated from it, path groups, boundary I/O
#                      delays, and the reset paths.
#----------------------------------------------------------------------------

##############################################################################
#                                                                            #
#                            CLOCK DEFINITION                                #
#                                                                            #
##############################################################################

# CLOCK_PERIOD (from the library setup file) is the MEMORY clock period: the
# controller's fast clock. hclk_i is CLK_RATIO times slower with aligned rising
# edges, so every crossing between the two is a synchronous path timed against
# one memory clock period. There is no false path and no max-delay exception
# between them.
if {![info exists CLOCK_PERIOD]} {
    set CLOCK_PERIOD 9.0
}
set CLK_RATIO 3
if {[info exists RTL_PARAM_CLK_RATIO]} { set CLK_RATIO $RTL_PARAM_CLK_RATIO }
set HCLK_PERIOD [expr {$CLOCK_PERIOD * $CLK_RATIO}]

create_clock -name     "clk_mem"                              \
             -period   "$CLOCK_PERIOD"                        \
             -waveform "0 [expr $CLOCK_PERIOD/2]"             \
             [get_ports clk_mem_i]

# Both clocks enter at ports (no path from one to the other inside the IP),
# so they are two primary clocks with aligned rising edges: DC times every
# path between them against the closest edge pair (one clk_mem period), as for
# any clocks not declared asynchronous. At the SoC, clk_mem is the PLL output
# and hclk its divided copy (or both PLL outputs of one VCO).
create_clock -name     "hclk"                                 \
             -period   "$HCLK_PERIOD"                         \
             -waveform "0 [expr $HCLK_PERIOD/2]"              \
             [get_ports hclk_i]

##############################################################################
#                                                                            #
#                          CREATE PATH GROUPS                                #
#                                                                            #
##############################################################################

set CLK_PORTS [get_ports {hclk_i clk_mem_i}]
group_path -name REGOUT      -to   [all_outputs]
group_path -name REGIN       -from [remove_from_collection [all_inputs] $CLK_PORTS]
group_path -name FEEDTHROUGH -from [remove_from_collection [all_inputs] $CLK_PORTS] -to [all_outputs]


##############################################################################
#                                                                            #
#                          BOUNDARY TIMINGS                                  #
#                                                                            #
##############################################################################

#==========================#
#  REQUEST PORTS (hclk)    #
#==========================#

# A cache drives its request, write stream and valids from flops or short
# logic (40 % of the system cycle), and uses req_ready / wready (the grant,
# combinational from the valids) and the read stream (flops) in its own next
# state (40 % left on the output).
set PORT_IN_DLY      [expr ($HCLK_PERIOD/100) * 40]
set PORT_OUT_DLY     [expr ($HCLK_PERIOD/100) * 40]

foreach p {req_valid_i req_addr_i req_len_i req_write_i req_wrap_i wvalid_i wdata_i wstrb_i} {
    set_input_delay $PORT_IN_DLY             -max -clock "hclk"   [get_ports $p]
    set_input_delay 0                        -min -clock "hclk"   [get_ports $p]
}
foreach p {req_ready_o wready_o rvalid_o rdata_o rlast_o rerr_o} {
    set_output_delay $PORT_OUT_DLY -add_delay -max -clock "hclk"   [get_ports $p]
    set_output_delay 0                       -min -clock "hclk"   [get_ports $p]
}

# The truncation hint comes from a requester flop in the hclk domain and lands
# on a memory-clock flop: its budget is one memory-clock period (a flop's
# clock-to-output plus the wire, 30 % of it).
set TRUNC_IN_DLY     [expr ($CLOCK_PERIOD/100) * 30]
set_input_delay $TRUNC_IN_DLY            -max -clock "hclk"   [get_ports rtrunc_i]
set_input_delay 0                        -min -clock "hclk"   [get_ports rtrunc_i]

# APB completer (hclk): the bridge drives the request from flops; the read
# data and responses go back through its read mux (40 % each way).
foreach p {psel_i penable_i paddr_i pwrite_i pwdata_i pstrb_i pprot_i} {
    set_input_delay $PORT_IN_DLY             -max -clock "hclk"   [get_ports $p]
    set_input_delay 0                        -min -clock "hclk"   [get_ports $p]
}
foreach p {pready_o prdata_o pslverr_o} {
    set_output_delay $PORT_OUT_DLY -add_delay -max -clock "hclk"   [get_ports $p]
    set_output_delay 0                       -min -clock "hclk"   [get_ports $p]
}

#==========================#
#  SDRAM PINS (clk_mem)    #
#==========================#

# Every pin output is a flop (the I/O register) and dq_i lands on one flop:
# the board timing (tIS, tIH, tAC, tOH, the DRAM_CLK phase) is the SoC's
# constraint on the pins. Here the paths are flop to port and port to flop.
set PIN_OUT_DLY      [expr ($CLOCK_PERIOD/100) * 70]
set PIN_IN_DLY       [expr ($CLOCK_PERIOD/100) * 70]

foreach p {sdram_cke_o sdram_cs_n_o sdram_ras_n_o sdram_cas_n_o sdram_we_n_o sdram_ba_o sdram_a_o
           sdram_dqm_o sdram_dq_o sdram_dq_oe_o init_done_o} {
    set_output_delay $PIN_OUT_DLY -add_delay -max -clock "clk_mem" [get_ports $p]
    set_output_delay 0                       -min -clock "clk_mem" [get_ports $p]
}
set_input_delay $PIN_IN_DLY                  -max -clock "clk_mem" [get_ports sdram_dq_i]
set_input_delay 0                            -min -clock "clk_mem" [get_ports sdram_dq_i]


#===============#
#    RESETS     #
#===============#

# THE RESET FALSE PATH IS CONDITIONAL ON THE RESET STYLE.
#
# With ASYNC_RST_EN=1 both resets drive asynchronous clear pins and there is
# nothing to time. With ASYNC_RST_EN=0 they are synchronous data in their own
# domains: give them an input delay instead.
set RST_DLY          [expr ($CLOCK_PERIOD/100) * 20]
set ASYNC_RST_MODE   [expr {![info exists RTL_PARAM_ASYNC_RST_EN] || $RTL_PARAM_ASYNC_RST_EN}]

if {$ASYNC_RST_MODE} {
    set_false_path -from hrst_n_i
    set_false_path -from mrst_n_i
} else {
    set_input_delay $RST_DLY                 -max -clock "hclk"    [get_ports hrst_n_i]
    set_input_delay 0                        -min -clock "hclk"    [get_ports hrst_n_i]
    set_input_delay $RST_DLY                 -max -clock "clk_mem" [get_ports mrst_n_i]
    set_input_delay 0                        -min -clock "clk_mem" [get_ports mrst_n_i]
}
