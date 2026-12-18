#!/bin/bash
#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Module:    rtlsim
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# File Name          : rtlsim.sh
# Module Description : RTL simulation driver script.
#----------------------------------------------------------------------------

###############################################################################
#                            Parameter Check                                  #
###############################################################################
#----------------------------------------------------------------------------
# Memory guard: the simulator is killed above ARV_SIM_MEM_MB of resident memory
# (default 4096). A zero-delay loop in the design makes the simulator's event
# queue grow without bound; this turns it into a failing test instead of an
# exhausted machine. Ctrl-C still stops the simulation.
#----------------------------------------------------------------------------
arv_sim_guard() {
    local lim_mb=${ARV_SIM_MEM_MB:-4096}
    "$@" &
    local pid=$!
    ( while kill -0 $pid 2>/dev/null; do
          rss=$(ps -o rss= -p $pid 2>/dev/null | tr -d ' ')
          if [ -n "$rss" ] && [ "$rss" -gt $(( lim_mb * 1024 )) ]; then
              kill -9 $pid 2>/dev/null
              echo "ERROR: simulation killed by the memory guard: $(( rss / 1024 )) MB resident (limit ${lim_mb} MB, ARV_SIM_MEM_MB)"
              exit 0
          fi
          sleep 1
      done ) &
    local wd=$!
    trap "kill -9 $pid $wd 2>/dev/null; exit 130" INT TERM
    wait $pid
    local st=$?
    trap - INT TERM
    kill $wd 2>/dev/null
    wait $wd 2>/dev/null
    return $st
}

EXPECTED_ARGS=3
if [ $# -ne $EXPECTED_ARGS ]; then
  echo "ERROR    : wrong number of arguments"
  echo "USAGE    : rtlsim.sh <verilog stimulus file> <submit file>   <seed>"
  echo "Example  : rtlsim.sh ./stimulus.v            ../../../bench/verilog/submit.f  123"
  echo "VERILOG_SIMULATOR env keeps simulator name iverilog/cver/verilog/ncverilog/vsim/vcs"
  exit 1
fi


###############################################################################
#                     Check if the required files exist                       #
###############################################################################

if [ ! -e $1 ]; then
    echo "Verilog stimulus file $1 doesn't exist"
    exit 1
fi
if [ ! -e $2 ]; then
    echo "Verilog submit file $2 doesn't exist"
    exit 1
fi


###############################################################################
#               Flatten the submit filelist to absolute paths                 #
###############################################################################
# Each IP's rtl/verilog/filelist.f uses paths relative to the filelist's own
# directory (Option-2 portable-filelist scheme).  flatten_filelist.py walks
# the -f tree, resolves every entry against its containing filelist's dir,
# and emits one absolute-path flat file safe to pass to any simulator
# regardless of cwd.
#
# The flattened result is dropped into the cwd as `submit_sim.f` so it's
# easy to inspect for debugging (e.g. when a file is mis-located or a
# nested -f doesn't resolve).  The file is overwritten on every run.

FLATTEN_PY="$(dirname "$(realpath "$0")")/flatten_filelist.py"
SUBMIT_F="./submit_sim.f"
"$FLATTEN_PY" "$2" "$SUBMIT_F" >/dev/null


###############################################################################
#                         Start verilog simulation                            #
###############################################################################

# Extra build-time defines (e.g. "-D ASYNC_RST_EN=0") passed through verbatim to
# the compile command.  No-op when SIM_EXTRA_DEFINES is unset/empty.
EXTRA_DEFINES=${SIM_EXTRA_DEFINES:-}

if [ "${VERILOG_SIMULATOR:-iverilog}" = verilator ]; then

    rm -rf obj_vl
    NODUMP=${SIMULATION_NODUMP-0}
    if [ $NODUMP -eq 1 ]; then
        vargs="+define+NODUMP"
    else
        vargs="--trace"
    fi
    VL_DEFINES=$(echo "$EXTRA_DEFINES" | sed -e 's/-D \([^ ]*\)/+define+\1/g')
    verilator --binary --timing -O3 -j 4 --x-initial unique -Wno-fatal -Wno-TIMESCALEMOD -Wno-LATCH -Wno-WIDTHEXPAND \
              --quiet-exit +define+SEED=$3 $vargs $VL_DEFINES +incdir+. \
              "$(dirname "$(realpath "$0")")/cov_public.vlt" -f $SUBMIT_F \
              --top-module tb_apb_usb_host --Mdir obj_vl -o sim > verilator_build.log 2>&1 || {
        cat verilator_build.log
        echo "ERROR: Verilator build failed"
        exit 1
    }
    exec ./obj_vl/sim +verilator+rand+reset+2 +verilator+seed+$(( ($3 & 0x7FFFFFFF) % 2147483646 + 1 ))

elif [ "${VERILOG_SIMULATOR:-iverilog}" = iverilog ]; then

    rm -rf simv

    NODUMP=${SIMULATION_NODUMP-0}
    if [ $NODUMP -eq 1 ]
      then
        iverilog -o simv -c $SUBMIT_F -D SEED=$3 -D NODUMP $EXTRA_DEFINES
      else
        iverilog -o simv -c $SUBMIT_F -D SEED=$3 $EXTRA_DEFINES
    fi

    if [[ $(uname -s) == CYGWIN* ]];
    then
     	vvp.exe ./simv
    else
        arv_sim_guard ./simv
    fi

else

    NODUMP=${SIMULATION_NODUMP-0}
    if [ $NODUMP -eq 1 ] ; then
       vargs="+define+SEED=$3 +define+NODUMP"
    else
       vargs="+define+SEED=$3"
    fi

   case $VERILOG_SIMULATOR in
    cver* )
       vargs="$vargs +define+VXL +define+CVER" ;;
    verilog* )
       vargs="$vargs +define+VXL" ;;
    ncverilog* )
       rm -rf INCA_libs
       vargs="$vargs +access+r +svseed=$3 +nclicq +define+TRN_FILE" ;;
    vcs* )
       rm -rf csrc simv*
       vargs="$vargs -lca -debug_access+all -sverilog +define+VPD_FILE" ;;
    vsim* )
       # Modelsim
       if [ -d work ]; then  vdel -all; fi
       vlib work
       exec vlog +acc=prn -f $SUBMIT_F $vargs -R -c -do "run -all" ;;
    isim )
       # Xilinx simulator
       rm -rf fuse* isim*
       fuse tb_apb_usb_host -prj $SUBMIT_F -o isim.exe -i ../../../bench/verilog/ -i ../../../rtl/verilog/
       echo "run all" > isim.tcl
       ./isim.exe -tclbatch isim.tcl
       exit
   esac

   echo "Running: $VERILOG_SIMULATOR -f $SUBMIT_F $vargs"
   exec $VERILOG_SIMULATOR -f $SUBMIT_F $vargs
fi
