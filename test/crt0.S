/* crt0.S - Bare-metal Alpha EV56 startup with PV ($27) call to main */
    .arch ev56
    .section .text.entry, "ax"
    .globl _start
    .ent _start
_start:
    /* Establish Global Pointer ($29 / $gp) */
    br      $27, 1f
1:  ldgp    $29, 0($27)

    /* Keep SRM's valid bootstrap stack, 16-byte aligned */
    bic     $30, 15, $30

    /* Zero out the .bss section */
    lda     $0, _bss_start
    lda     $1, _bss_end
    cmpeq   $0, $1, $2
    bne     $2, 2f
1:  stq     $31, 0($0)
    addq    $0, 8, $0
    cmplt   $0, $1, $2
    bne     $2, 1b

    /* Architectural SRM virtual HWRPB (0x10000000) */
2:  ldah    $9, 0x1000($31)
    stq     $9, hwrpb_addr

    /* Detect active PALcode flavor from struct SLOT -> PAL_REV (slot + 0xA8):
     *   PAL_REV byte 2: 1 = OpenVMS PALcode      -> call_pal 0x0c (MTPR_FEN)
     *                   2 = Digital UNIX PALcode -> call_pal 0x2b (PAL_wrfen)
     */
    ldq     $0, hwrpb_addr          /* Load HWRPB KSEG address */
    ldq     $1, 0xA0($0)            /* Read SLOT_OFFSET (HWRPB + 0xA0) */
    addq    $0, $1, $1              /* $1 = struct SLOT base */
    ldq     $2, 0xA8($1)            /* Read PAL_REV at slot + 0xA8 */
    extbl   $2, 2, $2               /* Extract byte 2: PALcode type (1 = OpenVMS, 2 = OSF/1) */
    cmpeq   $2, 1, $2               /* Is OpenVMS PALcode running? */
    lda     $16, 1($31)             /* $16 = 1 (enable FPU) */
    beq     $2, 1f                  /* If OSF/1 (e.g. QEMU Clipper), branch to 0x2b */
    call_pal 0x0c                   /* OpenVMS MTPR_FEN */
    br      $31, 2f
1:  call_pal 0x2b                   /* Digital UNIX / QEMU PAL_wrfen */
2:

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
