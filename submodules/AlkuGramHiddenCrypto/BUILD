load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "AlkuGramHiddenCrypto",
    module_name = "AlkuGramHiddenCrypto",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test: Foundation and CryptoKit only.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/AlkuGramHiddenCrypto:AlkuGramHiddenCryptoTests`.
swift_test(
    name = "AlkuGramHiddenCryptoTests",
    srcs = [
        "Tests/AlkuGramHiddenCryptoTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":AlkuGramHiddenCrypto",
    ],
)
