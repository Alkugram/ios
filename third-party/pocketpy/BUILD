load("@rules_cc//cc:objc_library.bzl", "objc_library")

# pocketpy v2.2.0 (MIT, https://github.com/pocketpy/pocketpy), the release amalgamation, plus AlkuGram's bridge
# (alkupy.c) used to run exteraGram-style `.plugin` files.
public_headers = glob([
    "PublicHeaders/**/*.h",
])

objc_library(
    name = "PocketPy",
    enable_modules = True,
    module_name = "PocketPy",
    srcs = glob([
        "Sources/*.c",
    ]),
    hdrs = public_headers,
    includes = [
        "PublicHeaders/pocketpy",
    ],
    copts = [
        "-std=c11",
        # No `os` module and no file access from plugins; imports go through the app's handler only.
        "-DPK_ENABLE_OS=0",
        # Lets the app stop a plugin that loops forever.
        "-DPK_ENABLE_WATCHDOG=1",
        "-DNDEBUG=1",
        "-Wno-all",
        "-Wno-everything",
    ],
    visibility = [
        "//visibility:public",
    ],
)
