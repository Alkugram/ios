#import <AlkuGramDenoise/AlkuGramDenoise.h>

#import "rnnoise.h"

#define AlkuGramDenoiseFrameSize 480

@interface AlkuGramDenoiser () {
    DenoiseState *_state;
    float _input[AlkuGramDenoiseFrameSize];
    float _dry[AlkuGramDenoiseFrameSize];
    float _output[AlkuGramDenoiseFrameSize];
    NSInteger _position;
}

@end

@implementation AlkuGramDenoiser

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _state = rnnoise_create(NULL);
        _dryMix = 0.08f;
        [self clearBuffers];
    }
    return self;
}

- (void)dealloc {
    if (_state != NULL) {
        rnnoise_destroy(_state);
        _state = NULL;
    }
}

- (void)clearBuffers {
    memset(_input, 0, sizeof(_input));
    memset(_dry, 0, sizeof(_dry));
    memset(_output, 0, sizeof(_output));
    _position = 0;
}

- (void)reset {
    if (_state != NULL) {
        rnnoise_destroy(_state);
    }
    _state = rnnoise_create(NULL);
    [self clearBuffers];
}

static inline int16_t AlkuGramDenoiseClamp(float value) {
    if (value > 32767.0f) {
        return 32767;
    }
    if (value < -32768.0f) {
        return -32768;
    }
    return (int16_t)value;
}

/// Feeds one sample (int16 scale) and returns the sample one frame earlier, denoised.
static inline float AlkuGramDenoiseStep(AlkuGramDenoiser *self, float sample) {
    float result = self->_output[self->_position];
    self->_input[self->_position] = sample;
    self->_dry[self->_position] = sample;
    self->_position += 1;
    if (self->_position == AlkuGramDenoiseFrameSize) {
        self->_position = 0;
        if (self->_state != NULL) {
            rnnoise_process_frame(self->_state, self->_output, self->_input);
            float dryMix = self->_dryMix;
            if (dryMix > 0.0f) {
                float wet = 1.0f - dryMix;
                for (int i = 0; i < AlkuGramDenoiseFrameSize; i++) {
                    self->_output[i] = self->_output[i] * wet + self->_dry[i] * dryMix;
                }
            }
        } else {
            memcpy(self->_output, self->_input, sizeof(self->_output));
        }
    }
    return result;
}

- (void)processMono:(int16_t *)samples count:(NSInteger)count {
    for (NSInteger i = 0; i < count; i++) {
        samples[i] = AlkuGramDenoiseClamp(AlkuGramDenoiseStep(self, (float)samples[i]));
    }
}

- (void)processStereo:(int16_t *)samples frameCount:(NSInteger)frameCount {
    for (NSInteger i = 0; i < frameCount; i++) {
        float mono = ((float)samples[i * 2] + (float)samples[i * 2 + 1]) * 0.5f;
        int16_t value = AlkuGramDenoiseClamp(AlkuGramDenoiseStep(self, mono));
        samples[i * 2] = value;
        samples[i * 2 + 1] = value;
    }
}

@end
