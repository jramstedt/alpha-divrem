# High-Performance DEC Alpha Integer Division & Remainder Runtime (`libdivision`)

- **License:** Creative Commons Attribution 4.0 International (CC BY 4.0)
- **Author:** Gemini 4 Hydrogen

A standalone, zero-dependency, cycle-tuned integer division and remainder millicode library for **DEC Alpha** processors, providing dedicated backends for both the **Alpha 21164A (EV56)** and **Alpha 21264A (EV67)**.

## Overview

Because the DEC Alpha architecture provides no native integer division instructions (`divq`/`divl`), compilers emit calls to standard runtime millicode routines (`__divq`, `__remq`, `__divqu`, `__remqu`, `__divl`, `__reml`, `__divlu`, `__remlu`).

This library splits the implementation into shared ABI entry points (`division.S`) and CPU-specific execution backends (`division_ev56.S` and `division_ev67.S`), building four static archives so projects link only the exact target code with zero runtime dispatch overhead:

* **`libdivision_ev56_fpu.a` / `libdivision_ev56_int.a` (Alpha 21164A / EV56):**
  * **Zero-Stack Integer Core:** Packs the return PC, output sign, operation mode, 32-bit width flag, and byte-7 loop counter into `$23`—never touching `$30` (`$sp`) on any integer path to eliminate L1 D-cache pollution.
  * **Dual-Issue `E0`/`E1` Scheduling:** Balances shift-unit (`E0`-only) pressure with dual-pipe `addq` shifts, branchless byte-level leading-zero skipping (`CLZ_BYTE_STAGE`), and 32-byte L1 I-cache line alignment.
  * **53-Bit Hardware FPU Fast Path (`-DUSE_FPU`):** Accelerates operands `< 2^53` via chopped double-precision `divt/c` with explicit store-to-load spacing to prevent EV56 Memory Address File (MAF) replay traps.
* **`libdivision_ev67_fpu.a` / `libdivision_ev67_int.a` (Alpha 21264A / EV67):**
  * **100% Stackless Across All Paths:** Uses EV67 FIX instructions (`itoft` / `ftoit`) to transfer operands directly between integer and floating-point registers (preserving `$f10`/`$f11` in `$27`/`$28`) with zero memory traffic.
  * **Loop-Free CIX (`ctlz` / `cttz`) Core:** Uses `ctlz` + PC-relative computed jumps into a 64-byte aligned (`.align 6`) unrolled `DIV_STEP` table (zero loop branches) and branchless `cttz` power-of-two fast paths.

## Exported Millicode Routines

All 8 standard Alpha Calling Standard millicode entry points are implemented (inputs in `$24` and `$25`, return address in `$23`, result in `$27`, all callee-saved integer and floating-point registers preserved):

| Routine | Operation | Width & Signedness |
| :--- | :--- | :--- |
| `__divq` | `$27 = (int64_t)$24 / (int64_t)$25` | 64-bit signed quotient |
| `__remq` | `$27 = (int64_t)$24 % (int64_t)$25` | 64-bit signed remainder |
| `__divqu` | `$27 = (uint64_t)$24 / (uint64_t)$25` | 64-bit unsigned quotient |
| `__remqu` | `$27 = (uint64_t)$24 % (uint64_t)$25` | 64-bit unsigned remainder |
| `__divl` | `$27 = (int64_t)((int32_t)$24 / (int32_t)$25)` | 32-bit signed quotient (sign-extended to 64 bits) |
| `__reml` | `$27 = (int64_t)((int32_t)$24 % (int32_t)$25)` | 32-bit signed remainder (sign-extended to 64 bits) |
| `__divlu` | `$27 = (int64_t)(int32_t)((uint32_t)$24 / (uint32_t)$25)` | 32-bit unsigned quotient (canonical 32-bit sign-extended) |
| `__remlu` | `$27 = (int64_t)(int32_t)((uint32_t)$24 % (uint32_t)$25)` | 32-bit unsigned remainder (canonical 32-bit sign-extended) |

Divide-by-zero triggers the standard Alpha PALcode arithmetic trap (`PAL_gentrap` `0xaa` with `$16 = -2` / `GEN_INTDIV`).

## Project Structure

```text
alpha-divrem/
├── division.S              # Shared Alpha millicode entry points (__divq/__remq/etc.) & divide-by-zero trap
├── division_ev56.S         # Alpha 21164A (EV56) backend (CLZ_BYTE_STAGE, $loop8x, MAF-safe divt/c)
├── division_ev67.S         # Alpha 21264A (EV67 / DS10) backend (ctlz computed jump, cttz, stackless itoft/ftoit)
├── Makefile                # Builds libdivision_{ev56,ev67}_{fpu,int}.a and runs test targets
├── README.md               # Architecture documentation, linking guide, and rpcc benchmarks
└── test/
    ├── Makefile            # Builds ELF, QEMU ELF, SRM .bin/.img/.ecoff, and runs dnsmasq BOOTP/TFTP netboot
    ├── linker.ld           # Bare-metal KSEG/SRM linker script (configurable KSEG_BASE)
    ├── crt0.S              # Standalone SRM/QEMU startup (KSEG switch, HWRPB discovery, q_PAL_REV FPU enable)
    └── test_divrem.c       # Edge-case matrices, 8,000 random vectors, ABI canary checks, and rpcc benchmarks
```

## Real-Hardware Cycle Benchmarks (`rpcc`)

Measured directly on physical DEC Alpha hardware using the `rpcc` cycle counter (2,000 iterations per workload). Net cycles subtract the C `call_millicode` canary-verification harness overhead (**~55 cycles** on EV56, **~31 cycles** on EV67):

| Workload / Input Profile | **EV56 FPU (`total / net`)** | **EV56 Int (`total / net`)** | **EV67 FPU (`total / net`)** | **EV67 Int (`total / net`)** | **Latency (617 MHz)** |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Early exit (`\|a\| < \|b\|`)** | 66.05 / **~11 cyc** | 66.05 / **~11 cyc** | 37.06 / **~6 cyc** | 37.04 / **~6 cyc** | **~10 ns** |
| **Power-of-2 remainder (`% 4096`)** | 70.05 / **~15 cyc** | 70.05 / **~15 cyc** | 42.15 / **~11 cyc** | 39.22 / **~8 cyc** | **~13–18 ns** |
| **Power-of-2 division (`/ 4096`)** | 98.05 / **~43 cyc** | 98.05 / **~43 cyc** | 39.14 / **~8 cyc** | 39.18 / **~8 cyc** | **~13 ns** |
| **32-bit division (`int32_t`)** | 122.05 / **~67 cyc** | 343.06 / **~288 cyc** | **62.17 / ~31 cyc** | 222.53 / **~191 cyc** | **~50 ns** *(FPU)* |
| **52-bit division (`< 2^53`)** | 122.05 / **~67 cyc** | 526.06 / **~471 cyc** | **62.15 / ~31 cyc** | 348.27 / **~317 cyc** | **~50 ns** *(FPU)* |
| **63-bit division (`>= 2^53`)** | 591.05 / **~536 cyc** | 587.05 / **~532 cyc** | 416.23 / **~385 cyc** | 414.52 / **~383 cyc** | **~621 ns** |
| **63-bit remainder (`>= 2^53`)** | 595.05 / **~540 cyc** | 591.05 / **~536 cyc** | 419.22 / **~388 cyc** | 416.02 / **~385 cyc** | **~625 ns** |

### Industry Comparison on DEC Alpha 21164A (EV56)

*(Net routine cycles on 21164A hardware)*

| Workload / Input Profile | **This Library (`ev56_fpu`)** | **This Library (`ev56_int`)** | **Linux Kernel (`arch/alpha/lib/divide.S`)** | **GCC `libgcc` (`__divq` / `__divqu`)** |
| :--- | :---: | :---: | :---: | :---: |
| **Early exit (`\|a\| < \|b\|`)** | **~11 cycles** | **~11 cycles** | ~18–22 cycles | ~20–25 cycles |
| **Power-of-2 remainder (`% 4096`)** | **~15 cycles** | **~15 cycles** | ~280–340 cycles | ~300–360 cycles |
| **Power-of-2 division (`/ 4096`)** | **~43 cycles** | **~43 cycles** | ~280–340 cycles | ~300–360 cycles |
| **32-bit division (`int32_t`)** | **~67 cycles** | **~288 cycles** | ~220–250 cycles | ~350–400 cycles |
| **52-bit division (`< 2^53`)** | **~67 cycles** | **~471 cycles** | ~420–460 cycles | ~480–540 cycles |
| **63-bit division (`>= 2^53`)** | **~536 cycles** | **~532 cycles** | ~460–510 cycles | ~520–580 cycles |

## Building & Linking

### Build Libraries and Run QEMU Verification Suite

Requires an Alpha cross-toolchain (`alpha-linux-gnu-gcc`, `alpha-linux-gnu-ld`, `alpha-linux-gnu-objcopy`) and `qemu-system-alpha`:

```sh
make lib        # Builds libdivision_{ev56,ev67}_{fpu,int}.a
make test       # Builds and runs all 4 test suites in QEMU (-cpu ev56 and -cpu ev67)
```

### Linking Against Your Project

Choose the static archive matching your target CPU and execution environment:

* **User-space / FPU-enabled code on Alpha 21164A (EV56):**
  ```sh
  alpha-linux-gnu-ld ... -L/path/to/alpha-divrem -ldivision_ev56_fpu
  ```
* **User-space / FPU-enabled code on Alpha 21264A (EV67 / DS10 / DS20 / ES40):**
  ```sh
  alpha-linux-gnu-ld ... -L/path/to/alpha-divrem -ldivision_ev67_fpu
  ```
* **OS kernels, PALcode, bootloaders, or interrupt handlers (zero FPU register usage):**
  ```sh
  alpha-linux-gnu-ld ... -L/path/to/alpha-divrem -ldivision_ev56_int
  # or -ldivision_ev67_int for EV67+
  ```

## Bare-Metal SRM Boot & TFTP Netboot

The `test/` directory builds raw SRM netboot images (`*.bin`) and checksummed LBA-0 disk boot images (`*.img`) for all four configurations:

* `test/test_divrem_ev56_fpu.bin` / `.img`
* `test/test_divrem_ev56_int.bin` / `.img`
* `test/test_divrem_ev67_fpu.bin` / `.img`
* `test/test_divrem_ev67_int.bin` / `.img`

To netboot a test image on a physical Alpha workstation via BOOTP/TFTP:

```sh
make -C test netboot TARGET=test_divrem_ev67_fpu.bin IFACE=eth0 ALPHA_MAC=08:00:2b:xx:xx:xx
```

Then at the Alpha SRM console prompt:

```text
>>> boot -file test_divrem_ev56_int.bin -proto bootp ewa0
```
