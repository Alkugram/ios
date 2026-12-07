#include "alkugram_presence.h"

#include "argon2.h"

#include <stdio.h>

int AlkuGramPresenceHash(int64_t user_id, uint8_t *output) {
    char password[64];
    int length;
    static const char salt[] = "alkugram-presence-v2";

    if (output == NULL) {
        return -1;
    }
    length = snprintf(password, sizeof(password), "alkugram-presence-v2:%lld", (long long)user_id);
    if (length <= 0 || (size_t)length >= sizeof(password)) {
        return -1;
    }
    return argon2id_hash_raw(2, 19456, 1, password, (size_t)length, salt, sizeof(salt) - 1, output, 32);
}
