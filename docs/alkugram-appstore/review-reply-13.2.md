# App Review: 13.2, guideline 5.6 (submission 4abe5f41)

## Reply in the Resolution Center

Hello,

Thank you for the review. We have removed from the App Store build everything that review could not see.

- **Plugins.** The plugin system ran scripts downloaded after installation. The plugin runtime, the script interpreter and the "Install Plugin" action are no longer part of the App Store binary.
- **Code switched off in the App Store build.** These features were present but turned off in the App Store build. They are now removed from the binary:
  - a profile customization screen;
  - an update checker that pointed to builds outside the App Store;
  - a background keep-alive;
  - a repeat-send action.
- **Developer statistics screen.** It was shown only to the developer's own account. It is no longer part of the App Store binary.

Nothing in the app is unlocked by a server flag, an account, a date or a region beyond what Telegram itself provides to every client. Every remaining feature is visible in Settings ▸ AlkuGram and is listed with its location in the App Review notes.

## App Review notes (replaces the current notes)

AlkuGram is an unofficial Telegram client built from the open-source Telegram-iOS code (GPL v2), using its own Telegram API id. Sign in with any Telegram phone number; the code arrives in the Telegram app or by SMS. If you need a test account with a login code, contact us at +1 563 283 1490 and we will provide one.

Everything the app does is visible in the interface; nothing is enabled remotely, per account, by date or by region.

Features beyond the official Telegram app (Settings ▸ AlkuGram unless noted):

- **Privacy:**
  - ghost mode (no read receipts, no "online" or "typing" status);
  - ask before watching stories;
  - "Always Online" while the app is open;
  - per-chat rules (do not mark as read, no typing status, lock a chat or folder).
- **Deleted and edited:** messages deleted by others and earlier versions of edited messages stay visible on this device, with an edit history.
- **Chats:**
  - message translation;
  - long texts sent in parts or as a file;
  - seconds in message times;
  - unread counters on avatars;
  - hide stories and group avatars;
  - restore conversations.
- **Save in Protected Chats** (off by default): lets the user save media and copy text in chats where saving is restricted. Forwarding from protected groups and channels stays blocked by Telegram's server, and secret chats stay protected.
- **Disable Ads** (off by default): hides sponsored messages in channels.
- **Profiles:** user ID with data center and estimated registration date; a group's administrators and their rights.
- **Interface:** customizable bottom tab bar, Dynamic Island styles, camera control.
- **Background Activity:** an optional Live Activity in the Dynamic Island for the app's ongoing work and new messages.
- **Wallet** (Settings ▸ Money): Telegram's own TON wallet from the open-source Telegram code. It is non-custodial, and the keys stay on the device.
