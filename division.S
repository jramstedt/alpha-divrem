/*
 * division.S - Unified, zero-stack 64-bit & 32-bit division and
 *              remainder library for DEC Alpha 21164A (EV56) and 21264A (EV67).
 *
 * Copyright 2026, Janne Ramstedt
 * SPDX-License-Identifier: CC-BY-4.0
 * Author: Gemini 4 Hydrogen
 *
 * Public ABI Symbols:
 *   __divq, __remq, __divqu, __remqu   (64-bit quadword)
 *   __divl, __reml, __divlu, __remlu   (32-bit longword)
 *
 * Calling Convention (Alpha OSF/1, Tru64, Linux, BSD runtime millicode ABI):
 *   Inputs:
 *     $24 ($t10) - Dividend (a)
 *     $25 ($t11) - Divisor (b)
 *     $23 ($t9)  - Return address (4-byte aligned instruction pointer)
 *   Outputs:
 *     $27 ($t12) - Quotient or remainder (canonical sign-extended for 32-bit)
 *   Clobbers:
 *     $23, $24, $25, $27, $28 ($at) only. All other 26 integer registers and
 *     the stack pointer ($30) are preserved untouched on all integer paths.
 *
 * Register Bit-Packing in $23 (Return Address):
 *   Bit  0:      Result sign flag (1 = negate final output, 0 = positive)
 *   Bit  1:      Operation mode   (1 = remainder %, 0 = quotient /)
 *   Bit  55:     Width flag       (1 = 32-bit canonical sign-extend, 0 = 64-bit)
 *   Bits 63..56: Count-up loop counter in byte 7 (248..255 -> overflows to 0x00)
 *
 * Build (User-space with 53-bit hardware FPU fast path):
 *   gcc -c -mcpu=ev56 -DUSE_FPU division.S -o division.o
 *
 * Build (Kernel / PALcode / integer-only):
 *   gcc -c -mcpu=ev56 division.S -o division.o
 */

    .arch ev56
    .set noat                       /* Allow explicit use of $28 ($at) as scratch */
    .set noreorder                  /* Prevent assembler from reordering E0/E1 pairs */

    /*
     * Macro: DEF_ENTRY name, is_signed, is_rem, is_32bit
     * Generates a public ABI entry point that normalizes operand widths/signs,
     * packs control flags into unused bits of $23, and jumps to __divrem_core.
     */
    .macro DEF_ENTRY name, is_signed, is_rem, is_32bit
    .align 4                                /* Align entry point to 16-byte fetch quad */
    .globl \name
    .ent \name
\name:
    .if \is_32bit
        .if \is_signed
            /* --- 32-bit signed (__divl, __reml) --- */
            addl    $24, $31, $24           /* E0: Canonical sign-extend 32-bit a */
            addl    $25, $31, $25           /* E1: Canonical sign-extend 32-bit b */
            .if \is_rem
                bis     $24, $31, $28       /* E0: Remainder sign = sign(a) */
            .else
                xor     $24, $25, $28       /* E0: Quotient sign = sign(a ^ b) */
            .endif
            subq    $31, $24, $27           /* E1: Compute -a */
            cmovlt  $24, $27, $24           /* E0: $24 = |a| (branchless abs) */
            beq     $25, $div_by_zero       /* E1: Trap if divisor b == 0 */

            subq    $31, $25, $27           /* E0: Compute -b */
            cmovlt  $25, $27, $25           /* E1: $25 = |b| (branchless abs) */
            srl     $28, 63, $28            /* E0: Move sign bit to bit 0 (0 or 1) */
            .if \is_rem
                or      $28, 2, $28         /* E1: Set bit 1 = 1 (remainder mode) */
            .endif
            or      $23, $28, $23           /* E0: Stash sign/mode flags in bits 0..1 */
        .else
            /* --- 32-bit unsigned (__divlu, __remlu) --- */
            zapnot  $24, 0x0f, $24          /* E0: Zero-extend lower 32 bits of a */
            zapnot  $25, 0x0f, $25          /* E1: Zero-extend lower 32 bits of b */
            beq     $25, $div_by_zero       /* E1: Trap if divisor b == 0 */
            .if \is_rem
                or      $23, 2, $23         /* E0: Set bit 1 = 1 (remainder mode) */
            .endif
        .endif
        /* Set bit 55 of $23 to request 32-bit canonical sign-extension in epilogue */
        lda     $28, 1($31)                 /* E0: Load constant 1 */
        sll     $28, 55, $28                /* E0: Shift flag to bit 55 */
        or      $23, $28, $23               /* E1: Pack 32-bit width flag into $23 */
        br      $31, __divrem_core          /* E1: Jump to shared core ($31 = no link) */
    .else
        .if \is_signed
            /* --- 64-bit signed (__divq, __remq) --- */
            .if \is_rem
                bis     $24, $31, $28       /* E0: Remainder sign = sign(a) */
            .else
                xor     $24, $25, $28       /* E0: Quotient sign = sign(a ^ b) */
            .endif
            subq    $31, $24, $27           /* E1: Compute -a */
            cmovlt  $24, $27, $24           /* E0: $24 = |a| (branchless abs) */
            beq     $25, $div_by_zero       /* E1: Trap if divisor b == 0 */

            subq    $31, $25, $27           /* E0: Compute -b */
            cmovlt  $25, $27, $25           /* E1: $25 = |b| (branchless abs) */
            srl     $28, 63, $28            /* E0: Move sign bit to bit 0 (0 or 1) */
            .if \is_rem
                or      $28, 2, $28         /* E1: Set bit 1 = 1 (remainder mode) */
            .endif
            or      $23, $28, $23           /* E0: Stash sign/mode flags in bits 0..1 */
        .else
            /* --- 64-bit unsigned (__divqu, __remqu) --- */
            beq     $25, $div_by_zero       /* E1: Trap if divisor b == 0 */
            .if \is_rem
                or      $23, 2, $23         /* E0: Set bit 1 = 1 (remainder mode) */
            .endif
        .endif
        /* Clear bit 55 of $23 so KSEG PCs (0xFFFFFC00...) are not misread as 32-bit */
        zapnot  $23, 0x3f, $23              /* E0: Clear bytes 6..7 (bit 55 = 0, KSEG safe) */
        br      $31, __divrem_core          /* E1: Jump to shared core ($31 = no link) */
    .endif
    .end \name
    .endm

    .text

/* =========================================================================
 * Instantiate all 8 public runtime division & remainder symbols
 * ========================================================================= */
DEF_ENTRY __divq,  1, 0, 0                  /* 64-bit signed quotient */
DEF_ENTRY __remq,  1, 1, 0                  /* 64-bit signed remainder */
DEF_ENTRY __divqu, 0, 0, 0                  /* 64-bit unsigned quotient */
DEF_ENTRY __remqu, 0, 1, 0                  /* 64-bit unsigned remainder */

DEF_ENTRY __divl,  1, 0, 1                  /* 32-bit signed quotient */
DEF_ENTRY __reml,  1, 1, 1                  /* 32-bit signed remainder */
DEF_ENTRY __divlu, 0, 0, 1                  /* 32-bit unsigned quotient */
DEF_ENTRY __remlu, 0, 1, 1                  /* 32-bit unsigned remainder */

    /* --- Division by Zero Trap (OSF/1 & Linux Alpha ABI: GEN_INTDIV = -2) --- */
    .align 4
$div_by_zero:
    lda     $16, -2($31)                    /* E0: Load GEN_INTDIV (-2) into arg reg $16 */
    call_pal 0xaa                           /* PAL: Invoke PAL_gentrap (raises SIGFPE) */
    clr     $27                             /* Fallback return value = 0 */
    sll     $23, 16, $23                    /* Reconstruct canonical return PC */
    sra     $23, 16, $23                    /* Sign-extend bit 47 */
    bic     $23, 3, $23                     /* Clear low flag bits */
    ret     $31, ($23), 1                   /* E1: Return if trap handler resumes */
