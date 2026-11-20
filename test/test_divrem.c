/*
 * test_divrem.c - Freestanding ABI, edge-case, and rpcc cycle benchmark suite
 *                 for division.S on DEC Alpha 21164A (EV56) via SRM console.
 *
 * Copyright 2026, Janne Ramstedt
 * SPDX-License-Identifier: CC-BY-4.0
 * Author: Gemini 4 Hydrogen
 */

#include <stdint.h>
#include <stddef.h>
#include "srm.h"

/* Freestanding memory primitives required by GCC under -ffreestanding */
void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *) dst;
    const uint8_t *s = (const uint8_t *) src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    uint8_t *d = (uint8_t *) dst;
    while (n--) {
        *d++ = (uint8_t) c;
    }
    return dst;
}

/* Declare all 8 assembly runtime entry points */
extern void __divq(void);

extern void __remq(void);

extern void __divqu(void);

extern void __remqu(void);

extern void __divl(void);

extern void __reml(void);

extern void __divlu(void);

extern void __remlu(void);

static int failures = 0;

/* --- Freestanding SRM Console Formatting Helpers (Zero libc dependency) --- */

static void srm_put_u64_dec(uint64_t val) {
    char buf[24];
    size_t idx = sizeof(buf) - 1;
    buf[idx] = '\0';

    if (val == 0) {
        srm_puts("0");
        return;
    }

    while (val > 0) {
        /* Compute val / 10 and val % 10 using shift-subtract (avoids libgcc) */
        uint64_t q = 0, r = 0;
        for (int i = 63; i >= 0; i--) {
            r = (r << 1) | ((val >> i) & 1ULL);
            if (r >= 10ULL) {
                r -= 10ULL;
                q |= (1ULL << i);
            }
        }
        buf[--idx] = (char) ('0' + r);
        val = q;
    }
    srm_puts(&buf[idx]);
}

static void srm_put_i64_dec(int64_t val) {
    if (val < 0) {
        srm_puts("-");
        srm_put_u64_dec(0ULL - (uint64_t) val);
    } else {
        srm_put_u64_dec((uint64_t) val);
    }
}

static void srm_put_u64_hex(uint64_t val) {
    static const char hex[] = "0123456789ABCDEF";
    char buf[20];
    buf[0] = '0';
    buf[1] = 'x';
    for (int i = 0; i < 16; i++) {
        buf[2 + i] = hex[(val >> ((15 - i) * 4)) & 0xFULL];
    }
    buf[18] = '\0';
    srm_puts(buf);
}

/* Read lower 32 bits of the Alpha hardware Process Cycle Counter (rpcc) */
static inline uint32_t read_pcc(void) {
    uint64_t pcc;
    __asm__ __volatile__("rpcc %0" : "=r"(pcc));
    return (uint32_t) pcc;
}

/*
 * Invokes an Alpha runtime div/rem routine using its exact millicode ABI:
 *   Inputs:  $24 = a, $25 = b, $23 = return PC
 *   Output:  $27 = quotient or remainder (raw 64-bit register value)
 *   Checks:  Verifies $30 ($sp) and non-clobbered registers ($0, $1, $2)
 *            remain completely unmodified across the jsr call.
 */
static uint64_t call_millicode(void (*fn)(void), uint64_t a, uint64_t b, const char *name) {
    register uint64_t r24 __asm__("$24") = a;
    register uint64_t r25 __asm__("$25") = b;
    register uint64_t r27 __asm__("$27") = (uint64_t)(uintptr_t)fn;
    register uint64_t r16 __asm__("$16") = 0xDEADBEEFCAFEBABEULL;
    uint64_t saved_sp_before, saved_sp_after;
    uint64_t canary_out;

    __asm__ __volatile__(
            "mov    $30, %[sp_in]\n\t"
            "mov    $16, $0\n\t"
            "mov    $16, $1\n\t"
            "mov    $16, $2\n\t"
            "jsr    $23, ($27)\n\t"
            "xor    $0, $16, %[c_out]\n\t"
            "xor    $1, $16, $1\n\t"
            "or     %[c_out], $1, %[c_out]\n\t"
            "xor    $2, $16, $2\n\t"
            "or     %[c_out], $2, %[c_out]\n\t"
            "mov    $30, %[sp_out]\n\t"
            : "+r"(r27), "+r"(r24), "+r"(r25),
    [sp_in] "=&r"(saved_sp_before),
    [sp_out] "=&r"(saved_sp_after),
    [c_out] "=&r"(canary_out)
    : "r"(r16)
    : "$0", "$1", "$2", "$23", "$28", "memory"
    );

    if (saved_sp_before != saved_sp_after) {
        srm_puts("\r\n[FAIL] ");
        srm_puts(name);
        srm_puts(": Stack pointer $30 corrupted!\r\n");
        failures++;
    }
    if (canary_out != 0) {
        srm_puts("\r\n[FAIL] ");
        srm_puts(name);
        srm_puts(": Non-ABI register ($0/$1/$2) clobbered!\r\n");
        failures++;
    }
    return r27;
}


/* Pure bit-shift software references (zero libgcc calls) */
static int64_t ref_divq(int64_t a, int64_t b) {
    int neg = ((a < 0) ^ (b < 0));
    uint64_t ua = (a < 0) ? (0ULL - (uint64_t) a) : (uint64_t) a;
    uint64_t ub = (b < 0) ? (0ULL - (uint64_t) b) : (uint64_t) b;
    uint64_t q = 0, r = 0;
    for (int i = 63; i >= 0; i--) {
        r = (r << 1) | ((ua >> i) & 1ULL);
        if (r >= ub) {
            r -= ub;
            q |= (1ULL << i);
        }
    }
    return neg ? (int64_t)(0ULL - q) : (int64_t) q;
}

static int64_t ref_remq(int64_t a, int64_t b) {
    int neg = (a < 0);
    uint64_t ua = (a < 0) ? (0ULL - (uint64_t) a) : (uint64_t) a;
    uint64_t ub = (b < 0) ? (0ULL - (uint64_t) b) : (uint64_t) b;
    uint64_t r = 0;
    for (int i = 63; i >= 0; i--) {
        r = (r << 1) | ((ua >> i) & 1ULL);
        if (r >= ub) { r -= ub; }
    }
    return neg ? (int64_t)(0ULL - r) : (int64_t) r;
}

static uint64_t ref_divqu(uint64_t ua, uint64_t ub) {
    uint64_t q = 0, r = 0;
    for (int i = 63; i >= 0; i--) {
        r = (r << 1) | ((ua >> i) & 1ULL);
        if (r >= ub) {
            r -= ub;
            q |= (1ULL << i);
        }
    }
    return q;
}

static uint64_t ref_remqu(uint64_t ua, uint64_t ub) {
    uint64_t r = 0;
    for (int i = 63; i >= 0; i--) {
        r = (r << 1) | ((ua >> i) & 1ULL);
        if (r >= ub) { r -= ub; }
    }
    return r;
}

static void report_fail_signed(const char *fn, int64_t a, int64_t b, int64_t got, int64_t exp) {
    srm_puts("[FAIL] ");
    srm_puts(fn);
    srm_puts("(");
    srm_put_i64_dec(a);
    srm_puts(", ");
    srm_put_i64_dec(b);
    srm_puts("): got ");
    srm_put_i64_dec(got);
    srm_puts(", expected ");
    srm_put_i64_dec(exp);
    srm_puts("\r\n");
    failures++;
}

static void report_fail_hex(const char *fn, uint64_t a, uint64_t b, uint64_t got, uint64_t exp) {
    srm_puts("[FAIL] ");
    srm_puts(fn);
    srm_puts("(");
    srm_put_u64_hex(a);
    srm_puts(", ");
    srm_put_u64_hex(b);
    srm_puts("): got ");
    srm_put_u64_hex(got);
    srm_puts(", expected ");
    srm_put_u64_hex(exp);
    srm_puts("\r\n");
    failures++;
}

static void check_q(int64_t a, int64_t b) {
    if (b == 0 || (a == INT64_MIN && b == -1)) return;

    int64_t got_d = (int64_t) call_millicode(__divq, (uint64_t) a, (uint64_t) b, "__divq");
    int64_t exp_d = ref_divq(a, b);
    if (got_d != exp_d) report_fail_signed("__divq", a, b, got_d, exp_d);

    int64_t got_r = (int64_t) call_millicode(__remq, (uint64_t) a, (uint64_t) b, "__remq");
    int64_t exp_r = ref_remq(a, b);
    if (got_r != exp_r) report_fail_signed("__remq", a, b, got_r, exp_r);
}

static void check_qu(uint64_t a, uint64_t b) {
    if (b == 0) return;

    uint64_t got_d = call_millicode(__divqu, a, b, "__divqu");
    uint64_t exp_d = ref_divqu(a, b);
    if (got_d != exp_d) report_fail_hex("__divqu", a, b, got_d, exp_d);

    uint64_t got_r = call_millicode(__remqu, a, b, "__remqu");
    uint64_t exp_r = ref_remqu(a, b);
    if (got_r != exp_r) report_fail_hex("__remqu", a, b, got_r, exp_r);
}

static void check_l(int32_t a, int32_t b) {
    if (b == 0 || (a == INT32_MIN && b == -1)) return;

    uint64_t raw_a = 0x5A5A5A5A00000000ULL | (uint32_t) a;
    uint64_t raw_b = 0xA5A5A5A500000000ULL | (uint32_t) b;

    uint64_t raw_d = call_millicode(__divl, raw_a, raw_b, "__divl");
    int64_t
    exp_d = (int64_t)(int32_t)
    ref_divq(a, b);
    if ((int64_t) raw_d != exp_d) report_fail_hex("__divl", raw_a, raw_b, raw_d, (uint64_t) exp_d);

    uint64_t raw_r = call_millicode(__reml, raw_a, raw_b, "__reml");
    int64_t
    exp_r = (int64_t)(int32_t)
    ref_remq(a, b);
    if ((int64_t) raw_r != exp_r) report_fail_hex("__reml", raw_a, raw_b, raw_r, (uint64_t) exp_r);
}

static void check_lu(uint32_t a, uint32_t b) {
    if (b == 0) return;

    uint64_t raw_a = 0xDEADBEEF00000000ULL | a;
    uint64_t raw_b = 0xCAFEBABE00000000ULL | b;

    uint64_t raw_d = call_millicode(__divlu, raw_a, raw_b, "__divlu");
    int64_t
    exp_d = (int64_t)(int32_t)
    ref_divqu(a, b);
    if ((int64_t) raw_d != exp_d) report_fail_hex("__divlu", raw_a, raw_b, raw_d, (uint64_t) exp_d);

    uint64_t raw_r = call_millicode(__remlu, raw_a, raw_b, "__remlu");
    int64_t
    exp_r = (int64_t)(int32_t)
    ref_remqu(a, b);
    if ((int64_t) raw_r != exp_r) report_fail_hex("__remlu", raw_a, raw_b, raw_r, (uint64_t) exp_r);
}

static void print_bench_line(const char *label, uint32_t total_cycles, uint32_t count) {
    uint64_t avg_x100 = ref_divqu((uint64_t) total_cycles * 100ULL, count);
    uint64_t whole = ref_divqu(avg_x100, 100ULL);
    uint64_t frac = ref_remqu(avg_x100, 100ULL);

    srm_puts(label);
    srm_put_u64_dec(whole);
    srm_puts(".");
    if (frac < 10) srm_puts("0");
    srm_put_u64_dec(frac);
    srm_puts(" cycles\r\n");
}

static void run_benchmarks(void) {
    const uint32_t N = 2000;
    uint32_t t0, t1;
    volatile uint64_t sink = 0;

    srm_puts("\r\n--- EV56 Hardware Cycle Benchmarks (rpcc, 2000 iterations) ---\r\n");

    sink ^= call_millicode(__divq, 123456789ULL, 13ULL, "__divq");
    sink ^= call_millicode(__remq, 123456789ULL, 13ULL, "__remq");

    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__divq, 42, 1000, "__divq");
    t1 = read_pcc();
    print_bench_line("Early exit (|a| < |b|):       ", t1 - t0, N);

    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__remq, 0x123456789ABCDEFULL, 4096, "__remq");
    t1 = read_pcc();
    print_bench_line("Power-of-2 remainder (%4096): ", t1 - t0, N);

    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__divq, 0x123456789ABCDEFULL, 4096, "__divq");
    t1 = read_pcc();
    print_bench_line("Power-of-2 division (/4096):  ", t1 - t0, N);

    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__divq, 0x7FFFFFFFULL, 13ULL, "__divq");
    t1 = read_pcc();
    print_bench_line("32-bit division:              ", t1 - t0, N);
    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__divq, (1ULL << 52) - 1, 13ULL, "__divq");
    t1 = read_pcc();
    print_bench_line("52-bit division (< 2^53):     ", t1 - t0, N);
    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__divq, 0x7FFFFFFFFFFFFFFFULL, 13ULL, "__divq");
    t1 = read_pcc();
    print_bench_line("63-bit division (>= 2^53):    ", t1 - t0, N);
    t0 = read_pcc();
    for (uint32_t i = 0; i < N; i++) sink ^= call_millicode(__remq, 0x7FFFFFFFFFFFFFFFULL, 13ULL, "__remq");
    t1 = read_pcc();
    print_bench_line("63-bit remainder (>= 2^53):   ", t1 - t0, N);
    (void) sink;
}

int main(void) {
    static const int64_t vals64[] = {
            0, 1, -1, 2, -2, 3, -3, 7, -7, 8, -8, 13, -13, 255, -255, 256, -256,
            4096, -4096, 65535, -65535, 65536, -65536,
            0x7FFFFFFFLL, -0x7FFFFFFFLL, 0x80000000LL, -0x80000000LL,
            (1LL << 53) - 1, -((1LL << 53) - 1),
            (1LL << 53),     -(1LL << 53),
            (1LL << 53) + 1, -((1LL << 53) + 1),
            0x5555555555555555LL, -0x5555555555555555LL,
            INT64_MAX, INT64_MIN + 1, INT64_MIN
    };
    const size_t n64 = sizeof(vals64) / sizeof(*vals64);

    srm_puts("[1/3] Testing 64-bit edge matrix ");
    for (size_t i = 0; i < n64; i++) {
        for (size_t j = 0; j < n64; j++) {
            check_q(vals64[i], vals64[j]);
            check_qu((uint64_t)vals64[i], (uint64_t)vals64[j]);
        }
        srm_puts(".");
    }
    srm_puts("done\r\n");

    static const int32_t vals32[] = {
            0, 1, -1, 2, -2, 3, -3, 13, -13, 255, -255, 256, -256,
            4096, -4096, 65536, -65536, 0x55555555, -0x55555555,
            INT32_MAX, INT32_MIN + 1, INT32_MIN
    };
    const size_t n32 = sizeof(vals32) / sizeof(*vals32);

    srm_puts("[2/3] Testing 32-bit edge matrix ");
    for (size_t i = 0; i < n32; i++) {
        for (size_t j = 0; j < n32; j++) {
            check_l(vals32[i], vals32[j]);
            check_lu((uint32_t)vals32[i], (uint32_t)vals32[j]);
        }
        srm_puts(".");
    }
    srm_puts("done\r\n");

    srm_puts("[3/3] Running 8000 random vectors ");
    uint64_t rng = 0x123456789ABCDEF0ULL;
    for (int k = 0; k < 8000; k++) {
        if ((k & 0xFF) == 0) {
            srm_puts(".");
        }
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        uint64_t a = rng;
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        uint64_t b = (rng >> (k & 63)) | 1ULL;

        check_q((int64_t)a, (int64_t)b);
        check_qu(a, b);
        check_l((int32_t)a, (int32_t)b);
        check_lu((uint32_t)a, (uint32_t)b);
    }
    srm_puts(" done\r\n");

    if (failures == 0) {
        srm_puts("[PASS] All 8 routines (__divq, __remq, __divqu, __remqu, __divl, __reml, __divlu, __remlu) verified!\r\n");
    } else {
        srm_puts("[FAIL] ");
        srm_put_u64_dec((uint64_t)failures);
        srm_puts(" test failures detected.\r\n");
        return 1;
    }

    run_benchmarks();
    return 0;
}
