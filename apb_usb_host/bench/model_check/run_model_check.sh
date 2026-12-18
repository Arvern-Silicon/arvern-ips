#!/usr/bin/env bash
#----------------------------------------------------------------------------
# aRVern System IPs - apb_usb_host
# SPDX-License-Identifier: BSD-3-Clause
#----------------------------------------------------------------------------
# Validates the usb_ls_dev device model against the nand2mario usb_hid_host
# core (Icarus Verilog), in the version adapted for the aRVern Tang Console
# (split D+/D- pads, 12 MHz clock enable). One simulation per scenario.
#
# The core is not part of this repository. Set USB_HID_HOST_DIR to a folder
# holding usb_hid_host.v and usb_hid_host_rom.v; without it, the script takes
# the adapted files from the arvern-soc history (the commit before they were
# replaced by apb_usb_host) into $OUT_DIR/usb_hid_host.
#
#   ./run_model_check.sh              all scenarios
#   ./run_model_check.sh kbd pad      the named scenarios
#   ./run_model_check.sh -dump kbd    also write tb_model_check.vcd
#   PLUSARGS="+VERB=2 +SEED=3" ./run_model_check.sh kbd   extra plusargs
#
# Scenarios: kbd mouse pad fast slow delay. Logs and the build go to
# $OUT_DIR (default ./build). Exit status 0 when every scenario passes.
#----------------------------------------------------------------------------
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
BENCH=$HERE/../verilog
OUT=${OUT_DIR:-$HERE/build}
SOC=$HERE/../../../../arvern-soc
SOC_REV=b177adf^
SOC_PATH=fpga/sipeed_tang_console_138k/rtl/verilog/usb_hid_host
CORE=${USB_HID_HOST_DIR:-$OUT/usb_hid_host}
ALL="kbd mouse pad fast slow delay"

DUMP=""
SCENS=""
for a in "$@"; do
  case "$a" in
    -dump) DUMP="+DUMP" ;;
    *)     SCENS="$SCENS $a" ;;
  esac
done
[ -z "$SCENS" ] && SCENS=$ALL

if [ -z "${USB_HID_HOST_DIR:-}" ] && [ ! -f "$CORE/usb_hid_host.v" ]; then
  mkdir -p "$CORE"
  for f in usb_hid_host.v usb_hid_host_rom.v; do
    git -C "$SOC" show "$SOC_REV:$SOC_PATH/$f" > "$CORE/$f" 2>/dev/null || {
      rm -f "$CORE/$f"
      echo "cannot take $f from the arvern-soc history; set USB_HID_HOST_DIR"; exit 2; }
  done
fi
for f in "$CORE/usb_hid_host.v" "$CORE/usb_hid_host_rom.v"; do
  if [ ! -f "$f" ]; then echo "missing $f (set USB_HID_HOST_DIR)"; exit 2; fi
done

mkdir -p "$OUT"
echo "== compile"
iverilog -g2005 -I"$BENCH" -s tb_model_check -o "$OUT/tb_model_check.vvp" \
  "$BENCH/timescale.v" \
  "$HERE/tb_model_check.v" \
  "$BENCH/usb_ls_dev.v" \
  "$CORE/usb_hid_host.v" \
  "$CORE/usb_hid_host_rom.v" || { echo "compile failed"; exit 2; }

fail=0
for s in $SCENS; do
  log="$OUT/$s.log"
  echo "== $s"
  ( cd "$OUT" && vvp -n tb_model_check.vvp +SCEN="$s" $DUMP ${PLUSARGS:-} ) > "$log" 2>&1
  line=$(grep "^MODEL_CHECK" "$log" | tail -1)
  if [ -z "$line" ]; then
    echo "MODEL_CHECK $s: FAIL (no verdict, see $log)"
    fail=1
  else
    echo "$line"
    case "$line" in *": PASS"*) ;; *) fail=1 ;; esac
  fi
  # checker counts of the model
  sed -n '/checker     enabled  count/,/total (enabled checkers)/p' "$log" | sed 's/^/    /'
done

if [ $fail -eq 0 ]; then echo "ALL PASS"; else echo "SOME FAILED"; fi
exit $fail
