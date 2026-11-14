/* main.c - Bare-metal Alpha EV56 Hello World in C */
#include <stdint.h>
#include <stddef.h>
#include "srm.h"

int main(void) {
    srm_puts("Hello, World from C on Alpha EV56 SRM!\r\n");
    return 0;
}
