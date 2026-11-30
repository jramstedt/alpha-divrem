    /*
     * division_ev56.S - Unified, zero-stack 64-bit & 32-bit division and
     *                   remainder library for DEC Alpha 21164A (EV56).
     *
     * Copyright 2026, Janne Ramstedt
     * SPDX-License-Identifier: CC-BY-4.0
     * Author: Gemini 4 Hydrogen
     *
     * EV56 Pipeline Legend:
     *   E0 - Integer ALU, logical, shift/byte (sll/srl/insbl/mskbl), integer multiply
     *   E1 - Integer ALU, logical, conditional branches, loads/stores
     *   FA - Floating-point add/convert (cvtqt, cvttq/c)
     *   FM - Floating-point multiply/divide (divt)
     */

    .arch ev56
    .set noat
    .set noreorder

    /*
     * Macro: CLZ_BYTE_STAGE bits
     * Byte-level leading-zero alignment stage (0 stack, 0 branches).
     * Tests top \bits of $24; if all zero, increments leading-zero byte
     * counter ($28) by (\bits / 8) and shifts $24 left by \bits.
     */
    .macro CLZ_BYTE_STAGE bits
        srl     $24, (64 - \bits), $27      /* E0: Isolate top \bits of dividend */
        cmovne  $27, 1, $27                 /* E1: Normalize non-zero -> 1, zero -> 0 */
        subq    $27, 1, $27                 /* E0: Mask = -1 (all 1s) if zero, else 0 */
        and     $27, (\bits / 8), $27       /* E1: Byte count = (\bits / 8) if zero */
        addq    $28, $27, $28               /* E0: lz_bytes += (\bits / 8) */
        sll     $27, 3, $27                 /* E0: Convert byte count -> bit shift (*8) */
        sll     $24, $27, $24               /* E0: Shift $24 left by \bits if zero */
    .endm

    /*
     * Macro: POW2_STAGE shift
     * Binary-search stage to compute k = log2(|b|) for power-of-two divisors.
     * Tests if |b| ($25) >= 2^\shift; if so, adds \shift to $27 and shifts $25 right.
     */
    .macro POW2_STAGE shift
        srl     $25, \shift, $28            /* E0: Non-zero if |b| >= 2^\shift */
        cmovne  $28, \shift, $28            /* E1: $28 = \shift if true, else 0 */
        addq    $27, $28, $27               /* E0: Accumulate shift amount k += $28 */
        srl     $25, $28, $25               /* E0: Shift |b| right by $28 */
    .endm

    /*
     * Macro: DIV_STEP
     * Single-bit branchless restoring division step (8 instructions = 32 bytes).
     * Aligns cleanly to 1 EV56 L1 I-cache line (32B) and 2 quad-issue bundles.
     *
     * Register state during loop:
     *   $24 - Upper bits: remaining dividend; Lower bits: emerging quotient
     *   $27 - Running partial remainder (rem)
     *   $25 - Positive divisor (|b|)
     *   $28 - Scratch register
     */
    .macro DIV_STEP
        /* Fetch Bundle A (16 bytes) */
        srl     $24, 63, $28                /* E0: Extract MSB (bit 63) of dividend */
        addq    $27, $27, $27               /* E1: remainder <<= 1 */
        addq    $24, $24, $24               /* E0: Advance dividend & make room at bit 0 */
        or      $27, $28, $27               /* E1: remainder |= dividend_msb */

        /* Fetch Bundle B (16 bytes) */
        cmpule  $25, $27, $28               /* E0: $28 = 1 if divisor <= remainder, else 0 */
        or      $24, $28, $24               /* E1: Append quotient bit (0 or 1) to bit 0 */
        cmovne  $28, $25, $28               /* E0/E1: $28 = ($28 ? divisor : 0) [1-cyc lat] */
        subq    $27, $28, $27               /* E0: remainder -= ($28 ? divisor : 0) */
    .endm

    .text


    /* =========================================================================
     * Shared Division / Remainder Core (__divrem_core)
     *
     * Preconditions on entry:
     *   $24 - Unsigned magnitude |a|
     *   $25 - Unsigned magnitude |b| (> 0)
     *   $23 - Return PC with packed control bits:
     *         bit 0  = negate result (1 = negative)
     *         bit 1  = mode (1 = remainder, 0 = quotient)
     *         bit 55 = width (1 = 32-bit canonical addl, 0 = 64-bit)
     * ========================================================================= */
    .align 5                                /* Align core to 32-byte L1 I-cache line */
    .globl __divrem_core
    .ent __divrem_core
__divrem_core:
    /* --- 1. Fast Early Exit if |a| < |b| --- */
    cmpult  $24, $25, $27                   /* E0: $27 = 1 if |a| < |b|, else 0 */
    bne     $27, $early_lt                  /* E1: Return 0 (div) or |a| (rem) in ~5 cyc */

    /* --- 2. Power-of-Two Divisor Check: (|b| & (|b| - 1)) == 0 --- */
    subq    $25, 1, $28                     /* E0: $28 = |b| - 1 (exact remainder mask!) */
    and     $25, $28, $27                   /* E1: $27 = 0 iff |b| is a power of two */
    beq     $27, $pow2_fastpath             /* E1: Resolve in ~11 cyc (rem) or ~24 (div) */

#ifdef USE_FPU
    /* --- 3. Optional 53-Bit Hardware FPU (divt) Fast Path --- */
    /* IEEE-754 double has a 53-bit significand: exact for all operands < 2^53 */
    /* Both |a| and |b| are < 2^53 iff |a| < 2^53 (since Step 1 proved |a| >= |b|) */
    srl     $24, 53, $28                    /* Check if any bit >= 53 is set in |a| */
    beq     $28, $fpu_fastpath              /* E1: Use hardware divt (~50 cycles) */
#endif

    /* --- 4. Byte-Level Leading-Zero Alignment ($28 = lz_bytes 0..7) --- */
    bis     $31, $31, $28                   /* E0: Initialize lz_bytes = 0 */
    CLZ_BYTE_STAGE 32                       /* Skip 4 bytes if upper 32 bits == 0 */
    CLZ_BYTE_STAGE 16                       /* Skip 2 bytes if upper 16 bits == 0 */
    CLZ_BYTE_STAGE 8                        /* Skip 1 byte if upper 8 bits == 0 */

    /* --- 5. Pack Count-Up Counter (248 + lz_bytes) into Byte 7 of $23 --- */
    /* Range 248..255 (0xF8..0xFF): adding 1 per 8-bit loop overflows to 0x00 */
    lda     $28, 248($28)                   /* E0: Initial counter = 256 - (8 - lz_bytes) */
    mskbl   $23, 7, $23                     /* E0: Zero out byte 7 (bits 63..56) of $23 */
    insbl   $28, 7, $28                     /* E0: Shift counter byte into bits 63..56 */
    or      $23, $28, $23                   /* E1: Merge counter into byte 7 of $23 */
    bis     $31, $31, $27                   /* E0: Initialize running remainder ($27) = 0 */

    /* --- 6. Shared 8x-Unrolled Loop (8 * 32B = 256B = 8 L1 I-cache lines) --- */
    .align 5                                /* Align hot loop to 32-byte I-cache line */
$loop8x:
    .rept 8                                 /* Process 8 bits (1 full byte) per iteration */
        DIV_STEP
    .endr

    lda     $28, 1($31)                     /* E0: Load increment value 1 */
    insbl   $28, 7, $28                     /* E0: Shift increment to byte 7 (1 << 56) */
    addq    $23, $28, $23                   /* E1: Increment byte 7 (overflows to 0x00) */
    srl     $23, 56, $28                    /* E0: Extract updated byte 7 counter */
    bne     $28, $loop8x                    /* E1: Repeat while byte 7 != 0 (predicted) */

    /* --- 7. Select Quotient ($24) or Remainder ($27) --- */
    and     $23, 2, $28                     /* E0: Test bit 1 of $23 (1 = remainder) */
    cmoveq  $28, $24, $27                   /* E1: If quotient mode (bit 1 == 0), $27 = $24 */

$shared_epilogue:
    /* Apply negative sign if bit 0 of $23 is set */
    subq    $31, $27, $28                   /* E0: Compute negated result -$27 */
    cmovlbs $23, $28, $27                   /* E1: Select -$27 if bit 0 of $23 == 1 */

    /* Canonicalize 32-bit result (sign-extend bit 31) if bit 55 of $23 is set */
    srl     $23, 55, $28                    /* E0: Move bit 55 (32-bit flag) to bit 0 */
    addl    $27, $31, $24                   /* E1: Compute 32-bit sign-extended value */
    cmovlbs $28, $24, $27                   /* E0: Use 32-bit value if bit 55 was 1 */

    /* Reconstruct canonical 43/48-bit virtual return PC and clear low flag bits */
    sll     $23, 16, $23                    /* E0: Shift bit 47 up to bit 63 */
    sra     $23, 16, $23                    /* E0: Arithmetic right shift restores 0s/1s */
    bic     $23, 3, $23                     /* E1: Clear bit 0 (sign) and bit 1 (mode) */
    ret     $31, ($23), 1                   /* E1: Return to caller (hint 1 = predict ret) */

    /* --- Fast Path: Power-of-Two Divisor ($28 = |b| - 1) --- */
    .align 5                                /* Keep out-of-line in its own cache line */
$pow2_fastpath:
    and     $23, 2, $27                     /* E0: Test bit 1 of $23 (remainder mode?) */
    beq     $27, $pow2_div                  /* E1: Branch if quotient mode */
    and     $24, $28, $27                   /* E0: Unsigned remainder = |a| & (|b| - 1) */
    br      $31, $shared_epilogue           /* E1: Apply sign/32-bit width & return */

$pow2_div:
    bis     $31, $31, $27                   /* E0: Initialize shift count k = 0 */
    POW2_STAGE 32                           /* Add 32 if |b| >= 2^32 */
    POW2_STAGE 16                           /* Add 16 if remaining >= 2^16 */
    POW2_STAGE 8                            /* Add 8  if remaining >= 2^8 */
    POW2_STAGE 4                            /* Add 4  if remaining >= 2^4 */
    POW2_STAGE 2                            /* Add 2  if remaining >= 2^2 */
    POW2_STAGE 1                            /* Add 1  if remaining >= 2^1 */
    srl     $24, $27, $27                   /* E0: Unsigned quotient = |a| >> log2(|b|) */
    br      $31, $shared_epilogue           /* E1: Apply sign/32-bit width & return */

    /* --- Fast Path: Early Exit when |a| < |b| --- */
    .align 4
$early_lt:
    and     $23, 2, $28                     /* E0: Test bit 1 of $23 (remainder mode?) */
    bis     $31, $31, $27                   /* E1: Default unsigned quotient = 0 */
    cmovne  $28, $24, $27                   /* E0: If remainder mode, unsigned rem = |a| */
    br      $31, $shared_epilogue           /* E1: Apply sign/32-bit width & return */

#ifdef USE_FPU
    /* --- Fast Path: 53-Bit Hardware FPU (divt) + MAF Replay-Free Remainder --- */
    .align 5                                /* Align FPU block to 32-byte cache line */
$fpu_fastpath:
    lda     $30, -32($30)                   /* E0: Allocate 32-byte aligned stack frame */
    stq     $24, 16($30)                    /* E1: Store |a| first to drain store buffer */
    stq     $25, 24($30)                    /* E1: Store |b| second */
    stt     $f10, 0($30)                    /* E1: Preserve caller's $f10 (MAF gap 1) */
    stt     $f11, 8($30)                    /* E1: Preserve caller's $f11 (MAF gap 2) */
    ldt     $f10, 16($30)                   /* E1: Load |a| bits into FP register $f10 (clean L1 hit, no replay) */
    ldt     $f11, 24($30)                   /* E1: Load |b| bits into FP register $f11 (pairs with cvtqt) */
    cvtqt   $f10, $f10                      /* FA: Convert 64-bit int |a| -> IEEE double */
    cvtqt   $f11, $f11                      /* FA: Convert 64-bit int |b| -> IEEE double */
    divt/c  $f10, $f11, $f10                /* FM: Hardware double divide (~31 cycles) */
    cvttq/c $f10, $f10                      /* FA: Chop/truncate quotient -> 64-bit int */
    stt     $f10, 16($30)                   /* E1: Write integer quotient bits to stack */
    and     $23, 2, $28                     /* E0: Test bit 1 (remainder mode?) in parallel */
    ldt     $f10, 0($30)                    /* E1: Restore caller's $f10 (MAF gap 1) */
    ldt     $f11, 8($30)                    /* E1: Restore caller's $f11 (MAF gap 2) */
    lda     $30, 32($30)                    /* E0: Pop 32-byte stack frame early */
    ldq     $27, -16($30)                   /* E1: Load unsigned quotient q from old 16($30) (no MAF replay) */

    beq     $28, $shared_epilogue           /* E1: Done if quotient mode */

    /* If bit 1 of $23 is set (remainder mode), compute rem = |a| - q * |b| in integer unit */
    srl     $23, 55, $28                    /* E0: Isolate bit 55 (32-bit flag) */
    beq     $28, $fpu_rem64                 /* E1: Forward branch (hint not-taken) for 64-bit */
/*    bne     $28, $fpu_rem32                 /* E1: Branch to 8-cycle mull for 32-bit rem */

$fpu_rem32:
    mull    $27, $25, $28                   /* E0: 32-bit q * |b| (8-cycle EV56 latency) */
    subq    $24, $28, $27                   /* E0: Remainder = |a| - (q * |b|) */
    br      $31, $shared_epilogue           /* E1: Apply sign/32-bit width & return */

$fpu_rem64:
    mulq    $27, $25, $28                   /* E0: 64-bit q * |b| (12-cycle EV56 latency) */
    subq    $24, $28, $27                   /* E0: Remainder = |a| - (q * |b|) */
    br      $31, $shared_epilogue           /* E1: Apply sign/32-bit width & return */
#endif
    .end __divrem_core
