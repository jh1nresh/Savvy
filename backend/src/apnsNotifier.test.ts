import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import test from "node:test";
import {
  APNS_DEFAULT_BUNDLE_ID,
  APNS_PRODUCTION_HOST,
  APNS_SANDBOX_HOST,
  ApnsNotifier,
  buildShareJobReadyNotification,
  DevicePushTokenError,
  DevicePushTokenStore,
  normalizeDevicePushTokenInput,
  normalizeDevicePushTokenValue,
  readApnsConfigFromEnv,
  shareJobReviewDeepLink,
  signApnsJwt,
  type ApnsTransportRequest,
} from "./apnsNotifier.js";

function generateTestApnsKeyPair() {
  return generateKeyPairSync("ec", {
    namedCurve: "prime256v1",
    privateKeyEncoding: { type: "pkcs8", format: "pem" },
    publicKeyEncoding: { type: "spki", format: "pem" },
  });
}

test("readApnsConfigFromEnv returns null when required vars are unset and unescapes PEM newlines", () => {
  assert.equal(readApnsConfigFromEnv({}), null);
  assert.equal(readApnsConfigFromEnv({ APNS_KEY_P8: "k", APNS_KEY_ID: "id" }), null);
  assert.equal(readApnsConfigFromEnv({ APNS_KEY_P8: "k", APNS_TEAM_ID: "team" }), null);
  assert.equal(readApnsConfigFromEnv({ APNS_KEY_ID: "id", APNS_TEAM_ID: "team" }), null);

  const parsed = readApnsConfigFromEnv({
    APNS_KEY_P8: "-----BEGIN PRIVATE KEY-----\\nLINE1\\n-----END PRIVATE KEY-----",
    APNS_KEY_ID: "KEY1234567",
    APNS_TEAM_ID: "TEAM123456",
  });
  assert.ok(parsed);
  assert.equal(parsed.keyP8, "-----BEGIN PRIVATE KEY-----\nLINE1\n-----END PRIVATE KEY-----");
  assert.equal(parsed.keyId, "KEY1234567");
  assert.equal(parsed.teamId, "TEAM123456");
  assert.equal(parsed.bundleId, APNS_DEFAULT_BUNDLE_ID);

  const customBundle = readApnsConfigFromEnv({
    APNS_KEY_P8: "pem",
    APNS_KEY_ID: "KEY1234567",
    APNS_TEAM_ID: "TEAM123456",
    APNS_BUNDLE_ID: "io.savvy.custom",
  });
  assert.equal(customBundle?.bundleId, "io.savvy.custom");
});

test("signApnsJwt produces a valid ES256 IEEE-P1363 JWT verifiable with the public key", () => {
  const { privateKey, publicKey } = generateTestApnsKeyPair();
  const iat = 1_760_000_000;
  const jwt = signApnsJwt(
    { keyP8: privateKey, keyId: "AB12CD34EF", teamId: "TEAM987654" },
    iat,
  );

  const parts = jwt.split(".");
  assert.equal(parts.length, 3);
  const header = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
  const claims = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
  assert.deepEqual(header, { alg: "ES256", kid: "AB12CD34EF" });
  assert.deepEqual(claims, { iss: "TEAM987654", iat });

  const signature = Buffer.from(parts[2], "base64url");
  assert.equal(signature.length, 64, "ES256 JWT signature must be 64-byte raw r||s (IEEE P1363)");
  const verified = verify(
    "sha256",
    Buffer.from(`${parts[0]}.${parts[1]}`, "utf8"),
    { key: publicKey, dsaEncoding: "ieee-p1363" },
    signature,
  );
  assert.equal(verified, true);
});

test("buildShareJobReadyNotification formats explicit-confirmation copy and savvy:// deep link", () => {
  const jobId = "550e8400-e29b-41d4-a716-446655440000";
  const payload = buildShareJobReadyNotification({ jobId, placeCount: 6 });

  assert.equal(payload.deepLink, `savvy://review-job/${jobId}`);
  assert.equal(payload.deepLink, shareJobReviewDeepLink(jobId));
  assert.equal(payload.aps.alert.body, "這篇 6 家店已解析完成，點此確認釘上地圖");
  assert.equal(payload.aps.alert.title, "Savvy");
  assert.equal(payload.aps.sound, "default");
  assert.equal(payload.jobId, jobId);
  assert.equal(payload.placeCount, 6);
  assert.equal(payload.type, "share_async_job_ready");

  const zero = buildShareJobReadyNotification({ jobId, placeCount: 0 });
  assert.equal(zero.placeCount, 0);
  assert.equal(zero.deepLink, `savvy://review-job/${jobId}`);
  assert.doesNotMatch(zero.aps.alert.body, /已幫你.*釘上/);
});

test("ApnsNotifier safely no-ops with structured log when env vars are unset", async () => {
  const logs: Record<string, unknown>[] = [];
  let transportCalled = false;
  const notifier = new ApnsNotifier({
    config: null,
    logger: (event) => logs.push(event),
    transport: async () => {
      transportCalled = true;
      return { statusCode: 200, body: "" };
    },
  });

  assert.equal(notifier.configured, false);
  const fullToken = "a".repeat(64);
  const result = await notifier.send({
    deviceToken: fullToken,
    environment: "production",
    payload: buildShareJobReadyNotification({
      jobId: "550e8400-e29b-41d4-a716-446655440000",
      placeCount: 3,
    }),
  });

  assert.deepEqual(result, { ok: true, status: "noop_unconfigured" });
  assert.equal(transportCalled, false);
  assert.equal(logs.length, 1);
  assert.equal(logs[0].event, "apns_noop_unconfigured");
  assert.equal(logs[0].placeCount, 3);
  assert.equal(JSON.stringify(logs[0]).includes(fullToken), false, "full device token must not be logged");
});

test("ApnsNotifier signs HTTP/2 requests, caches JWT within TTL, routes sandbox vs production, and classifies 410", async () => {
  const { privateKey, publicKey } = generateTestApnsKeyPair();
  const requests: ApnsTransportRequest[] = [];
  const logs: Record<string, unknown>[] = [];
  let nowMs = 1_760_000_000_000;
  let nextStatus = 200;
  let nextBody = "";

  const notifier = new ApnsNotifier({
    config: {
      keyP8: privateKey,
      keyId: "KEY1234567",
      teamId: "TEAM123456",
      bundleId: "com.wanderly.app",
    },
    now: () => nowMs,
    logger: (event) => logs.push(event),
    transport: async (req) => {
      requests.push(req);
      return { statusCode: nextStatus, apnsId: "apns-uuid-1", body: nextBody };
    },
  });

  assert.equal(notifier.configured, true);
  const token = "0123456789abcdef".repeat(4);
  const payload = buildShareJobReadyNotification({
    jobId: "550e8400-e29b-41d4-a716-446655440000",
    placeCount: 2,
  });

  const sent = await notifier.send({ deviceToken: token, environment: "production", payload });
  assert.equal(sent.ok, true);
  assert.equal(sent.status, "sent");
  assert.equal(sent.statusCode, 200);
  assert.equal(requests[0].host, APNS_PRODUCTION_HOST);
  assert.equal(requests[0].path, `/3/device/${token}`);
  assert.equal(requests[0].headers["apns-topic"], "com.wanderly.app");
  assert.equal(requests[0].headers["apns-push-type"], "alert");
  assert.equal(requests[0].headers["apns-priority"], "10");

  // Verify signed bearer JWT
  const auth1 = requests[0].headers.authorization;
  assert.ok(auth1.startsWith("bearer "));
  const jwt1 = auth1.slice("bearer ".length);
  const [h1, c1, s1] = jwt1.split(".");
  assert.equal(
    verify("sha256", Buffer.from(`${h1}.${c1}`), { key: publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(s1, "base64url")),
    true,
  );

  // Within 45 min TTL: reuses cached JWT and routes sandbox host
  nowMs += 10 * 60 * 1_000;
  await notifier.send({ deviceToken: token, environment: "sandbox", payload });
  assert.equal(requests[1].host, APNS_SANDBOX_HOST);
  assert.equal(requests[1].headers.authorization, auth1, "JWT should be cached within 45-minute window");

  // After 45 min TTL: rotates JWT
  nowMs += 40 * 60 * 1_000;
  nextStatus = 410;
  nextBody = JSON.stringify({ reason: "Unregistered" });
  const invalid = await notifier.send({ deviceToken: token, environment: "production", payload });
  assert.equal(invalid.ok, false);
  assert.equal(invalid.status, "invalid_token");
  assert.equal(invalid.reason, "Unregistered");
  assert.notEqual(requests[2].headers.authorization, auth1, "JWT must rotate after TTL");

  // Transport exception returns failed without throwing
  const failing = new ApnsNotifier({
    config: {
      keyP8: privateKey,
      keyId: "KEY1234567",
      teamId: "TEAM123456",
      bundleId: "com.wanderly.app",
    },
    logger: () => {},
    transport: async () => {
      throw new Error("ECONNRESET");
    },
  });
  const errResult = await failing.send({ deviceToken: token, environment: "production", payload });
  assert.equal(errResult.ok, false);
  assert.equal(errResult.status, "failed");
  assert.equal(errResult.reason, "ECONNRESET");
});

test("device push token normalizer and store validate hex tokens and enforce owner scoping", async () => {
  const token = "ABCDEF01".repeat(8);
  assert.deepEqual(
    normalizeDevicePushTokenInput({ device_token: `<${token.slice(0, 32)} ${token.slice(32)}>` }),
    { deviceToken: token.toLowerCase(), platform: "ios", environment: "production" },
  );
  assert.deepEqual(
    normalizeDevicePushTokenInput({ deviceToken: token, platform: "ios", environment: "sandbox" }),
    { deviceToken: token.toLowerCase(), platform: "ios", environment: "sandbox" },
  );

  assert.throws(() => normalizeDevicePushTokenValue("not-hex!"), DevicePushTokenError);
  assert.throws(() => normalizeDevicePushTokenValue("abcd"), DevicePushTokenError);
  assert.throws(() => normalizeDevicePushTokenInput({ device_token: token, platform: "android" }), DevicePushTokenError);
  assert.throws(() => normalizeDevicePushTokenInput({ device_token: token, environment: "staging" }), DevicePushTokenError);
  assert.throws(() => normalizeDevicePushTokenInput({ device_token: token, extra: 1 }), DevicePushTokenError);

  const calls: Array<{ sql: string; values?: unknown[] }> = [];
  const store = new DevicePushTokenStore({
    async query(sql, values) {
      calls.push({ sql, values });
      if (sql.includes("insert into device_push_tokens")) {
        return {
          rows: [{
            user_id: values?.[0],
            device_token: values?.[1],
            platform: values?.[2],
            environment: values?.[3],
            updated_at: new Date("2026-08-20T00:00:00Z"),
          }],
        };
      }
      if (sql.includes("delete from device_push_tokens")) {
        return { rows: [{ device_token: values?.[1] }], rowCount: 1 };
      }
      return { rows: [] };
    },
  });

  const saved = await store.upsert("did:privy:alice", {
    deviceToken: token.toLowerCase(),
    platform: "ios",
    environment: "sandbox",
  });
  assert.equal(saved.userId, "did:privy:alice");
  assert.equal(saved.environment, "sandbox");
  assert.match(calls[0].sql, /on conflict \(user_id, device_token\) do update/);

  const removed = await store.remove("did:privy:alice", token);
  assert.equal(removed, true);
  assert.match(calls[1].sql, /where user_id = \$1 and device_token = \$2/);
});

test("overlord hardening rejects odd-length, oversized whitespace-padded, and control-char device push tokens", () => {
  const hostileTokens: unknown[] = [
    "a".repeat(33),
    "a".repeat(258),
    " ".repeat(20_000) + "a".repeat(64),
    `${"a".repeat(32)}\u0000${"b".repeat(32)}`,
    `${"a".repeat(32)}\r\n${"b".repeat(32)}`,
    "../3/device/escape",
  ];
  for (const token of hostileTokens) {
    assert.throws(
      () => normalizeDevicePushTokenValue(token),
      (err: unknown) => err instanceof DevicePushTokenError && err.status === 400,
      `Must reject hostile push token: ${String(token).slice(0, 40)}`,
    );
  }
});
