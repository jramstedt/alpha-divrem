/* crt0.S - Bare-metal Alpha EV56 startup with PV ($27) call to main */
    .arch ev56
    .section .text.entry, "ax"
    .globl _start
    .ent _start
_start:
    /* Establish Global Pointer ($29 / $gp) */
    br      $27, 1f
1:  ldgp    $29, 0($27)

    /* Initialize a 16-byte aligned stack in KSEG */
    lda     $30, _stack_top

    /* Save incoming $16 (a0) in callee-saved $9 */
    mov     $16, $9

    /* Zero out the .bss section */
    lda     $0, _bss_start
    lda     $1, _bss_end
    cmpeq   $0, $1, $2
    bne     $2, 2f
1:  stq     $31, 0($0)
    addq    $0, 8, $0
    cmplt   $0, $1, $2
    bne     $2, 1b

2:  /* Load "HWRPB\0\0\0" magic signature (0x0000004250525748) into $10 */
    ldah    $10, 0x0042($31)
    lda     $10, 0x5052($10)
    sll     $10, 16, $10
    lda     $10, 0x5748($10)

    /* Candidate 1: Check if $9 (incoming a0) is 8-byte aligned and has HWRPB magic */
    and     $9, 7, $0
    bne     $0, 3f              /* Skip if unaligned */
    beq     $9, 3f              /* Skip if NULL */
    ldq     $0, 8($9)           /* Read signature at offset 0x08 */
    cmpeq   $0, $10, $1
    bne     $1, 5f              /* Found valid HWRPB in $9! */

3:  /* Candidate 2: Check KSEG physical 0x0 (0xfffffc0000000000 - QEMU & native SRM) */
    lda     $9, -0x400($31)     /* $9 = 0xfffffffffffffc00 */
    sll     $9, 32, $9          /* $9 = 0xfffffc0000000000 */
    ldq     $0, 8($9)
    cmpeq   $0, $10, $1
    bne     $1, 5f              /* Found valid HWRPB at 0xfffffc0000000000! */

4:  /* Candidate 3: Fallback to SRM virtual HWRPB mapping (0x10000000) */
    ldah    $9, 0x1000($31)

5:  /* Save verified HWRPB address */
    stq     $9, hwrpb_addr

    /* Enable hardware Floating-Point Unit (PAL_wrfen with a0 = 1) */
    lda     $16, 1($31)
    call_pal 0x2b

    /* Load main's address into PV ($27) and call via register */
    lda     $27, main
    jsr     $26, ($27), main
    ldgp    $29, 0($26)

    /* Halt back to SRM >>> prompt */
    call_pal 0
    .end _start

/*
 * uint64_t srm_dispatch(uint64_t func, uint64_t arg1, uint64_t arg2,
 *                       uint64_t arg3, uint64_t arg4)
 */
    .text
    .globl srm_dispatch
    .ent srm_dispatch
srm_dispatch:
    ldgp    $29, 0($27)
    lda     $30, -16($30)
    stq     $26, 0($30)
    stq     $29, 8($30)

    /* Load verified HWRPB address -> CRB (HWRPB + *(HWRPB + 0xC0)) */
    ldq     $0, hwrpb_addr
    ldq     $1, 0xC0($0)
    addq    $0, $1, $2

    /* Load VMS DISPATCH procedure descriptor ($27) and entry address ($3) */
    ldq     $27, 0($2)
    ldq     $3, 8($27)

    /* OpenVMS calling standard: $25 = argument count (4) */
    lda     $25, 4($31)

    /* Invoke SRM firmware */
    jsr     $26, ($3), 0

    /* Restore C $gp and return address */
    ldq     $29, 8($30)
    ldq     $26, 0($30)
    lda     $30, 16($30)
    ret     $31, ($26), 1
    .end srm_dispatch

    .bss
    .align 8
    .globl hwrpb_addr
hwrpb_addr:
    .quad 0
