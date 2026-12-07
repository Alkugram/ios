#include "alkugram_presence.h"

#include <stdio.h>
#include <string.h>

/* Frozen output for user id 1. Changing it means the Android and iOS clients
   no longer publish the same presence hash. */
static const char kExpected[] = "8a69eaf3b609136e1543af7bf0169995140884fae73140171c80b596df284f07";

int main(void) {
    uint8_t output[32];
    char hex[65];
    int i;

    if (AlkuGramPresenceHash(1, output) != 0) {
        fprintf(stderr, "hash failed\n");
        return 1;
    }
    for (i = 0; i < 32; i++) {
        sprintf(hex + i * 2, "%02x", output[i]);
    }
    hex[64] = 0;
    if (strcmp(hex, kExpected) != 0) {
        fprintf(stderr, "got %s\n", hex);
        return 1;
    }
    return 0;
}
