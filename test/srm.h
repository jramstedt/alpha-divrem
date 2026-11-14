#ifndef ALPHA_SRM_H
#define ALPHA_SRM_H

#include <stdint.h>
#include <stddef.h>

#define SRM_CCB_PUTS 0x02UL

/* Assembly trampoline defined in crt0.S */
extern uint64_t srm_dispatch(uint64_t func, uint64_t arg1, uint64_t arg2,
                             uint64_t arg3, uint64_t arg4);

static size_t c_strlen(const char *s) {
    size_t len = 0;
    while (s[len] != '\0') {
        len++;
    }
    return len;
}

static void srm_puts(const char *str) {
    uint64_t len = (uint64_t)c_strlen(str);
    /* Channel 0 = primary console */
    srm_dispatch(SRM_CCB_PUTS, 0, (uint64_t)(uintptr_t)str, len, 0);
}

#endif //ALPHA_SRM_H
