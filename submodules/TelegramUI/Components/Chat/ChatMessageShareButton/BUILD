load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("//build-system:alkugram_appstore.bzl", "ALKUGRAM_APPSTORE_COPTS")

swift_library(
    name = "ChatMessageShareButton",
    module_name = "ChatMessageShareButton",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ] + ALKUGRAM_APPSTORE_COPTS,
    deps = [
        "//submodules/AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/AccountContext",
        "//submodules/TelegramCore",
        "//submodules/WallpaperBackgroundNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/ContextUI",
        "//submodules/Components/HierarchyTrackingLayer",
        "//submodules/TelegramUI/Components/StaticGlassBackground",
    ],
    visibility = [
        "//visibility:public",
    ],
)
