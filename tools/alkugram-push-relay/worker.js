// AlkuGram push relay: forwards Telegram's Web Push requests to APNs with AlkuGram's own key.
//
// Telegram only holds APNs keys for its own apps, so it can't push to AlkuGram. AlkuGram instead registers
// `https://<this worker>/push/<s|p>/<apnsTokenHex>/<accountRecordId>` with Telegram as a Web Push endpoint
// (account.registerDevice, token_type 10). Telegram POSTs RFC 8291 encrypted pushes here; the payload is
// encrypted to a key only the phone has, so this worker can't read it. It wraps the ciphertext in an APNs
// notification with mutable-content, and AlkuGram's Notification Service Extension decrypts it on the phone.
//
// The worker is stateless: everything it needs is in the URL. Configuration (see README.md):
//   APNS_KEY      secret  contents of AuthKey_XXXXXXXXXX.p8
//   APNS_KEY_ID   var     the key's 10-character id
//   APNS_TEAM_ID  var     the Apple Developer team id
//   APNS_TOPIC    var     the app's bundle id
//   LOG (optional KV) + LOG_KEY (optional secret): keep the last pushes for GET /log?key=<LOG_KEY>

const MAX_LOG = 50;
// APNs accepts 4096 bytes of payload; the body is base64 inside JSON next to the fallback alert.
const MAX_BODY_BYTES = 2800;

let cachedJwt = null;
let cachedJwtTime = 0;

function base64UrlFromBytes(bytes) {
  let binary = "";
  for (const byte of new Uint8Array(bytes)) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64FromBytes(bytes) {
  let binary = "";
  for (const byte of new Uint8Array(bytes)) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary);
}

// The provider token: an ES256 JWT, valid for an hour, which Apple asks to refresh at most every 20 minutes.
async function providerToken(env) {
  const now = Math.floor(Date.now() / 1000);
  if (cachedJwt && now - cachedJwtTime < 30 * 60) {
    return cachedJwt;
  }
  const pem = env.APNS_KEY.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const encoder = new TextEncoder();
  const header = base64UrlFromBytes(encoder.encode(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID })));
  const claims = base64UrlFromBytes(encoder.encode(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now })));
  const input = `${header}.${claims}`;
  // WebCrypto returns the raw r||s signature, which is exactly what JWS ES256 expects.
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, encoder.encode(input));
  cachedJwt = `${input}.${base64UrlFromBytes(signature)}`;
  cachedJwtTime = now;
  return cachedJwt;
}

// "salt=abc" from `Encryption: salt=abc` / "dh=xyz" from `Crypto-Key: dh=xyz;p256ecdsa=...`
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

async function appendLog(env, event) {
  console.log("push", JSON.stringify(event));
  if (!env.LOG) {
    return;
  }
  const log = JSON.parse((await env.LOG.get("events")) || "[]");
  log.unshift(event);
  await env.LOG.put("events", JSON.stringify(log.slice(0, MAX_LOG)));
}

async function handlePush(request, env, ctx, environment, deviceToken, accountId) {
  const body = await request.arrayBuffer();
  const encoding = (request.headers.get("content-encoding") || "aes128gcm").toLowerCase();

  const webPush = { a: accountId, e: encoding };
  if (body.byteLength <= MAX_BODY_BYTES) {
    webPush.b = base64FromBytes(body);
  }
  if (encoding === "aesgcm") {
    webPush.s = headerParameter(request.headers.get("encryption"), "salt");
    webPush.k = headerParameter(request.headers.get("crypto-key"), "dh");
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

  const ttl = parseInt(request.headers.get("ttl") || "0", 10);
  const headers = {
    authorization: `bearer ${await providerToken(env)}`,
    "apns-topic": env.APNS_TOPIC,
    "apns-push-type": "alert",
    "apns-priority": request.headers.get("urgency") === "low" ? "5" : "10",
    "content-type": "application/json",
  };
  if (ttl > 0) {
    headers["apns-expiration"] = String(Math.floor(Date.now() / 1000) + ttl);
  }
  const host = environment === "s" ? "api.sandbox.push.apple.com" : "api.push.apple.com";
  const response = await fetch(`https://${host}/3/device/${deviceToken}`, {
    method: "POST",
    headers,
    body: JSON.stringify(notification),
  });
  let reason = null;
  if (response.status !== 200) {
    try {
      reason = (await response.json()).reason || null;
    } catch (e) {
      reason = null;
    }
  }

  ctx.waitUntil(
    appendLog(env, {
      time: new Date().toISOString(),
      env: environment,
      account: accountId,
      bytes: body.byteLength,
      truncated: webPush.b === undefined,
      encoding,
      apns: response.status,
      reason,
    })
  );

  if (response.status === 200) {
    // Web Push senders expect 201 Created.
    return new Response(null, { status: 201 });
  }
  if (response.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered" || reason === "DeviceTokenNotForTopic") {
    // Tell Telegram the subscription is gone so it stops sending.
    return new Response(reason || "gone", { status: 410 });
  }
  return new Response(reason || "apns error", { status: 502 });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);

    const match = url.pathname.match(/^\/push\/([sp])\/([0-9a-fA-F]{64,200})\/(-?\d{1,20})$/);
    if (request.method === "POST" && match) {
      if (!env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID || !env.APNS_TOPIC) {
        return new Response("relay is not configured", { status: 500 });
      }
      return handlePush(request, env, ctx, match[1], match[2].toLowerCase(), match[3]);
    }

    if (request.method === "GET" && url.pathname === "/log") {
      if (!env.LOG_KEY || url.searchParams.get("key") !== env.LOG_KEY) {
        return new Response("forbidden", { status: 403 });
      }
      const log = env.LOG ? (await env.LOG.get("events")) || "[]" : "[]";
      return new Response(log, { headers: { "content-type": "application/json; charset=utf-8" } });
    }

    return new Response("AlkuGram push relay", { status: 200 });
  },
};
