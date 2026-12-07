load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "AlkuGramArgon2",
    module_name = "AlkuGramArgon2",
    enable_modules = True,
    srcs = ["Sources/AlkuGramArgon2.m"],
    hdrs = ["PublicHeaders/AlkuGramArgon2/AlkuGramArgon2.h"],
    includes = ["PublicHeaders"],
    deps = ["//third-party/argon2:argon2"],
    sdk_frameworks = ["Foundation"],
    visibility = ["//visibility:public"],
)
