load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("//build-system:alkugram_appstore.bzl", "ALKUGRAM_APPSTORE_COPTS")

swift_library(
    name = "PeerInfoData",
    module_name = "PeerInfoData",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ] + ALKUGRAM_APPSTORE_COPTS,
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/PeerPresenceStatusManager",
        "//submodules/TelegramStringFormatting",
        "//submodules/TelegramPresentationData",
        "//submodules/PeerAvatarGalleryUI",
        "//submodules/TelegramUIPreferences",
        "//submodules/TelegramNotices",
        "//submodules/AccountUtils",
        "//submodules/DeviceAccess",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode",
        "//submodules/PhotoResources",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode",
        "//submodules/WebUI",
        "//submodules/WalletContext",
        "//submodules/TemporaryCachedPeerDataManager",
    ],
    visibility = [
        "//visibility:public",
    ],
)
