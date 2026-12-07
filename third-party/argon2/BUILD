load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")

# PHC Argon2 20190702, portable ref implementation (CC0 or Apache-2.0). -O2 in every
# configuration: the presence hash is 19 MiB and is unusable at -O0.
cc_library(
    name = "argon2",
    srcs = [
        "src/alkugram_presence.c",
        "src/argon2.c",
        "src/blake2/blake2b.c",
        "src/core.c",
        "src/encoding.c",
        "src/ref.c",
        "src/thread.c",
    ] + glob([
        "src/**/*.h",
    ]),
    hdrs = [
        "include/alkugram_presence.h",
        "include/argon2.h",
    ],
    includes = [
        "include",
        "src",
    ],
    copts = [
        "-O2",
        "-std=c99",
    ],
    visibility = ["//visibility:public"],
)

cc_test(
    name = "presence_hash_test",
    srcs = ["presence_hash_test.c"],
    deps = [":argon2"],
)
