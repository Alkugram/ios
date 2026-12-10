// AlkuGram "Alk" badge registry, v3: who uses AlkuGram, readable and writable only from AlkuGram itself.
//
// Two locks on every request:
// 1. The client key. Each request carries `X-Alk-Sig: <unix time>.<hex HMAC-SHA256(ALK_CLIENT_KEY,
//    "<METHOD>\n<path>\n<unix time>")>`. The key is compiled into AlkuGram, so this keeps out anyone who has not
//    taken the app apart; it is not a secret against someone who has.
// 2. Telegram's signature. A client trades signed @AlkuHelperbot web view data (the same proof the hidden message
//    key directory takes) for a token: POST /presence/session {initData, register?, unregister?}. The proof names the
//    Telegram user, so an account can only ever add or remove itself. The server derives the badge hash from that
//    verified id (Argon2id, the same parameters as the clients), never from anything the client sends.
//    GET /presence then needs `Authorization: Bearer <token>`.
//
// Load: the signature checks (HMAC, Ed25519) are cheap and run first; the memory-hard hash runs only for a proof that
// verified and was not used before, at most ARGON_CONCURRENCY at a time with a short queue. Entries not renewed for
// PRESENCE_TTL_DAYS leave the list (clients renew daily). Tokens and users are rate-limited per Telegram user id,
// since every request reaches this process from the local nginx (no client address).

import crypto from "node:crypto";
import fs from "node:fs";
import { argon2id } from "hash-wasm";

const PRESENCE_PATH = process.env.PRESENCE_V3_PATH || "/var/lib/alkugram-push/presence-v3.json";
// 32 bytes, given as 64 hex characters.
const CLIENT_KEY = /^[0-9a-f]{64}$/i.test(process.env.ALK_CLIENT_KEY || "") ? Buffer.from(process.env.ALK_CLIENT_KEY, "hex") : null;
const TOKEN_SECRET = process.env.PRESENCE_TOKEN_SECRET || "";
const BOT_ID = process.env.PRESENCE_BOT_ID || "8923785049";
const TELEGRAM_PUBLIC_KEY_HEX = "e7bf03a2fa4602af4580703d88dda5bb59f32ed8b02a56c187fe7d34caed242d";
const MAX_AUTH_AGE_SECONDS = 15 * 60;
const MAX_CLOCK_SKEW_SECONDS = 10 * 60;
const TOKEN_LIFETIME_SECONDS = 7 * 24 * 60 * 60;
const PRESENCE_TTL_DAYS = 30;
const PRESENCE_MAX = 200000;
const MAX_BODY_BYTES = 8192;
const ARGON_CONCURRENCY = 2;
const ARGON_QUEUE_MAX = 32;
const SESSIONS_PER_USER_HOUR = 12;
const LISTS_PER_USER_HOUR = 60;
const SESSIONS_PER_HOUR_TOTAL = 3000;

const telegramKey = crypto.createPublicKey({
  key: Buffer.concat([Buffer.from("302a300506032b6570032100", "hex"), Buffer.from(TELEGRAM_PUBLIC_KEY_HEX, "hex")]),
  format: "der",
  type: "spki",
});

// { "<argon2 hex>": <last renewal, ms> }
let entries = {};
try {
  const loaded = JSON.parse(fs.readFileSync(PRESENCE_PATH, "utf8"));
  if (loaded && typeof loaded === "object" && !Array.isArray(loaded)) {
    for (const [hash, time] of Object.entries(loaded)) {
      if (/^[0-9a-f]{64}$/.test(hash) && Number.isFinite(time)) {
        entries[hash] = time;
      }
    }
  }
} catch (e) {
  entries = {};
}

let listBody = null;
let listEtag = null;
function list() {
  if (listBody === null) {
    listBody = JSON.stringify({ v: 3, h: Object.keys(entries).sort() });
    listEtag = '"' + crypto.createHash("sha1").update(listBody).digest("hex") + '"';
  }
  return [listBody, listEtag];
}

let saveTimer = null;
function changed() {
  listBody = null;
  if (saveTimer) {
    return;
  }
  saveTimer = setTimeout(() => {
    saveTimer = null;
    try {
      fs.writeFileSync(PRESENCE_PATH + ".tmp", JSON.stringify(entries));
      fs.renameSync(PRESENCE_PATH + ".tmp", PRESENCE_PATH);
    } catch (e) {
      console.error("can't save presence", e.message);
    }
  }, 2000);
}

function prune() {
  const limit = Date.now() - PRESENCE_TTL_DAYS * 24 * 3600 * 1000;
  let removed = 0;
  for (const [hash, time] of Object.entries(entries)) {
    if (time < limit) {
      delete entries[hash];
      removed += 1;
    }
  }
  if (removed) {
    changed();
  }
}
prune();
setInterval(prune, 6 * 3600 * 1000).unref();

// Rate limits: a counter per key per hour.
const counters = new Map();
function within(key, perHour) {
  const hour = Math.floor(Date.now() / 3600000);
  let entry = counters.get(key);
  if (!entry || entry.hour !== hour) {
    if (counters.size > 200000) {
      counters.clear();
    }
    entry = { hour, count: 0 };
    counters.set(key, entry);
  }
  entry.count += 1;
  return entry.count <= perHour;
}

function hmac(key, text) {
  return crypto.createHmac("sha256", key).update(text).digest();
}

function safeEqual(a, b) {
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

function clientSigned(request, path) {
  if (!CLIENT_KEY) {
    return false;
  }
  const header = request.headers["x-alk-sig"];
  const match = typeof header === "string" ? header.match(/^(\d{9,11})\.([0-9a-f]{64})$/) : null;
  if (!match) {
    return false;
  }
  const time = Number(match[1]);
  if (Math.abs(Date.now() / 1000 - time) > MAX_CLOCK_SKEW_SECONDS) {
    return false;
  }
  const expected = hmac(CLIENT_KEY, `${request.method}\n${path}\n${match[1]}`);
  return safeEqual(expected, Buffer.from(match[2], "hex"));
}

function makeToken(userId) {
  const payload = Buffer.from(JSON.stringify({ u: userId, e: Math.floor(Date.now() / 1000) + TOKEN_LIFETIME_SECONDS })).toString("base64url");
  return payload + "." + hmac(TOKEN_SECRET, payload).toString("base64url");
}

function tokenUser(request) {
  const header = request.headers["authorization"];
  const match = typeof header === "string" ? header.match(/^Bearer ([A-Za-z0-9_-]{8,400})\.([A-Za-z0-9_-]{43})$/) : null;
  if (!match || !TOKEN_SECRET) {
    return null;
  }
  if (!safeEqual(hmac(TOKEN_SECRET, match[1]), Buffer.from(match[2], "base64url"))) {
    return null;
  }
  try {
    const payload = JSON.parse(Buffer.from(match[1], "base64url").toString("utf8"));
    if (typeof payload.u === "string" && Number.isFinite(payload.e) && payload.e > Date.now() / 1000) {
      return payload.u;
    }
  } catch (e) {}
  return null;
}

// Each Telegram signature is accepted once while it is fresh.
const usedSignatures = new Map();
function consume(signature, authDate) {
  const now = Date.now() / 1000;
  if (usedSignatures.size > 50000) {
    for (const [key, time] of usedSignatures) {
      if (now - time > MAX_AUTH_AGE_SECONDS) {
        usedSignatures.delete(key);
      }
    }
  }
  const key = crypto.createHash("sha256").update(signature).digest("hex");
  if (usedSignatures.has(key)) {
    return false;
  }
  usedSignatures.set(key, authDate);
  return true;
}

/// The Telegram user id the signed @AlkuHelperbot web view data names, or a reason string prefixed with "!".
function verifiedUser(initData) {
  if (typeof initData !== "string" || initData.length > 4096) {
    return "!no init data";
  }
  const params = new URLSearchParams(initData);
  const signature = params.get("signature");
  if (!signature) {
    return "!no signature";
  }
  const pairs = [];
  for (const [key, value] of params) {
    if (key !== "hash" && key !== "signature") {
      pairs.push(`${key}=${value}`);
    }
  }
  pairs.sort();
  let valid = false;
  try {
    valid = crypto.verify(null, Buffer.from(`${BOT_ID}:WebAppData\n` + pairs.join("\n")), telegramKey, Buffer.from(signature, "base64url"));
  } catch (e) {
    valid = false;
  }
  if (!valid) {
    return "!signature does not verify";
  }
  const authDate = Number(params.get("auth_date"));
  if (!Number.isFinite(authDate) || Math.abs(Date.now() / 1000 - authDate) > MAX_AUTH_AGE_SECONDS) {
    return "!stale auth_date";
  }
  let userId = null;
  try {
    const user = JSON.parse(params.get("user") || "null");
    if (user && /^\d{1,20}$/.test(String(user.id))) {
      userId = String(user.id);
    }
  } catch (e) {}
  if (!userId) {
    return "!no user";
  }
  if (!consume(signature, authDate)) {
    return "!init data already used";
  }
  return userId;
}

let argonRunning = 0;
const argonQueue = [];
function badgeHash(userId) {
  return new Promise((resolve, reject) => {
    const run = () => {
      argonRunning += 1;
      argon2id({ password: `alkugram-presence-v2:${userId}`, salt: "alkugram-presence-v2", parallelism: 1, iterations: 2, memorySize: 19456, hashLength: 32, outputType: "hex" })
        .then(resolve, reject)
        .finally(() => {
          argonRunning -= 1;
          const next = argonQueue.shift();
          if (next) {
            next();
          }
        });
    };
    if (argonRunning < ARGON_CONCURRENCY) {
      run();
    } else if (argonQueue.length < ARGON_QUEUE_MAX) {
      argonQueue.push(run);
    } else {
      reject(new Error("busy"));
    }
  });
}

function readBody(request) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    request.on("data", (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        reject(new Error("too large"));
        request.destroy();
        return;
      }
      chunks.push(chunk);
    });
    request.on("end", () => {
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString("utf8") || "{}"));
      } catch (e) {
        reject(new Error("bad json"));
      }
    });
    request.on("error", reject);
  });
}

function send(response, status, body, headers = {}) {
  const text = body === undefined ? "" : typeof body === "string" ? body : JSON.stringify(body);
  response.writeHead(status, { "content-type": typeof body === "string" ? "text/plain" : "application/json", "cache-control": "no-store", ...headers });
  response.end(text);
}

const EMPTY_V2 = '{"v":2,"h":[]}';
const EMPTY_V2_ETAG = '"' + crypto.createHash("sha1").update(EMPTY_V2).digest("hex") + '"';

/// Handles /presence and /presence/*. Returns false for any other path.
export async function handlePresence(request, response, url) {
  const path = url.pathname;
  if (path !== "/presence" && !path.startsWith("/presence/")) {
    return false;
  }
  // Builds before v3: an empty list (so they drop what they downloaded) and their writes are acknowledged and
  // dropped, so they do not retry forever.
  const signed = clientSigned(request, path);
  if (!signed) {
    request.resume();
    if (request.method === "GET" && path === "/presence") {
      if (request.headers["if-none-match"] === EMPTY_V2_ETAG) {
        response.writeHead(304, { etag: EMPTY_V2_ETAG, "cache-control": "no-store" });
        response.end();
      } else {
        send(response, 200, JSON.parse(EMPTY_V2), { etag: EMPTY_V2_ETAG });
      }
    } else if ((request.method === "PUT" || request.method === "DELETE") && /^\/presence\/[0-9a-f]{16,64}$/.test(path)) {
      send(response, 204);
    } else {
      send(response, 403, "forbidden");
    }
    return true;
  }

  if (request.method === "POST" && path === "/presence/session") {
    if (!within("sessions", SESSIONS_PER_HOUR_TOTAL)) {
      request.resume();
      send(response, 429, "slow down");
      return true;
    }
    let body;
    try {
      body = await readBody(request);
    } catch (e) {
      send(response, 400, e.message);
      return true;
    }
    const userId = verifiedUser(body.initData);
    if (userId.startsWith("!")) {
      console.log(JSON.stringify({ time: new Date().toISOString(), presence: "rejected", reason: userId.slice(1) }));
      send(response, 403, "bad telegram data");
      return true;
    }
    if (!within("session:" + userId, SESSIONS_PER_USER_HOUR)) {
      send(response, 429, "slow down");
      return true;
    }
    if (body.register === true || body.unregister === true) {
      let hash;
      try {
        hash = await badgeHash(userId);
      } catch (e) {
        send(response, 503, "busy", { "retry-after": "60" });
        return true;
      }
      if (body.unregister === true) {
        if (entries[hash] !== undefined) {
          delete entries[hash];
          changed();
        }
      } else if (entries[hash] !== undefined || Object.keys(entries).length < PRESENCE_MAX) {
        const isNew = entries[hash] === undefined;
        entries[hash] = Date.now();
        if (isNew) {
          changed();
        } else if (saveTimer === null) {
          // A renewal changes no hash in the list; save it without rebuilding the body.
          const keepBody = listBody;
          const keepEtag = listEtag;
          changed();
          listBody = keepBody;
          listEtag = keepEtag;
        }
      }
    }
    send(response, 200, { token: makeToken(userId), expires: TOKEN_LIFETIME_SECONDS });
    return true;
  }

  if (request.method === "GET" && path === "/presence") {
    request.resume();
    const userId = tokenUser(request);
    if (!userId) {
      send(response, 401, "token required");
      return true;
    }
    if (!within("list:" + userId, LISTS_PER_USER_HOUR)) {
      send(response, 429, "slow down");
      return true;
    }
    const [body, etag] = list();
    if (request.headers["if-none-match"] === etag) {
      response.writeHead(304, { etag, "cache-control": "no-store" });
      response.end();
      return true;
    }
    response.writeHead(200, { "content-type": "application/json", etag, "cache-control": "no-store" });
    response.end(body);
    return true;
  }

  request.resume();
  send(response, 404, "not found");
  return true;
}
