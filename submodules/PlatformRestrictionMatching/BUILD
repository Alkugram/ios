load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("//build-system:alkugram_appstore.bzl", "ALKUGRAM_APPSTORE_COPTS")

swift_library(
    name = "PlatformRestrictionMatching",
    module_name = "PlatformRestrictionMatching",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ] + ALKUGRAM_APPSTORE_COPTS,
    deps = [
        "//submodules/TelegramCore:TelegramCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)
