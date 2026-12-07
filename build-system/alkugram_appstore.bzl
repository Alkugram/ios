# AlkuGram: what an App Store build leaves out. Code that the App Store build must not contain is compiled out with
# `#if !ALKUGRAM_APPSTORE` (or its files dropped from `srcs`), never just switched off at runtime: App Review treats
# code that is present but hidden as hidden functionality (guideline 5.6).
load("@build_configuration//:variables.bzl", "telegram_is_appstore_build")

ALKUGRAM_IS_APPSTORE = telegram_is_appstore_build == "true"

ALKUGRAM_APPSTORE_COPTS = ["-DALKUGRAM_APPSTORE"] if ALKUGRAM_IS_APPSTORE else []

def alkugram_appstore_exclude(paths):
    """Source paths left out of an App Store build."""
    return paths if ALKUGRAM_IS_APPSTORE else []
