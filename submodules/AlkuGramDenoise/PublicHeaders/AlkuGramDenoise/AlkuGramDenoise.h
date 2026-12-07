#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// AlkuGram: streaming RNNoise noise suppression for 16-bit PCM. Samples are processed in place in blocks of any
/// size; the output lags the input by one RNNoise frame (480 samples, 10 ms at 48 kHz). Not thread-safe: use one
/// instance per stream from one queue.
@interface AlkuGramDenoiser : NSObject

/// 0...1: how much of the original signal is mixed back in (softens artifacts). Default 0.08.
@property (nonatomic) float dryMix;

- (instancetype)init;

/// Clears the model state and the 10 ms delay line (after a seek or a new stream).
- (void)reset;

/// Mono samples.
- (void)processMono:(int16_t *)samples count:(NSInteger)count;

/// Interleaved stereo frames: both channels are mixed down, denoised, and written back to both.
- (void)processStereo:(int16_t *)samples frameCount:(NSInteger)frameCount;

@end

NS_ASSUME_NONNULL_END
