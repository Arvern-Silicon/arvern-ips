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
# Module Description : Timing constraints: the system clock, path groups,
#                      boundary I/O delays, and the reset paths. One file for
#                      both tops (arv_dcache, arv_icache): a port list entry
#                      the elaborated top does not have is skipped.
#----------------------------------------------------------------------------

##############################################################################
#                                                                            #
#                            CLOCK DEFINITION                                #
#                                                                            #
##############################################################################

# One clock, hclk_i (PCLK = HCLK). CLOCK_PERIOD (from the library setup file)
# is the memory-controller clock of the sibling arv_sdram_controller flow; the
# cache sits in that flow's hclk domain, CLK_RATIO = 3 times slower, and is
# timed at the same hclk period.
if {![info exists CLOCK_PERIOD]} {
    set CLOCK_PERIOD 9.0
}
set CLK_RATIO 3
set HCLK_PERIOD [expr {$CLOCK_PERIOD * $CLK_RATIO}]

create_clock -name     "hclk"                                 \
             -period   "$HCLK_PERIOD"                         \
             -waveform "0 [expr $HCLK_PERIOD/2]"              \
             [get_ports hclk_i]

##############################################################################
#                                                                            #
#                          CREATE PATH GROUPS                                #
#                                                                            #
##############################################################################

set CLK_PORTS [get_ports {hclk_i}]
group_path -name REGOUT      -to   [all_outputs]
group_path -name REGIN       -from [remove_from_collection [all_inputs] $CLK_PORTS]
group_path -name FEEDTHROUGH -from [remove_from_collection [all_inputs] $CLK_PORTS] -to [all_outputs]


##############################################################################
#                                                                            #
#                          BOUNDARY TIMINGS                                  #
#                                                                            #
##############################################################################

# Ports of the elaborated top among a list (the two tops differ in the
# sideband).
proc cache_ports {names} {
    set found [list]
    foreach p $names {
        if {[sizeof_collection [get_ports -quiet $p]] > 0} { lappend found $p }
    }
    return $found
}

proc cache_in_dly {dly names} {
    foreach p [cache_ports $names] {
        set_input_delay  $dly            -max -clock "hclk"   [get_ports $p]
        set_input_delay  0               -min -clock "hclk"   [get_ports $p]
    }
}

proc cache_out_dly {dly names} {
    foreach p [cache_ports $names] {
        set_output_delay $dly -add_delay -max -clock "hclk"   [get_ports $p]
        set_output_delay 0               -min -clock "hclk"   [get_ports $p]
    }
}

#==========================#
#  AHB-LITE SUBORDINATE    #
#==========================#

# The manager drives the address phase from flops or short decode (40 % of the
# cycle); the cache's HREADYOUT / HRDATA / HRESP reach the manager's and the
# interconnect's next state (40 % left on the output).
set AHB_IN_DLY       [expr ($HCLK_PERIOD/100) * 40]
set AHB_OUT_DLY      [expr ($HCLK_PERIOD/100) * 40]

cache_in_dly  $AHB_IN_DLY  {hsel_i haddr_i htrans_i hsize_i hwrite_i hprot_i hmaster_i hwdata_i hready_i}
cache_out_dly $AHB_OUT_DLY {hreadyout_o hrdata_o hresp_o}

#==========================#
#  MEMORY PORT             #
#==========================#

# The memory port is the arv_sdram_controller request protocol, constrained as
# that flow's request ports, mirrored: the controller's grants and read stream
# arrive at 40 % of the cycle, the cache's request, write stream and valids
# leave 40 % to the controller.
set PORT_IN_DLY      [expr ($HCLK_PERIOD/100) * 40]
set PORT_OUT_DLY     [expr ($HCLK_PERIOD/100) * 40]

cache_in_dly  $PORT_IN_DLY  {mreq_ready_i mwready_i mrvalid_i mrdata_i mrlast_i mrerr_i}
cache_out_dly $PORT_OUT_DLY {mreq_valid_o mreq_addr_o mreq_len_o mreq_write_o mreq_wrap_o
                             mwvalid_o mwdata_o mwstrb_o}

#==========================#
#  CACHE MEMORIES          #
#==========================#

# The tag and data RAMs sit next to the cache: their outputs arrive after the
# macro's clock-to-output (30 % of the cycle), the enables, write enables,
# address and write data leave 30 % for the macro's setup. In the LATE hit
# modes the read data reach HREADYOUT / HRDATA through the tag compare and the
# way select in the same cycle.
set RAM_IN_DLY       [expr ($HCLK_PERIOD/100) * 30]
set RAM_OUT_DLY      [expr ($HCLK_PERIOD/100) * 30]

cache_in_dly  $RAM_IN_DLY  {tag_rdata_i data_rdata_i}
cache_out_dly $RAM_OUT_DLY {tag_en_o tag_we_o tag_addr_o tag_wdata_o
                            data_en_o data_we_o data_addr_o data_wdata_o}

#==========================#
#  APB4 COMPLETER          #
#==========================#

# PCLK = HCLK. The bridge drives the APB signals from flops.
set APB_IN_DLY       [expr ($HCLK_PERIOD/100) * 40]
set APB_OUT_DLY      [expr ($HCLK_PERIOD/100) * 40]

cache_in_dly  $APB_IN_DLY  {psel_i penable_i paddr_i pwrite_i pwdata_i pstrb_i pprot_i psmode_i}
cache_out_dly $APB_OUT_DLY {pready_o prdata_o pslverr_o}

#==========================#
#  SIDEBAND                #
#==========================#

# Core and cache-to-cache sideband, clock request and performance event: flop
# or short logic on either side.
set SB_IN_DLY        [expr ($HCLK_PERIOD/100) * 40]
set SB_OUT_DLY       [expr ($HCLK_PERIOD/100) * 40]

cache_in_dly  $SB_IN_DLY  {cache_inst_discard_i cache_inst_inval_i snoop_valid_i snoop_addr_i
                           clean_req_i}
cache_out_dly $SB_OUT_DLY {wbuf_empty_o snoop_valid_o snoop_addr_o late_err_o clean_ack_o
                           hpm_event_o hclk_en_o}


#===============#
#    RESETS     #
#===============#

# THE RESET FALSE PATH IS CONDITIONAL ON THE RESET STYLE.
#
# With ASYNC_RST_EN=1 both resets drive asynchronous clear pins and there is
# nothing to time. With ASYNC_RST_EN=0 they are synchronous data in the hclk
# domain: give them an input delay instead.
set RST_DLY          [expr ($HCLK_PERIOD/100) * 20]
set ASYNC_RST_MODE   [expr {![info exists RTL_PARAM_ASYNC_RST_EN] || $RTL_PARAM_ASYNC_RST_EN}]

if {$ASYNC_RST_MODE} {
    set_false_path -from hrst_n_i
    set_false_path -from porst_n_i
} else {
    set_input_delay $RST_DLY                 -max -clock "hclk"    [get_ports hrst_n_i]
    set_input_delay 0                        -min -clock "hclk"    [get_ports hrst_n_i]
    set_input_delay $RST_DLY                 -max -clock "hclk"    [get_ports porst_n_i]
    set_input_delay 0                        -min -clock "hclk"    [get_ports porst_n_i]
}
