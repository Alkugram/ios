load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("//build-system:alkugram_appstore.bzl", "ALKUGRAM_APPSTORE_COPTS", "ALKUGRAM_IS_APPSTORE", "alkugram_appstore_exclude")

swift_library(
    name = "TelegramUIPreferences",
    module_name = "TelegramUIPreferences",
    srcs = glob([
        "Sources/**/*.swift",
    ], exclude = alkugram_appstore_exclude([
        "Sources/AlkuGramHidden.swift",
        "Sources/AlkuGramPresence.swift",
        "Sources/AlkuGramWebPush.swift",
        "Sources/AlkuGramClientKey.swift",
        "Sources/AlkuGramChatRules.swift",
    ])),
    copts = [
        "-warnings-as-errors",
    ] + ALKUGRAM_APPSTORE_COPTS,
    deps = [
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
    ] + ([] if ALKUGRAM_IS_APPSTORE else [
        "//submodules/AlkuGramHiddenCrypto:AlkuGramHiddenCrypto",
        "//submodules/AlkuGramArgon2:AlkuGramArgon2",
    ]),
    visibility = [
        "//visibility:public",
    ],
)
