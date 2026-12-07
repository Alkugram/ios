load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# The modules share `package` declarations, as in the SwiftPM package.
LOOM_COPTS = ["-package-name", "Loom"]

# Loom: Telegram's declarative UI engine (github.com/TelegramMessenger/Loom), vendored by update.sh.
# Only the platform-neutral core, the compiler and the UIKit host (LoomUIKit, AlkuGram's) are built for iOS;
# the upstream AppKit renderer (LoomUI) is not included.

objc_library(
    name = "LoomAtomic",
    module_name = "LoomAtomic",
    enable_modules = True,
    srcs = ["Sources/LoomAtomic/LoomAtomic.c"],
    hdrs = ["Sources/LoomAtomic/include/LoomAtomic.h"],
    includes = ["Sources/LoomAtomic/include"],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "LoomGame",
    module_name = "LoomGame",
    copts = LOOM_COPTS,
    srcs = glob(["Sources/LoomGame/**/*.swift"]),
    visibility = ["//visibility:public"],
)

swift_library(
    name = "LoomWireBytes",
    module_name = "LoomWireBytes",
    copts = LOOM_COPTS,
    srcs = glob(["Sources/LoomWireBytes/**/*.swift"]),
    visibility = ["//visibility:public"],
)

swift_library(
    name = "LoomTiledImport",
    module_name = "LoomTiledImport",
    copts = LOOM_COPTS,
    srcs = glob(["Sources/LoomTiledImport/**/*.swift"]),
    linkopts = ["-lz"],
    deps = [":LoomGame", ":LoomWireBytes"],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "LoomCore",
    module_name = "LoomCore",
    copts = LOOM_COPTS,
    srcs = glob(["Sources/LoomCore/**/*.swift"]),
    deps = [":LoomAtomic", ":LoomGame", ":LoomWireBytes"],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "LoomCompiler",
    module_name = "LoomCompiler",
    copts = LOOM_COPTS,
    srcs = glob(["Sources/LoomCompiler/**/*.swift"]),
    deps = [":LoomCore", ":LoomGame", ":LoomTiledImport"],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "LoomUIKit",
    module_name = "LoomUIKit",
    copts = LOOM_COPTS,
    srcs = glob(["Sources/LoomUIKit/**/*.swift"]),
    deps = [":LoomCore"],
    visibility = ["//visibility:public"],
)
