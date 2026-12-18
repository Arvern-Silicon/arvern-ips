<p align="center">
  <img src="arv_custom_csr/doc/img/aRVern_light.png" alt="aRVern" width="220">
</p>

<h1 align="center">arvern-ips</h1>

<p align="center">
  Open-source Verilog IP library for the
  <strong>aRVern</strong> RISC-V ecosystem.
</p>

---

## IPs in this repository

| IP                    | Description                                                                                                                | Documentation                                                                                  |
|-----------------------|----------------------------------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------|
| ***AHB fabric and memories*** | | |
| `ahb_interconnect`    | AHB-Lite multi-manager / multi-subordinate fabric in three interchangeable variants (generic, hiperf, fused), with a built-in default subordinate that answers unmapped addresses with ERROR. | [`ahb_interconnect/doc/ahb_interconnect.md`](https://arvern-silicon.com/docs/ips/ahb_interconnect/)         |
| `ahb_rom_controller`  | AHB-Lite subordinate in front of a synchronous ROM, with single-cycle read latency.    | [`ahb_rom_controller/doc/ahb_rom_controller.md`](https://arvern-silicon.com/docs/ips/ahb_rom_controller/) |
| `ahb_sram_controller` | AHB-Lite SRAM controller with byte-enable writes and a 1-deep pause buffer that resolves read-after-write hazards on the shared SRAM port. | [`ahb_sram_controller/doc/ahb_sram_controller.md`](https://arvern-silicon.com/docs/ips/ahb_sram_controller/) |
| `arv_sdram_controller` | SDR SDRAM controller for one or two x16 devices: one to four request/burst ports for caches and other managers, a memory clock 1 to 4 times the system clock, hardware initialisation and refresh. `arv_sdram_ahb_port` adds an AHB-Lite subordinate for uncached access. | [`arv_sdram_controller/doc/arv_sdram_controller.md`](https://arvern-silicon.com/docs/ips/arv_sdram_controller/) |
| `arv_cache` | Instruction and data caches for the aRVern core (`arv_icache`, `arv_dcache`): AHB-Lite subordinates on the core's two buses, filled through the request/burst port of `arv_sdram_controller`. 1, 2 or 4 ways; write-through or write-back on the data side; APB4 maintenance registers and counters. The tag and data RAMs sit outside the IP, on a RAM port (a behavioural model is provided). | [`arv_cache/doc/arv_cache.md`](https://arvern-silicon.com/docs/ips/arv_cache/) |
| ***AHB system peripherals*** | | |
| `ahb_aclint`          | RISC-V ACLINT (Advanced Core-Local INTerruptor) as one AHB-Lite subordinate holding the MSWI, MTIMER and SSWI banks. MTIME counts on an always-on low-frequency clock, so the timer can wake the core from WFI while the main oscillator is off. | [`ahb_aclint/doc/ahb_aclint.md`](https://arvern-silicon.com/docs/ips/ahb_aclint/) |
| `ahb_plic`            | RISC-V PLIC (Platform-Level Interrupt Controller) as a single AHB-Lite subordinate, routing level-triggered interrupt sources to one M-mode and one optional S-mode context per hart. SiFive-compatible address layout, so mainstream PLIC drivers (Linux, OpenSBI, FreeRTOS, Zephyr) work unchanged. | [`ahb_plic/doc/ahb_plic.md`](https://arvern-silicon.com/docs/ips/ahb_plic/) |
| `ahb_periph_example`  | Reference AHB-Lite subordinate with 8 read-write and 8 read-only 32-bit registers and an `MDELEG` register that gates accesses by the manager's privilege level. The starting template for new AHB peripherals. | [`ahb_periph_example/doc/ahb_periph_example.md`](https://arvern-silicon.com/docs/ips/ahb_periph_example/) |
| ***APB peripherals*** | | |
| `ahb_apb_bridge`      | AHB-Lite subordinate driving up to sixteen APB4 completers, each in its own power-of-two window; the AHB response is registered, so slow peripherals stay off the AHB return path. Writes are not posted: an APB error reaches the manager with its transfer. | [`ahb_apb_bridge/doc/ahb_apb_bridge.md`](https://arvern-silicon.com/docs/ips/ahb_apb_bridge/) |
| `apb_periph_example`  | Reference APB4 completer with the register map and `MDELEG` privilege gate of `ahb_periph_example`, answering refused accesses with `PSLVERR`. The starting template for peripherals behind `ahb_apb_bridge`. | [`apb_periph_example/doc/apb_periph_example.md`](https://arvern-silicon.com/docs/ips/apb_periph_example/) |
| `apb_gpio`            | General-purpose I/O for up to 32 pins (APB4 completer): output value and enable per pin, synchronised inputs, rising/falling-edge and high/low-level interrupts with one line per pin (PLIC-ready) plus a combined line, up to four alternate functions per pin, an `MDELEG` privilege gate, and an always-on input path with an asynchronous wake request. | [`apb_gpio/doc/apb_gpio.md`](https://arvern-silicon.com/docs/ips/apb_gpio/) |
| `apb_i2c`             | I2C controller (APB4 completer): Standard-mode, Fast-mode and Fast-mode Plus from programmable counts of the APB clock, a command FIFO whose entries are bus operations (START, a byte written or 1–256 bytes read, STOP), so a whole register access runs from one burst of writes; receive FIFO with thresholds and one interrupt line, clock stretching, spike filter, timeout, not-acknowledge handling, abort and bus recovery, an `MDELEG` privilege gate. | [`apb_i2c/doc/apb_i2c.md`](https://arvern-silicon.com/docs/ips/apb_i2c/) |
| `apb_i2s`             | Serial-audio controller (APB4 completer): master, bit and word clocks from the APB clock, I2S, left/right-justified and DSP/PCM formats with 32- or 16-bit slots, chosen by software, 16-bit stereo or packed mono samples, transmit and receive FIFOs with thresholds and one interrupt line, loopback and an `MDELEG` privilege gate. | [`apb_i2s/doc/apb_i2s.md`](https://arvern-silicon.com/docs/ips/apb_i2s/) |
| `apb_spi`             | SPI controller (APB4 completer): serial clock from the APB clock, all four clock modes, single, dual and quad lanes, up to eight chip selects with programmable timing, and a transmit FIFO whose entries are commands (transmit, receive, dummy clocks, poll), so a whole SD-card or flash transaction runs under one chip select; receive FIFO with thresholds and one interrupt line, 3-wire mode, an `MDELEG` privilege gate. | [`apb_spi/doc/apb_spi.md`](https://arvern-silicon.com/docs/ips/apb_spi/) |
| `apb_uart`            | UART (APB4 completer): 5–8 data bits, no / even / odd parity, 1 or 2 stop bits, a fractional baud divider of the APB clock with 16 ticks per bit and a 3-sample majority on receive; transmit and receive FIFOs with thresholds and one interrupt line, framing / parity / break flags carried with each received byte, receive timeout, break generation, RTS / CTS flow control, loopback, an `MDELEG` privilege gate. | [`apb_uart/doc/apb_uart.md`](https://arvern-silicon.com/docs/ips/apb_uart/) |
| `apb_usb_host`        | USB host (APB4 completer) for one low-speed HID device (keyboard, mouse, gamepad), from two pads without an external PHY: attachment, bus reset and enumeration in hardware, then raw HID reports to software; bounded retries, fault recovery and an `MDELEG` privilege gate. | [`apb_usb_host/doc/apb_usb_host.md`](https://arvern-silicon.com/docs/ips/apb_usb_host/) |
| ***Core-side*** | | |
| `arv_custom_csr`      | Custom CSR bank for the core's custom CSR interface, with a configurable number of user-, supervisor- and machine-mode read-only and read-write registers. | [`arv_custom_csr/doc/arv_custom_csr.md`](https://arvern-silicon.com/docs/ips/arv_custom_csr/)                 |
| `arv_dtm`             | Debug Transport Modules (DTMs) for the aRVern core's external debug: four interchangeable transports, one selected by the build-time `DTM_TYPE` parameter of the `arv_dtm` wrapper. **JTAG** (RISC-V Debug Spec 1.0: OpenOCD with any adapter it supports, a J-Link, or [`arvern-tools`](https://github.com/Arvern-Silicon/arvern-tools) with an FT232H); 2-pin IEEE 1149.7 **cJTAG** (a J-Link with SEGGER Ozone or the J-Link GDB Server; not `arvern-tools`); non-standard **UART** and **I2C** transports for boards without a JTAG probe, driven by `arvern-tools`. | [`arv_dtm/doc/arv_dtm.md`](https://arvern-silicon.com/docs/ips/arv_dtm/) |
| ***Shared library*** | | |
| `arv_primitives`      | Shared primitives library (not a standalone IP): the reset-style-selectable flip-flops `arv_ipdff` / `arv_ipdff_sinit`, the 2-FF clock-domain-crossing synchroniser `arv_synchronizer`, the clock gate `arv_cgate`, and the `arv_and` / `arv_or` gate primitives, plus two reference blocks built from them: the reset generator `arv_reset_gen` and the oscillator controller `arv_osc_ctrl`. Every other IP depends on it. | [`arv_primitives/doc/arv_primitives.md`](https://arvern-silicon.com/docs/ips/arv_primitives/) |

## Release notes

Latest release: **1.2.0**.

What changed in each release, and how to upgrade: [`CHANGELOG.md`](CHANGELOG.md).

## Repository layout

Each IP follows this layout (`arv_primitives` has no `lint/`, `synthesis/` or `sw/`):

```
<ip_name>/
├── rtl/verilog/             RTL sources (.v) + filelist.f
├── bench/verilog/           Testbench sources
├── doc/                     Markdown documentation
├── lint/vc_static/          Sign-off lint (Synopsys VC Static)
├── sim/rtl_sim/             Simulation flow (run/, src/, bin/)
├── sw/                      C driver (include/, src/), where the IP has one
└── synthesis/synopsys/      Synthesis flow (Design Compiler)
```

**C drivers.** `ahb_aclint`, `ahb_plic`, `ahb_periph_example`, `apb_periph_example`, `apb_gpio`, `apb_i2c`, `apb_i2s`, `apb_spi`, `apb_uart` and `apb_usb_host` ship a register map
(`<ip>_regs.h`) and a driver in `sw/`: C11, no `malloc`, buildable for RV32E. Each driver
depends only on its own IP. Interrupt handling uses the trap layer of the
[aRVern core support library](https://github.com/Arvern-Silicon/arvern/tree/main/sw); the core's
[software guide](https://arvern-silicon.com/docs/core/software_guide/#14-c-support-library-and-ip-drivers)
shows the two together. Each `sw/README.md` lists the functions.

The primitives library `arv_primitives/` is the **single place to apply technology or physical-design
rules** (`dont_touch`/`size_only`, a library ICG, a hardened synchroniser, a different
reset style). See [`arv_primitives.md`](https://arvern-silicon.com/docs/ips/arv_primitives/) and
[Reset architecture](#reset-architecture).

## Synthesis

The Design Compiler flow of every IP (all but `arv_primitives`, which has none)
selects the target technology through a library flavour file.

Each IP ships only the library template
`synthesis/synopsys/libraries/setup_lib_example.tcl`; the default flavour file
`setup_lib_default.tcl` is absent, because it names your
technology. Create it for your environment before the first run:

```bash
cd <ip_name>/synthesis/synopsys
cp libraries/setup_lib_example.tcl libraries/setup_lib_default.tcl
$EDITOR libraries/setup_lib_default.tcl    # .db paths, library names, opcons, period
```

```bash
./run_syn                         # default flavor (lib_default)
./run_syn -lib <flavor>           # synthesise with a specific library flavor
./run_syn -lib <flavor> -i        # interactive (keep dc_shell open after synthesis)
```

The file named `setup_lib_default.tcl` is the default; any other
`setup_<flavor>.tcl` is selected with `-lib <flavor>`. Without a flavour file,
`./run_syn` stops with "Unknown library flavor" and prints the flavours it found.
To add a technology, put its `setup_<flavor>.tcl` in the same directory. Foundry
`.db` files are typically symlinked in, to avoid copying them into every IP.

## Simulation and regression

Each IP's lint, simulation and regression commands run from its
`sim/rtl_sim/run/`:

```bash
cd <ip_name>/sim/rtl_sim/run
./run_lint                   # Verilator --lint-only
./run <testname>             # run a single test
./run_all                    # full regression (all tests × variants)
./run_all -cov               # line / branch / toggle coverage (Verilator)
```

`arv_primitives` has only `run_lint` and `run_all`.

A memory guard kills an Icarus Verilog or Verilator simulation whose resident memory
passes `ARV_SIM_MEM_MB` megabytes (4096 by default), and the run ends with
`ERROR: simulation killed by the memory guard`: a zero-delay loop in the design would
otherwise grow the event queue until the machine runs out of memory. Raise the limit for
a run that needs more, e.g. `ARV_SIM_MEM_MB=8192 ./run <test>`.

Every IP with a simulation flow reaches **100 % line, branch and toggle coverage**
over its configuration sweep; each exclusion is justified in the IP's
`sim/rtl_sim/run/waivers_cov.md`. `arv_primitives` has no coverage flow of its own: it is
exercised through every IP that instantiates it.

Each test run writes the filelist the simulator reads, with flattened absolute
paths, to `run/submit_sim.f`; `sim/rtl_sim/bin/flatten_filelist.py` generates it
from `submit.f`.

## Reset architecture

Every IP has a build-time parameter that selects the reset style: **`ASYNC_RST_EN`**
on every IP top except `arv_dtm`, which uses **`ARST_EN`**, the name used in
`arv_primitives`:

| Value | Reset style | Reset assertion |
|-------|-------------|-----------------|
| `1` (default) | asynchronous active-low | takes effect immediately, independent of the clock |
| `0`           | synchronous  | sampled on a clock edge |

The parameter reaches every flop through the **`arv_ipdff`** primitive, a
flip-flop with enable whose `generate` selects the asynchronous- or
synchronous-reset `always` block. Clock-domain-crossing synchronisers use
**`arv_synchronizer`**, which follows the same parameter. One top-level parameter
therefore sets the reset style of the whole IP: no IP mixes the two.

## SoC integration (FuseSoC)

Each IP has a FuseSoC `.core` manifest at its top level, for projects that
bring the IPs into their own build flow. The manifest lists the RTL files and
provides a `lint` target.

```bash
# One-time: register this library with FuseSoC
fusesoc library add aRVern_ips /path/to/aRVern/arvern-ips

# Lint any IP (smoke test that the RTL elaborates clean)
fusesoc run --target=lint arvern:ips:ahb_rom_controller

# Export the RTL filelist for use in your own tool flow
fusesoc run --target=lint --setup arvern:ips:ahb_rom_controller
# -> build/arvern_ips_ahb_rom_controller_1.0.0/lint/arvern_ips_ahb_rom_controller_1.0.0.vc
# -> build/arvern_ips_ahb_rom_controller_1.0.0/lint/src/.../rtl/verilog/*.v
```

The `--setup` form stops before invoking the tool and leaves a filelist and a
copy of the RTL files, for any tool that accepts a `.f` filelist.

Most IPs have a single `lint` target. The AHB interconnect has one per
fabric variant (`lint`, `lint_hiperf`, `lint_fused`) plus `lint_x_split`
for the executable-manager split. `arv_dtm` has one per transport
(`lint_jtag`, `lint_cjtag`, `lint_uart`, `lint_i2c`) plus `lint_wrapper`
for the selectable `arv_dtm` top. `arv_cache` has no `lint` target: use
`lint_icache` and `lint_dcache`. `apb_i2s` and `apb_spi` add `lint_core`, and
`arv_sdram_controller` adds `lint_ahb_port`. To list the targets of an IP:

```bash
fusesoc core-info <vlnv>
```

**Scope of the `.core` files:** the RTL file list and lint only. Simulation and
regression use the flow described above, which does not use FuseSoC.

## Licence

BSD 3-Clause — see [`LICENSE`](LICENSE).
