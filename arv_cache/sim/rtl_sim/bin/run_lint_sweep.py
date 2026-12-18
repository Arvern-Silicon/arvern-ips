#!/usr/bin/env python3
#----------------------------------------------------------------------------
#          _    _           Family:    aRVern System IPs
#         / \__/ \          Script:    run_lint_sweep.py (arv_cache)
#        /   /\   \         --------------------------------------------
#    ===/   /=========      Copyright: (c) 2026, aRVern-dev
#      /   / RV \   \       Contact:   arvernsilicon@gmail.com
#     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
#
# SPDX-License-Identifier: BSD-3-Clause
# Full license text is available in the LICENSE file at the repository root.
#----------------------------------------------------------------------------
# Iterate rtl_configs.CONFIGS and run Verilator --lint-only on both tops
# (arv_icache, arv_dcache) with each config's -G overrides (only the
# parameters that top has). Logs in ./log_lint/<config>__<top>.log, a
# summary table at the end, non-zero exit on any failure.
#----------------------------------------------------------------------------

import shutil
import subprocess
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))
from rtl_configs import CONFIGS, TOPS, for_top   # noqa: E402

CWD = Path.cwd()
LOG_DIR = CWD / "log_lint"
SUBMIT_F = CWD / "submit_lint.f"
WAIVERS = CWD / "waivers.vlt"
FLATTEN = SCRIPT_DIR / "flatten_filelist.py"
FILELIST = (CWD / "../../../rtl/verilog/filelist.f").resolve()


def regenerate_filelist():
    subprocess.run([str(FLATTEN), str(FILELIST), str(SUBMIT_F)], check=True)


def lint_one(label, top, overrides):
    log_path = LOG_DIR / f"{label}__{top}.log"
    cmd = ["verilator", "--lint-only", "-Wall", "-Wpedantic", "--top-module", top]
    cmd += [f"-G{p}={v}" for p, v in sorted(overrides.items())]
    cmd += [str(WAIVERS), "-f", str(SUBMIT_F)]
    with log_path.open("w") as fh:
        fh.write("CMD: " + " ".join(cmd) + "\n")
        fh.write("-" * 78 + "\n")
        fh.flush()
        rc = subprocess.run(cmd, stdout=fh, stderr=subprocess.STDOUT).returncode
    return rc


def fmt(overrides):
    return " ".join(f"{p}={v}" for p, v in sorted(overrides.items())) or "(defaults)"


def main():
    if LOG_DIR.exists():
        shutil.rmtree(LOG_DIR)
    LOG_DIR.mkdir()
    regenerate_filelist()
    results = []
    for label, overrides in CONFIGS:
        for top, params in TOPS:
            ov = for_top(overrides, params)
            print(f"  lint {label:<16} {top:<11} ({fmt(ov)})", end=" ", flush=True)
            rc = lint_one(label, top, ov)
            print("PASS" if rc == 0 else "FAIL")
            results.append((label, top, ov, rc))
    lines = ["=" * 90, f"  arv_cache RTL parameterization lint sweep -- {len(results)} runs", "=" * 90,
             f"{'CONFIG':<16} {'TOP':<11} {'PARAMS':<52} STATUS", "-" * 90]
    fails = 0
    for label, top, ov, rc in results:
        fails += (rc != 0)
        lines.append(f"{label:<16} {top:<11} {fmt(ov):<52} {'PASS' if rc == 0 else 'FAIL'}")
    lines.append("-" * 90)
    lines.append(f"  total: {len(results)}    passed: {len(results) - fails}    failed: {fails}")
    summary = "\n".join(lines)
    print(summary)
    (LOG_DIR / "summary.log").write_text(summary + "\n")
    sys.exit(0 if fails == 0 else 1)


if __name__ == "__main__":
    main()
