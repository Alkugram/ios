#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Argon2id presence hash. Writes 32 bytes to output and returns 0, or a non-zero code.
int AlkuGramPresenceHash(int64_t userId, uint8_t *output);

NS_ASSUME_NONNULL_END
