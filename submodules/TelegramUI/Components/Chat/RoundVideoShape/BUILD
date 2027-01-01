load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "RoundVideoShape",
    module_name = "RoundVideoShape",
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

# Host (macOS) test: the module needs nothing but Foundation and CoreGraphics.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/RoundVideoShape:RoundVideoShapeTests`.
swift_test(
    name = "RoundVideoShapeTests",
    srcs = [
        "Tests/RoundVideoShapeTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":RoundVideoShape",
    ],
)
