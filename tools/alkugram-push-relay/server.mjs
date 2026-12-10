// AlkuGram push relay for a plain server (Node.js 18+, no dependencies) — the same relay as worker.js,
// for running behind nginx instead of on Cloudflare. See README.md for the protocol.
//
//   APNS_KEY_PATH  path to AuthKey_XXXXXXXXXX.p8
//   APNS_KEY_ID    the key's 10-character id
//   APNS_TEAM_ID   the Apple Developer team id
//   APNS_TOPIC     the app's bundle id
//   SIGNERS_PATH   optional JSON with APNs keys of re-signed builds (default /etc/alkugram-push/signers.json):
//                  { "<bundle id>": { "keyPath": "/etc/alkugram-push/signers/AuthKey_X.p8", "keyId": "X", "teamId": "Y" } }
//                  Re-read when the file changes (checked at most once a minute) and on SIGHUP.
//   PORT           local port (default 8090), HOST (default 127.0.0.1)

import http from "node:http";
import http2 from "node:http2";
import crypto from "node:crypto";
import fs from "node:fs";
import { fcmPushMatch, handleFcmPush } from "./fcm.mjs";
import { handlePresence } from "./presence.mjs";

const MAX_BODY_BYTES = 2800;
// Endpoints the app switched away from (it gets pushes directly from Telegram then). Telegram doesn't reliably
// remove a Web Push subscription on account.unregisterDevice, but it does drop one whose endpoint answers 410.
const REVOKED_PATH = process.env.REVOKED_PATH || "/var/lib/alkugram-push/revoked.json";
const MAX_REQUEST_BYTES = 8192;

const config = {
  keyPath: process.env.APNS_KEY_PATH,
  keyId: process.env.APNS_KEY_ID,
  teamId: process.env.APNS_TEAM_ID,
  topic: process.env.APNS_TOPIC,
  port: parseInt(process.env.PORT || "8090", 10),
  host: process.env.HOST || "127.0.0.1",
};
for (const [name, value] of Object.entries(config)) {
  if (value === undefined || value === "") {
    console.error(`missing configuration: ${name}`);
    process.exit(1);
  }
}
// APNs credentials by bundle id (the push's apns-topic). The default app's come from the environment; re-signed
// builds (someone else's team and bundle id) add theirs to SIGNERS_PATH.
const SIGNERS_PATH = process.env.SIGNERS_PATH || "/etc/alkugram-push/signers.json";
const BUNDLE_ID_PATTERN = /^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/;
const defaultCredentials = {
  topic: config.topic,
  keyId: config.keyId,
  teamId: config.teamId,
  key: crypto.createPrivateKey(fs.readFileSync(config.keyPath, "utf8")),
  jwt: null,
  jwtTime: 0,
};
let signers = new Map();
let signersMtime = -1;
let signersCheckedAt = 0;
function loadSigners(force) {
  const now = Date.now();
  if (!force && now - signersCheckedAt < 60 * 1000) {
    return;
  }
  signersCheckedAt = now;
  let mtime = 0;
  try {
    mtime = fs.statSync(SIGNERS_PATH).mtimeMs;
  } catch (e) {
    mtime = 0;
  }
  if (!force && mtime === signersMtime) {
    return;
  }
  signersMtime = mtime;
  const next = new Map();
  if (mtime !== 0) {
    let parsed = {};
    try {
      parsed = JSON.parse(fs.readFileSync(SIGNERS_PATH, "utf8"));
    } catch (e) {
      console.error("can't read signers", e.message);
      return;
    }
    for (const [topic, entry] of Object.entries(parsed || {})) {
      if (!BUNDLE_ID_PATTERN.test(topic) || !entry || typeof entry.keyPath !== "string" || !/^[A-Z0-9]{10}$/.test(entry.keyId || "") || !/^[A-Z0-9]{10}$/.test(entry.teamId || "")) {
        console.error("skipping signer entry", topic);
        continue;
      }
      try {
        const key = crypto.createPrivateKey(fs.readFileSync(entry.keyPath, "utf8"));
        const previous = signers.get(topic);
        const same = previous && previous.keyId === entry.keyId && previous.teamId === entry.teamId;
        next.set(topic, { topic, keyId: entry.keyId, teamId: entry.teamId, key, jwt: same ? previous.jwt : null, jwtTime: same ? previous.jwtTime : 0 });
      } catch (e) {
        console.error("can't load signer key", topic, e.message);
      }
    }
  }
  signers = next;
  console.log(JSON.stringify({ time: new Date().toISOString(), signers: next.size }));
}
loadSigners(true);
process.on("SIGHUP", () => loadSigners(true));

// Nil for a bundle id the relay has no key for.
function credentialsFor(topic) {
  if (!topic || topic === config.topic) {
    return defaultCredentials;
  }
  loadSigners(false);
  return signers.get(topic) || null;
}

// The privacy policy App Store Connect links to (served from the file next to this script).
let privacyPage = "";
try {
  privacyPage = fs.readFileSync(new URL("./privacy.html", import.meta.url), "utf8");
} catch (e) {
  privacyPage = "AlkuGram privacy policy is temporarily unavailable.";
}

let revoked = new Set();
try {
  revoked = new Set(JSON.parse(fs.readFileSync(REVOKED_PATH, "utf8")));
} catch (e) {
  revoked = new Set();
}
function saveRevoked() {
  try {
    fs.writeFileSync(REVOKED_PATH + ".tmp", JSON.stringify([...revoked]));
    fs.renameSync(REVOKED_PATH + ".tmp", REVOKED_PATH);
  } catch (e) {
    console.error("can't save revoked endpoints", e.message);
  }
}

// Presence registry. Clients register an Argon2id tag of their Telegram user id (32 bytes, 64 hex characters:
// password "alkugram-presence-v2:<id>", salt "alkugram-presence-v2", 19 MiB, 2 iterations, parallelism 1). The old
// 16-character SHA-256 prefix is not stored: those ids were enumerable. A PUT of that old shape is acknowledged and
// discarded so already-shipped builds do not retry it forever.
const PRESENCE_PATH = process.env.PRESENCE_PATH || "/var/lib/alkugram-push/presence.json";
const PRESENCE_MAX = 500000;
const PRESENCE_RATE_PER_HOUR = 30;
let presence = new Set();
try {
  const loaded = JSON.parse(fs.readFileSync(PRESENCE_PATH, "utf8"));
  presence = new Set(Array.isArray(loaded) ? loaded.filter((item) => /^[0-9a-f]{64}$/.test(item)) : []);
} catch (e) {
  presence = new Set();
}
let presenceBody = null;
let presenceEtag = null;
function presenceList() {
  if (presenceBody === null) {
    presenceBody = JSON.stringify({ v: 2, h: [...presence].sort() });
    presenceEtag = '"' + crypto.createHash("sha1").update(presenceBody).digest("hex") + '"';
  }
  return [presenceBody, presenceEtag];
}
let presenceSaveTimer = null;
function savePresence() {
  presenceBody = null;
  if (presenceSaveTimer) {
    return;
  }
  presenceSaveTimer = setTimeout(() => {
    presenceSaveTimer = null;
    try {
      fs.writeFileSync(PRESENCE_PATH + ".tmp", JSON.stringify([...presence]));
      fs.renameSync(PRESENCE_PATH + ".tmp", PRESENCE_PATH);
    } catch (e) {
      console.error("can't save presence", e.message);
    }
  }, 2000);
}
const presenceRate = new Map();
function presenceAllowed(request) {
  const ip = request.headers["x-real-ip"] || request.headers["x-forwarded-for"] || request.socket.remoteAddress || "";
  const hour = Math.floor(Date.now() / 3600000);
  const entry = presenceRate.get(ip);
  if (!entry || entry.hour !== hour) {
    if (presenceRate.size > 10000) {
      presenceRate.clear();
    }
    presenceRate.set(ip, { hour, count: 1 });
    return true;
  }
  entry.count += 1;
  return entry.count <= PRESENCE_RATE_PER_HOUR;
}

// AlkuGram card appearance: how a user decorated their wallet card (skin, gift backdrop, gift stickers), so other
// AlkuGram users see it when they open that user's wallet. Keyed by the same user id hash as presence. The first
// write sets the account's secret (only its SHA-256 is kept); later writes and deletes must present it.
const APPEARANCE_PATH = process.env.APPEARANCE_PATH || "/var/lib/alkugram-push/appearance.json";
const APPEARANCE_MAX_BYTES = 8192;
let appearance = {};
try {
  appearance = JSON.parse(fs.readFileSync(APPEARANCE_PATH, "utf8"));
} catch (e) {
  appearance = {};
}
let appearanceSaveTimer = null;
function saveAppearance() {
  if (appearanceSaveTimer) {
    return;
  }
  appearanceSaveTimer = setTimeout(() => {
    appearanceSaveTimer = null;
    try {
      fs.writeFileSync(APPEARANCE_PATH + ".tmp", JSON.stringify(appearance));
      fs.renameSync(APPEARANCE_PATH + ".tmp", APPEARANCE_PATH);
    } catch (e) {
      console.error("can't save appearance", e.message);
    }
  }, 2000);
}
function secretHash(request) {
  const secret = request.headers["x-alku-secret"];
  if (typeof secret !== "string" || !/^[0-9a-f]{64}$/.test(secret)) {
    return null;
  }
  return crypto.createHash("sha256").update(secret).digest("hex");
}

function providerToken(credentials) {
  const now = Math.floor(Date.now() / 1000);
  if (credentials.jwt && now - credentials.jwtTime < 30 * 60) {
    return credentials.jwt;
  }
  const header = Buffer.from(JSON.stringify({ alg: "ES256", kid: credentials.keyId })).toString("base64url");
  const claims = Buffer.from(JSON.stringify({ iss: credentials.teamId, iat: now })).toString("base64url");
  const input = `${header}.${claims}`;
  const signature = crypto.sign("sha256", Buffer.from(input), { key: credentials.key, dsaEncoding: "ieee-p1363" });
  credentials.jwt = `${input}.${signature.toString("base64url")}`;
  credentials.jwtTime = now;
  return credentials.jwt;
}

// One HTTP/2 session per APNs host, reopened when it closes.
const sessions = new Map();
function apnsSession(host) {
  let session = sessions.get(host);
  if (!session || session.closed || session.destroyed) {
    session = http2.connect(`https://${host}`);
    session.on("error", (error) => console.error("apns session", host, error.message));
    session.on("close", () => sessions.delete(host));
    session.setTimeout(60 * 60 * 1000, () => session.close());
    sessions.set(host, session);
  }
  return session;
}

function sendToApns(host, deviceToken, headers, body) {
  return new Promise((resolve) => {
    const request = apnsSession(host).request({
      ":method": "POST",
      ":path": `/3/device/${deviceToken}`,
      ...headers,
    });
    let status = 0;
    let data = "";
    request.setEncoding("utf8");
    request.on("response", (responseHeaders) => {
      status = responseHeaders[":status"];
    });
    request.on("data", (chunk) => {
      data += chunk;
    });
    request.on("end", () => {
      let reason = null;
      try {
        reason = data ? JSON.parse(data).reason || null : null;
      } catch (e) {
        reason = null;
      }
      resolve({ status, reason });
    });
    request.on("error", (error) => resolve({ status: 0, reason: error.message }));
    request.setTimeout(15000, () => {
      request.close();
      resolve({ status: 0, reason: "timeout" });
    });
    request.end(body);
  });
}

function headerParameter(value, name) {
  if (!value) {
    return null;
  }
  for (const part of value.split(/[;,]/)) {
    const [key, ...rest] = part.trim().split("=");
    if (key === name) {
      return rest.join("=").replace(/"/g, "");
    }
  }
  return null;
}

function readBody(request) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    request.on("data", (chunk) => {
      size += chunk.length;
      if (size > MAX_REQUEST_BYTES) {
        reject(new Error("too large"));
        request.destroy();
        return;
      }
      chunks.push(chunk);
    });
    request.on("end", () => resolve(Buffer.concat(chunks)));
    request.on("error", reject);
  });
}

async function handlePush(request, environment, deviceToken, accountId, topic) {
  const credentials = credentialsFor(topic);
  if (!credentials) {
    request.resume();
    console.log(JSON.stringify({ time: new Date().toISOString(), env: environment, account: accountId, topic, unknownTopic: true }));
    // Telegram drops the subscription; the app subscribes again on its next launch, by then maybe with a key here.
    return [410, "unknown bundle id"];
  }
  const body = await readBody(request);
  const encoding = (request.headers["content-encoding"] || "aes128gcm").toLowerCase();

  const webPush = { a: accountId, e: encoding };
  if (body.length <= MAX_BODY_BYTES) {
    webPush.b = body.toString("base64");
  }
  if (encoding === "aesgcm") {
    webPush.s = headerParameter(request.headers["encryption"], "salt");
    webPush.k = headerParameter(request.headers["crypto-key"], "dh");
  }
  // Shown as is if the extension can't decrypt in time.
  const notification = {
    aps: {
      alert: { title: "AlkuGram", body: "Новое сообщение" },
      sound: "default",
      "mutable-content": 1,
    },
    wp: webPush,
  };

  const headers = {
    authorization: `bearer ${providerToken(credentials)}`,
    "apns-topic": credentials.topic,
    "apns-push-type": "alert",
    "apns-priority": request.headers["urgency"] === "low" ? "5" : "10",
    "content-type": "application/json",
  };
  const ttl = parseInt(request.headers["ttl"] || "0", 10);
  if (ttl > 0) {
    headers["apns-expiration"] = String(Math.floor(Date.now() / 1000) + ttl);
  }
  const host = environment === "s" ? "api.sandbox.push.apple.com" : "api.push.apple.com";
  const { status, reason } = await sendToApns(host, deviceToken, headers, JSON.stringify(notification));

  console.log(JSON.stringify({
    time: new Date().toISOString(),
    env: environment,
    account: accountId,
    topic: credentials === defaultCredentials ? undefined : credentials.topic,
    bytes: body.length,
    truncated: webPush.b === undefined,
    encoding,
    apns: status,
    reason,
  }));

  if (status === 200) {
    return [201, ""];
  }
  if (status === 410 || reason === "BadDeviceToken" || reason === "Unregistered" || reason === "DeviceTokenNotForTopic") {
    return [410, reason || "gone"];
  }
  return [502, reason || "apns error"];
}

const server = http.createServer(async (request, response) => {
  const url = new URL(request.url, "http://relay");
  // Builds re-signed under another bundle id append it: /push/<s|p>/<token>/<account>/<bundle id>.
  const match = url.pathname.match(/^\/push\/([sp])\/([0-9a-fA-F]{64,200})\/(-?\d{1,20})(?:\/([A-Za-z0-9.-]{3,155}))?$/);
  const control = url.pathname.match(/^\/(revoke|restore)\/([sp])\/([0-9a-fA-F]{64,200})\/(-?\d{1,20})(?:\/([A-Za-z0-9.-]{3,155}))?$/);
  const topicItem = url.pathname.match(/^\/topics\/([A-Za-z0-9.-]{3,155})$/);
  const presenceItem = url.pathname.match(/^\/presence\/([0-9a-f]{64})$/);
  const presenceLegacy = url.pathname.match(/^\/presence\/([0-9a-f]{16})$/);
  const appearanceItem = url.pathname.match(/^\/appearance\/([0-9a-f]{16})$/);
  try {
    // The "Alk" badge registry, v3 (presence.mjs): client-signed requests, Telegram-proven writes, token-gated reads.
    if (await handlePresence(request, response, url)) {
      return;
    }
    // Wallet-card looks are off until the writes are authenticated. Files on disk stay
    // as they are; nothing here reads them out or changes them. GET /presence is an empty list so
    // installed apps drop the copy they already downloaded (they only replace it on HTTP 200).
    if (request.method === "GET" && appearanceItem) {
      request.resume();
      response.writeHead(404, { "content-type": "text/plain", "cache-control": "no-store" });
      response.end("not found");
      return;
    }
    if ((request.method === "PUT" || request.method === "DELETE") && appearanceItem) {
      request.resume();
      response.writeHead(403, { "content-type": "text/plain", "cache-control": "no-store" });
      response.end("forbidden");
      return;
    }
    if (request.method === "GET" && url.pathname === "/presence") {
      const body = '{"v":2,"h":[]}';
      const etag = '"' + crypto.createHash("sha1").update(body).digest("hex") + '"';
      if (request.headers["if-none-match"] === etag) {
        response.writeHead(304, { etag, "cache-control": "no-store" });
        response.end();
        return;
      }
      response.writeHead(200, { "content-type": "application/json", etag, "cache-control": "no-store" });
      response.end(body);
      return;
    }
    if ((request.method === "PUT" || request.method === "DELETE") && (presenceLegacy || presenceItem)) {
      request.resume();
      response.writeHead(204, { "cache-control": "no-store" });
      response.end();
      return;
    }
    if (request.method === "GET" && topicItem) {
      // Whether pushes to this bundle id can be delivered: the app shows it in its relay settings.
      const supported = BUNDLE_ID_PATTERN.test(topicItem[1]) && credentialsFor(topicItem[1]) !== null;
      response.writeHead(supported ? 200 : 404, { "content-type": "application/json", "cache-control": "no-store" });
      response.end(JSON.stringify({ supported }));
      return;
    }
    if (request.method === "POST" && control) {
      const key = `${control[2]}/${control[3].toLowerCase()}/${control[4]}`;
      if (control[1] === "revoke") {
        revoked.add(key);
      } else {
        revoked.delete(key);
      }
      saveRevoked();
      console.log(JSON.stringify({ time: new Date().toISOString(), [control[1]]: control[4], env: control[2] }));
      response.writeHead(204);
      response.end();
      return;
    }
    if (request.method === "POST" && match && revoked.has(`${match[1]}/${match[2].toLowerCase()}/${match[3]}`)) {
      request.resume();
      console.log(JSON.stringify({ time: new Date().toISOString(), env: match[1], account: match[3], revoked: true }));
      response.writeHead(410, { "content-type": "text/plain" });
      response.end("gone");
      return;
    }
    if (request.method === "POST" && match) {
      const [status, text] = await handlePush(request, match[1], match[2].toLowerCase(), match[3], match[4]);
      response.writeHead(status, { "content-type": "text/plain" });
      response.end(text);
      return;
    }
    // Android: /push/f/<fcmToken>/<account> is forwarded over FCM (fcm.mjs).
    const fcm = fcmPushMatch(url.pathname);
    if (request.method === "POST" && fcm) {
      const [status, text] = await handleFcmPush(request, fcm);
      response.writeHead(status, { "content-type": "text/plain" });
      response.end(text);
      return;
    }
    if (request.method === "POST" && url.pathname.startsWith("/push/")) {
      // Subscriptions from builds before the APNs relay (/push/<deviceId>): tell Telegram to drop them.
      response.writeHead(410, { "content-type": "text/plain" });
      response.end("gone");
      return;
    }
    if (request.method === "GET" && (url.pathname === "/privacy" || url.pathname === "/privacy/")) {
      response.writeHead(200, { "content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=3600" });
      response.end(privacyPage);
      return;
    }
    response.writeHead(200, { "content-type": "text/plain; charset=utf-8" });
    response.end("AlkuGram push relay");
  } catch (error) {
    response.writeHead(400, { "content-type": "text/plain" });
    response.end(error.message);
  }
});
server.listen(config.port, config.host, () => {
  console.log(`AlkuGram push relay on ${config.host}:${config.port}`);
});
