load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load(
    "@build_bazel_rules_apple//apple:resources.bzl",
    "apple_resource_bundle",
)
load("//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

# Telegram 13.3's gift drop shaders, prebuilt (MetalResources/build_metallibs.py).
filegroup(
    name = "ProfileGiftShaders",
    srcs = glob([
        "MetalResources/*.metallib",
    ]),
)

plist_fragment(
    name = "ProfileGiftShadersBundleInfoPlist",
    extension = "plist",
    template =
    """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.ProfileGiftShaders</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>ProfileGiftShaders</string>
    """
)

apple_resource_bundle(
    name = "ProfileGiftShadersBundle",
    infoplists = [
        ":ProfileGiftShadersBundleInfoPlist",
    ],
    resources = [
        ":ProfileGiftShaders",
    ],
)

swift_library(
    name = "PeerInfoCoverComponent",
    module_name = "PeerInfoCoverComponent",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":ProfileGiftShadersBundle",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/MultiAnimationRenderer",
        "//submodules/TelegramUI/Components/AnimationCache",
        "//submodules/Components/ComponentDisplayAdapters",
        "//submodules/Components/HierarchyTrackingLayer",
        "//submodules/TelegramUI/Components/EmojiTextAttachmentView",
        "//submodules/Utils/LokiRng",
        "//submodules/TextFormat",
        "//submodules/AvatarNode",
        "//submodules/Components/BundleIconComponent",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode",
        "//submodules/TelegramStringFormatting",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/MetalEngine",
    ],
    visibility = [
        "//visibility:public",
    ],
)
