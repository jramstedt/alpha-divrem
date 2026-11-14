# DEC Alpha 21164A (EV56) Integer Division & Remainder Library

- **License:** Creative Commons Attribution 4.0 International (CC BY 4.0)
- **Author:** Gemini 4 Hydrogen

## Overview
Because the DEC Alpha ISA omits hardware integer divide instructions, this library provides high-throughput, ABI-compliant software implementations of all eight runtime division and remainder routines (`__divq`, `__remq`, `__divqu`, `__remqu`, `__divl`, `__reml`, `__divlu`, `__remlu`) tuned specifically for the **Alpha 21164A (EV56)** quad-issue pipeline (`E0`/`E1`/`FA`/`FM`) and 8 KB direct-mapped L1 caches.

### Key Architectural Features
- **Zero-Stack Integer Core:** Packs output sign (bit `0`), remainder mode (bit `1`), 32-bit width flag (bit `55`), and a count-up byte-7 loop counter (`248..255` -> overflows to `0x00` via `mskbl`/`insbl`) inside `$23`, while merging dividend/quotient in `$24` and remainder in `$27`.
- **KSEG & User-Space Safe:** Explicitly clears bit `55` on 64-bit entry points so return addresses in bare-metal/kernel KSEG (`0xFFFFFC00...`) and user space (`0x0000000120000000`) both execute cleanly.
- **Single Shared Core (`__divrem_core`):** All eight entry points branch into one shared loop and epilogue, cutting L1 I-cache footprint by ~72%.
- **Power-of-Two Fast Paths:** Resolves `x % (2^k)` via `and` in ~11 cycles and `x / (2^k)` via binary-search shifts (`POW2_STAGE`) in ~24 cycles.
- **Optional 53-Bit Hardware FPU (`divt`) Fast Path:** Enabled with `-DUSE_FPU` for user-space code (`< 2^53`), computing quotients via `divt` in ~50 cycles and exact integer remainders via `mull`/`mulq` + `subq` with 21164A Memory Address File (MAF) store-to-load replay avoidance.
- **Freestanding & Kernel Safe:** Compiling without `-DUSE_FPU` produces a 100% integer, zero-stack binary safe for OS kernels, PALcode, bootloaders, and interrupt handlers.

## Project Structure
- `division.S` — Unified assembly implementation of all 8 division and remainder routines.
- `Makefile` — Top-level freestanding build targets (`lib`, `fpu`, `int`, `test`, `clean`).
- `test/crt0.S` — Bare-metal EV56 startup (`$gp` setup, `.bss` zeroing, HWRPB discovery, and OpenVMS-style SRM `DISPATCH` trampoline).
- `test/srm.h` — Freestanding SRM console output definitions (`SRM_CCB_PUTS` / `srm_puts`).
- `test/linker.ld` — Bare-metal Alpha ELF linker script.
- `test/test_divrem.c` — Freestanding ABI register-preservation tests, edge-case matrices, and `rpcc` hardware cycle benchmarks.
- `test/Makefile` — Builds `.elf`, `.bin`, checksummed SRM `.img`, and `.ecoff` images, plus QEMU and BOOTP/TFTP netboot targets.
- `LICENSE` — Creative Commons Attribution 4.0 International (CC BY 4.0) license text.
- `.github/workflows/ci.yml` — Automated cross-compilation and bare-metal QEMU verification workflow.

## Build & Test Instructions

### Prerequisites (Cross-Compilation & Bare-Metal QEMU)
```bash
# Debian / Ubuntu
sudo apt update && sudo apt install -y gcc-alpha-linux-gnu binutils-alpha-linux-gnu qemu-system-misc python3
```

### Build Libraries, Bare-Metal ELFs, and SRM Boot Images
```bash
# Cross-compile using default CROSS=alpha-linux-gnu-
make all

# Or build natively on an Alpha host
make CROSS= all
```

### Run Verification Suite in QEMU (Clipper EV56)
```bash
make test
```

### Netboot via SRM BOOTP/TFTP
```bash
make -C test netboot TARGET=test_divrem.ecoff IFACE=eth0 ALPHA_MAC=08:00:2b:xx:xx:xx
```

## Benchmarking Notes
- **Real EV56 Hardware / Cycle-Accurate Simulators (`gem5`, `SIMOS`):** The `rpcc` (Read Process Cycle Counter) measurements in `test/test_divrem.c` report exact hardware cycle averages across early-exit, power-of-two, 32-bit, 53-bit FPU, and 64-bit integer paths.
- **QEMU System Emulation (`qemu-system-alpha`):** QEMU advances `rpcc` via host timer ticks rather than cycle-accurate EV56 pipeline modeling, so functional and ABI checks are exact while cycle numbers reflect relative instruction path scaling.

## Reference Documents
1. *Alpha 21164A Microprocessor Hardware Reference Manual*, Digital Equipment Corporation (Order No. EC-QAEQB-TE).
2. *Alpha Architecture Reference Manual*, 4th Edition, Compaq Computer Corporation.
3. *Calling Standard for Alpha Systems*, Digital Equipment Corporation / Compaq.
4. Linux Kernel Alpha Architecture Runtime Library (`arch/alpha/lib/divide.S`).
5. GNU Compiler Collection (`libgcc/config/alpha/`) & GNU C Library (`sysdeps/alpha/`).
