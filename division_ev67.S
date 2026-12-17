    /*
     * division_ev67.S - Unified, zero-stack 64-bit & 32-bit division and
     *                   remainder library for DEC Alpha 21264A (EV67).
     *
     * Copyright 2026, Janne Ramstedt
     * SPDX-License-Identifier: CC-BY-4.0
     * Author: Gemini 4 Hydrogen
     *
     * EV67-Specific Optimizations:
     *   - CIX (ctlz / cttz): Exact bit-level leading-zero count (0..63) + PC-relative
     *     computed jump into 64-byte aligned (.align 6) unrolled DIV_STEP table,
     *     and branchless cttz power-of-two division/remainder fast path.
     *   - FIX (itoft / ftoit): Direct register-to-register integer/FP transfers
     *     eliminating store-to-load replay hazards and leveraging EV67's 15-cycle divt,
     *     while strictly preserving caller $f10 and $f11 per the Alpha millicode ABI.
     */

    .arch ev67
    .set noat
    .set noreorder

    /*
     * Macro: DIV_STEP
     * Exactly 8 instructions = 32 bytes (2 steps = 64-byte EV67 L1 I-cache line).
     * Uses addq $24, $24, $24 instead of sll $24, 1, $24 so both shifts can issue
     * across all 4 integer pipes (L0/L1/U0/U1) alongside srl in U0/U1.
     */
    .macro DIV_STEP
        srl     $24, 63, $28                    /* Slot 0 (U): Extract MSB of dividend */
        addq    $27, $27, $27                   /* Slot 1 (L): rem <<= 1 */
        or      $27, $28, $27                   /* Slot 2 (U): rem |= MSB (same cluster as srl!) */
        addq    $24, $24, $24                   /* Slot 3 (L): dividend/quotient <<= 1 */
        cmpule  $25, $27, $28                   /* L0/L1/U0/U1: $28 = 1 if rem >= divisor */
        or      $24, $28, $24                   /* L0/L1/U0/U1: Set quotient bit 0 */
        cmovne  $28, $25, $28                   /* L0/L1/U0/U1: $28 = ($28 ? divisor : 0) */
        subq    $27, $28, $27                   /* L0/L1/U0/U1: rem -= ($28 ? divisor : 0) */
    .endm

    .text

    /* ============================================================================
     * Shared EV67 Division / Remainder Core (__divrem_core)
     *
     * Expected Entry State in $23 (packed by DEF_ENTRY in division.S):
     *   Bit 0:      Output sign (1 = negate result, 0 = positive)
     *   Bit 1:      Operation mode (1 = remainder, 0 = quotient)
     *   Bit 55:     Width mode (1 = 32-bit sign-extend result, 0 = 64-bit)
     *   Bits 47..2: Canonical return PC (bits 1..0 masked)
     * ============================================================================ */
    .align 6
    .globl __divrem_core
    .ent __divrem_core
__divrem_core:
    /* --- Step 1: Fast-Path Early Exits --- */
    cmpult  $24, $25, $28                   /* Compare unsigned |a| < |b| */
    bne     $28, $early_lt                  /* If |a| < |b|, return 0 or a immediately */

    /* --- Step 2: Power-of-Two Divisor Fast Path: (|b| & (|b| - 1)) == 0 --- */
    subq    $25, 1, $28                     /* $28 = |b| - 1 (kept ready in $28!) */
    and     $25, $28, $27                   /* $27 = |b| & (|b| - 1) */
    beq     $27, $pow2_fastpath             /* Exact power of two -> $28 already |b| - 1 */

#ifdef USE_FPU
    /* --- Step 3: 53-Bit Hardware FPU Fast Path (itoft/ftoit + 15-cycle divt) ---
     * Since Step 1 proved |a| >= |b|, both are < 2^53 iff |a| < 2^53.
     */
    srl     $24, 53, $28                    /* Check if any bit >= 53 is set in |a| */
    beq     $28, $fpu_fastpath              /* Both < 2^53: execute zero-replay FPU divide */
#endif

    /* --- Step 4: Loop-Free CIX (ctlz) Computed-Jump Integer Core --- */
    ctlz    $24, $28                        /* U0/U1: $28 = exact leading zero bits (0..63) */
    sll     $24, $28, $24                   /* U0/U1: Align MSB of |a| to bit 63 */
    sll     $28, 5, $28                     /* U0/U1: Byte offset = lz * 32 bytes */

    br      $27, 1f                         /* L1/U1: $27 = PC at label 1: */
1:  addq    $27, $28, $28                   /* $28 = 1b + (lz * 32) */
    lda     $28, ($unrolled_64 - 1b)($28)   /* Target step[lz] in unrolled block */
    clr     $27                             /* rem = 0 */
    jmp     $31, ($28), $unrolled_64        /* Jump directly to step[lz] */

    .align 6
$unrolled_64:
    .rept 64
    DIV_STEP
    .endr

    /* Select quotient ($24) or remainder ($27) based on bit 1 of $23 */
    and     $23, 2, $28                     /* Test bit 1 (remainder mode?) */
    cmoveq  $28, $24, $27                   /* If quotient mode, move $24 -> $27 */

    /* ========================================================================
     * Shared EV67 Epilogue: Sign Application, 32-Bit Sign-Extension & Return
     * ======================================================================== */
    .align 4
$epilogue:
    negq    $27, $28                        /* $28 = -|result| */
    cmovlbs $23, $28, $27                   /* Apply negative sign if bit 0 of $23 is 1 */

    srl     $23, 55, $28                    /* Extract bit 55 (1 = 32-bit mode) */
    addl    $27, $31, $24                   /* Sign-extend low 32 bits */
    cmovlbs $28, $24, $27                   /* Select canonical 32-bit result if 32-bit mode */

    sll     $23, 16, $23                    /* Reconstruct canonical return PC */
    sra     $23, 16, $23
    bic     $23, 3, $23                     /* Clear low flag bits (bits 1..0) */
    ret     $31, ($23), 1

    /* ========================================================================
     * Branchless Power-of-Two Fast Path ($28 already holds |b| - 1)
     * ======================================================================== */
    .align 4
$pow2_fastpath:
    and     $24, $28, $27                   /* $27 = |a| & (|b| - 1) (remainder candidate) */
    cttz    $25, $28                        /* $28 = k = log2(|b|) */
    srl     $24, $28, $24                   /* $24 = |a| >> k (quotient candidate) */
    and     $23, 2, $28                     /* Test bit 1 (remainder mode?) */
    cmoveq  $28, $24, $27                   /* If quotient mode, $27 = |a| >> k */
    br      $31, $epilogue

    /* ========================================================================
     * Early Exit Helpers (|a| < |b| and |a| == |b|)
     * ======================================================================== */
    .align 4
$early_lt:
    and     $23, 2, $28                     /* Test remainder mode */
    clr     $27                             /* Default quotient = 0 */
    cmovne  $28, $24, $27                   /* If remainder mode, rem = |a| */
    br      $31, $epilogue

#ifdef USE_FPU
    /* ========================================================================
     * EV67 FPU Fast Path — Dual-Cluster Cycle-Scheduled & 100% Stackless
     *
     * Key Pipeline Optimizations:
     *   1. Interleaves ftoit (L0/L1) + itoft (U0/U1) so cvtqt (FA) starts 1 cycle
     *      earlier on $f10 while $f11 is still being saved/transferred.
     *   2. Restores caller's $f11 as soon as cvtqt $f11 completes (during divt/c),
     *      overlapping the 3-cycle itoft latency completely with the 15-cycle divt/c!
     *   3. Preserves both $f10 and $f11 in $27/$28 with zero stack traffic.
     * ======================================================================== */
    .align 4
$fpu_fastpath:
    /* Group L-class ftoit saves (L0+L1) then L-class itoft transfers (L0+L1) (Table 2-2) */
    ftoit   $f10, $27                       /* L0/FST0: Save caller's $f10 in $27 (3 cyc) */
    ftoit   $f11, $28                       /* L1/FST1: Save caller's $f11 in $28 (3 cyc) */
    itoft   $24, $f10                       /* L0: Move |a| -> $f10 (4 cyc, renames $f10!) */
    itoft   $25, $f11                       /* L1: Move |b| -> $f11 (4 cyc, renames $f11!) */

    /* Cycle 3: Convert |a| and |b| to IEEE double in FA pipe (1 cyc issue spacing) */
    cvtqt   $f10, $f10                      /* FA: Convert |a| -> double (4 cyc) */
    cvtqt   $f11, $f11                      /* FA: Convert |b| -> double (4 cyc) */

    /* Cycle 8: Start 15-cycle chopped divide in FM; restore $f11 in parallel in U0! */
    divt/c  $f10, $f11, $f10                /* FM: Chopped double divide (15 cyc) */
    itoft   $28, $f11                       /* U0: Restore caller's $f11 (hidden under divt!) */

    /* Cycle 23: Truncate double quotient -> 64-bit integer in FA (4 cyc) */
    cvttq/c $f10, $f10                      /* FA: Chop/truncate -> 64-bit int (4 cyc) */

    /* Cycle 27: Extract quotient q -> $28 (L0), restore $f10 from $27 (U0) in same cycle! */
    ftoit   $f10, $28                       /* L0: Extract integer quotient q -> $28 (3 cyc) */
    itoft   $27, $f10                       /* U0: Restore caller's $f10 from $27 (3 cyc) */

    /* Cycle 30: Move q -> $27 (L0) & test bit 1 (remainder mode?) in parallel (L1) */
    mov     $28, $27                        /* L0: $27 = unsigned quotient q */
    and     $23, 2, $28                     /* L1: Test bit 1 (remainder mode?) */
    beq     $28, $epilogue             /* U1: Quotient mode -> jump to epilogue! */

    /* Remainder mode: rem = |a| - (q * |b|) */
    mulq    $27, $25, $28                   /* U1: q * |b| (7 cyc) */
    subq    $24, $28, $27                   /* L0/L1: rem = |a| - (q * |b|) */
    br      $31, $epilogue             /* U1: Jump to shared epilogue */
#endif
    .end __divrem_core
