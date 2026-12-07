load("@build_bazel_rules_apple//apple:apple.bzl", "apple_static_xcframework_import")

# AlkuGram: direct TON Site client (Go, tonutils), built by build.sh with gomobile.
apple_static_xcframework_import(
    name = "TonSite",
    xcframework_imports = glob(["TonSite.xcframework/**"]),
    sdk_dylibs = ["libresolv"],
    sdk_frameworks = ["Security", "CoreFoundation"],
    visibility = ["//visibility:public"],
)
