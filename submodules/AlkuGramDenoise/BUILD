load("@rules_cc//cc:objc_library.bzl", "objc_library")

# AlkuGram: RNNoise voice noise suppression for voice messages (recording and playback).
objc_library(
    name = "AlkuGramDenoise",
    enable_modules = True,
    module_name = "AlkuGramDenoise",
    srcs = glob([
        "Sources/*.m",
    ]),
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    deps = [
        "//third-party/rnnoise:rnnoise",
    ],
    sdk_frameworks = [
        "Foundation",
    ],
    visibility = [
        "//visibility:public",
    ],
)
