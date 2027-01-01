load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "RoundVideoRecording",
    module_name = "RoundVideoRecording",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/Chat/RoundVideoShape",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test: records, packs and exports drawn pictures, no camera needed.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/RoundVideoRecording:RoundVideoRecordingTests`.
swift_test(
    name = "RoundVideoRecordingTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":RoundVideoRecording",
        "//submodules/TelegramUI/Components/Chat/RoundVideoShape",
    ],
)
