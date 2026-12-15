load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("//build-system:alkugram_appstore.bzl", "ALKUGRAM_APPSTORE_COPTS")

swift_library(
    name = "AlkuGramLiveActivityAttributes",
    module_name = "AlkuGramLiveActivityAttributes",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ] + ALKUGRAM_APPSTORE_COPTS,
    visibility = [
        "//visibility:public",
    ],
)
