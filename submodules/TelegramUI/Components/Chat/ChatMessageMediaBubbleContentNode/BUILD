load("//build-system:alkugram_appstore.bzl", "ALKUGRAM_APPSTORE_COPTS", "alkugram_appstore_exclude")
load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "ChatMessageMediaBubbleContentNode",
    module_name = "ChatMessageMediaBubbleContentNode",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ] + ALKUGRAM_APPSTORE_COPTS,
    deps = [
        "//submodules/AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/TelegramUIPreferences",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/GridMessageSelectionNode",
        "//submodules/PhotoResources",
        "//submodules/GalleryUI",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageBubbleContentNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/TelegramUI/Components/Chat/ChatMessageInteractiveMediaNode",
        "//submodules/TelegramUniversalVideoContent",
    ],
    visibility = [
        "//visibility:public",
    ],
)
