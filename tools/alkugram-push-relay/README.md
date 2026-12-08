# AlkuGram push relay

Telegram's servers only hold APNs keys for Telegram's own apps, so they can't push to AlkuGram.
AlkuGram instead subscribes to **Web Push** (like web.telegram.org, `account.registerDevice` with
`token_type = 10`) with this relay as the endpoint, and the relay forwards each push to APNs with
AlkuGram's own key.

```
Telegram ──Web Push (RFC 8291, encrypted)──▶ relay ──APNs (same ciphertext)──▶ iPhone
                                                                              └ Notification Service
                                                                                Extension decrypts
```

The payload is end-to-end encrypted to a key pair generated on the phone (`AlkuGramWebPush`), so the
relay can't read messages. It is stateless: the endpoint path carries everything it needs,
`/push/<s|p>/<apnsTokenHex>/<accountRecordId>` (`s` = APNs sandbox for development-signed builds,
`p` = production for TestFlight / App Store / Ad Hoc). It sees the APNs token, the account record id
(a random number, not the Telegram user id), body sizes and timing.

The APNs notification it sends:

```json
{"aps": {"alert": {"title": "AlkuGram", "body": "Новое сообщение"}, "sound": "default", "mutable-content": 1},
 "wp": {"a": "<accountRecordId>", "e": "aes128gcm|aesgcm", "b": "<base64 body>", "s": "<salt>", "k": "<dh>"}}
```

The alert is only shown if the extension fails; normally it decrypts `wp` and shows the real message.
Bodies over 2800 bytes are sent without `b` (APNs allows 4 KB), and the generic alert is shown.

## Deployed: push.alkugram.lol

`server.mjs` (Node 22, no dependencies) runs as `alkugram-push.service` on the server behind nginx
(`127.0.0.1:8787`, everything except `/shop/`). Configuration is in `/etc/alkugram-push.env`, the key
in `/etc/alkugram-push/AuthKey.p8` (root:alkugram-push, 640). Logs: `journalctl -u alkugram-push -f`
(one line per push: APNs status and reason, never the content). Update:

```sh
scp tools/alkugram-push-relay/server.mjs root@81.90.17.154:/opt/alkugram-push/server.mjs
ssh root@81.90.17.154 systemctl restart alkugram-push
```

### Re-signed builds (other bundle ids)

A build re-signed by someone else has their bundle id and team, so APNs accepts its pushes only with
their key. The app appends its bundle id to the endpoint when it isn't `com.alkugram.ios`:
`/push/<s|p>/<token>/<account>/<bundleId>`, and asks `GET /topics/<bundleId>` (`{"supported": true|false}`)
to show in its relay settings whether pushes can arrive. The relay picks the key by that bundle id from
`/etc/alkugram-push/signers.json` (`SIGNERS_PATH`); an unknown one gets `410` (Telegram drops the
subscription, the app subscribes again on its next launch):

```json
{ "com.friend.telegram": { "keyPath": "/etc/alkugram-push/signers/AuthKey_ABCDE12345.p8", "keyId": "ABCDE12345", "teamId": "FGHIJ67890" } }
```

Keys: `root:alkugram-push`, 640. The file is re-read when it changes (within a minute) or on
`systemctl kill -s HUP alkugram-push`; no restart needed. Signer instructions: `SIGNERS.md`.
`worker.js` (Cloudflare) has only the default key.

Telegram sends `aesgcm` (measured: 300–770 byte bodies, `ttl: 2419200`, `urgency: high`).
POSTs to the stage-1 paths `/push/<deviceId>` get `410 Gone` so Telegram drops those subscriptions.

## Alternative: Cloudflare Workers (worker.js, free tier: 100k pushes a day)

```sh
cd tools/alkugram-push-relay
npx wrangler login                                   # opens the browser, sign in to Cloudflare
npx wrangler secret put APNS_KEY < ~/.alkugram-secrets/AuthKey_2457X6L7LH.p8
npx wrangler deploy                                  # prints https://alkugram-push.<name>.workers.dev
```

`APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_TOPIC` (the bundle id) are in `wrangler.toml`. Never commit
the `.p8` key.

Then put the printed address into `AlkuGramWebPush.defaultRelayUrl` (so every install uses it) or into
AlkuGram ▸ Settings ▸ AlkuGram ▸ Push Notifications, and tap **Connect**.

Debugging: `npx wrangler tail` shows every push live (APNs status and reason, never the content).
For a persistent log see the comment in `wrangler.toml`.

## Responses to Telegram

- APNs 200 → `201 Created`.
- APNs `BadDeviceToken` / `Unregistered` / `DeviceTokenNotForTopic` / 410 → `410 Gone`, so Telegram
  drops the subscription (the app registers a new one with its next APNs token).
- Anything else → `502`.
