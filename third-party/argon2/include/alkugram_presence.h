#ifndef ALKUGRAM_PRESENCE_H
#define ALKUGRAM_PRESENCE_H

#include <stdint.h>

/* Argon2id of "alkugram-presence-v2:<user_id>", salt "alkugram-presence-v2",
   t=2, m=19456 KiB, p=1, version 0x13, 32-byte output. Same parameters as the
   Android client. Returns 0 and writes 32 bytes to output. */
int AlkuGramPresenceHash(int64_t user_id, uint8_t *output);

#endif
