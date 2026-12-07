# Loom (vendored)

Telegram's declarative UI engine, https://github.com/TelegramMessenger/Loom. AlkuGram uses it for plugin screens
(`AlkuGram.ui.openLoom`, `AlkuGram.settingsLoom`), rendered by `LoomUIKit`, a UIKit host written for AlkuGram
(upstream ships only an AppKit renderer).

- Update: `./update.sh [path-to-loom-checkout]` (default `~/build/Loom`, branch `ios-port`). `UPSTREAM_REVISION`
  records the commit copied.
- Licence: upstream had **no LICENSE file** when this was vendored (2026-12-01). Do not ship builds containing it until
  upstream publishes one.
