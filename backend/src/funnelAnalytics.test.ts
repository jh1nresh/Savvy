import assert from "node:assert/strict";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import test from "node:test";
import {
  createFunnelAnalyticsHandler,
  FunnelAnalyticsRateLimiter,
  normalizeFunnelEventPayload,
} from "./funnelAnalytics.js";

test("normalizeFunnelEventPayload accepts valid 5-step funnel events and strips PII/secret keys", () => {
  const fixedNow = () => new Date("2026-12-10T12:00:00.000Z");
  const result = normalizeFunnelEventPayload(
    {
      event: "paywall_viewed",
      distinct_id: "acct_0123456789abcdef01234567",
      timestamp: "2026-12-10T11:59:00Z",
      properties: {
        trigger: "saved_place_limit",
        saved_place_count: 15,
        free_limit: 15,
        has_free_trial: true,
        api_key: "phc_should_be_stripped",
        email: "user@example.com",
        place_name: "Secret Cafe",
        bad_email_value: "person@domain.com",
      },
    },
    fixedNow,
  );

  assert.equal(result.ok, true);
  if (!result.ok) return;
  assert.equal(result.value.event, "paywall_viewed");
  assert.equal(result.value.distinct_id, "acct_0123456789abcdef01234567");
  assert.equal(result.value.timestamp, "2026-12-10T11:59:00.000Z");
  assert.deepEqual(result.value.properties, {
    trigger: "saved_place_limit",
    saved_place_count: 15,
    free_limit: 15,
    has_free_trial: true,
  });
});

test("paywall triggers use the four canonical iOS values across key and value casing", () => {
  for (const trigger of ["onboarding_offer", "passport", "saved_place_limit", "daily_ai_limit"]) {
    for (const key of ["trigger", "Trigger", "TRIGGER", "tRiGgEr"]) {
      const result = normalizeFunnelEventPayload({
        event: "paywall_viewed",
        distinct_id: "inst_12345678",
        properties: { [key]: `  ${trigger.toUpperCase()}  ` },
      });
      assert.ok(result.ok);
      assert.deepEqual(result.value.properties, { trigger });
    }
  }
});

test("invalid triggers are discarded before primitive handling without dropping sibling fields", () => {
  for (const value of [0, 42, false, true, null, {}, ["passport"], "", "unknown", "123", "passport2"]) {
    for (const key of ["trigger", "Trigger", "TRIGGER"]) {
      const result = normalizeFunnelEventPayload({
        event: "paywall_dismissed",
        distinct_id: "inst_12345678",
        properties: { [key]: value, saved_place_count: 0, has_free_trial: false },
      });
      assert.ok(result.ok);
      assert.deepEqual(result.value.properties, { saved_place_count: 0, has_free_trial: false });
    }
  }
});

test("only the first valid trigger counts across case aliases", () => {
  const result = normalizeFunnelEventPayload({
    event: "trial_or_purchase_started",
    distinct_id: "inst_12345678",
    properties: { TRIGGER: false, Trigger: "Passport", trigger: "daily_ai_limit" },
  });
  assert.ok(result.ok);
  assert.deepEqual(result.value.properties, { trigger: "passport" });
});

test("normalizeFunnelEventPayload rejects unsupported events and email-like distinct_id", () => {
  const badEvent = normalizeFunnelEventPayload({
    event: "arbitrary_event",
    distinct_id: "inst_12345678",
  });
  assert.equal(badEvent.ok, false);

  const emailDistinctId = normalizeFunnelEventPayload({
    event: "app_first_open",
    distinct_id: "alice@example.com",
  });
  assert.equal(emailDistinctId.ok, false);
});

test("POST /v0/analytics/events logs valid funnel event and returns 202 fail-open", async () => {
  const logged: unknown[] = [];
  const handler = createFunnelAnalyticsHandler({
    logger: (entry) => logged.push(entry),
    now: () => new Date("2026-12-10T12:34:56.000Z"),
  });

  const server = createServer((req, res) => {
    void handler(req, res);
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as AddressInfo).port;

  try {
    const okRes = await fetch(`http://127.0.0.1:${port}/v0/analytics/events`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        event: "first_place_saved",
        distinct_id: "inst_a1b2c3d4e5f6",
        properties: { source: "review_confirm", platform: "ios", TrIgGeR: 12 },
      }),
    });
    assert.equal(okRes.status, 202);
    assert.equal(okRes.headers.get("cache-control"), "no-store");
    const okBody = (await okRes.json()) as { ok: boolean; accepted: boolean };
    assert.deepEqual(okBody, { ok: true, accepted: true });
    assert.equal(logged.length, 1);
    assert.deepEqual(logged[0], {
      kind: "savvy_funnel_event",
      received_at: "2026-12-10T12:34:56.000Z",
      event: "first_place_saved",
      distinct_id: "inst_a1b2c3d4e5f6",
      timestamp: "2026-12-10T12:34:56.000Z",
      properties: { source: "review_confirm", platform: "ios" },
    });

    const badJsonRes = await fetch(`http://127.0.0.1:${port}/v0/analytics/events`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: "{not json",
    });
    assert.equal(badJsonRes.status, 400);

    const oversizedRes = await fetch(`http://127.0.0.1:${port}/v0/analytics/events`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        event: "app_first_open",
        distinct_id: "inst_a1b2c3d4e5f6",
        padding: "x".repeat(9000),
      }),
    });
    assert.equal(oversizedRes.status, 413);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});

test("POST /v0/analytics/events fails open when logger throws or rate limit is hit", async () => {
  const rateLimiter = new FunnelAnalyticsRateLimiter(1, 60_000, () => 1_000);
  const handler = createFunnelAnalyticsHandler({
    logger: () => {
      throw new Error("log sink down");
    },
    rateLimiter,
  });

  const server = createServer((req, res) => {
    void handler(req, res);
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as AddressInfo).port;

  try {
    const first = await fetch(`http://127.0.0.1:${port}/v0/analytics/events`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        event: "purchase_completed",
        distinct_id: "acct_112233445566",
        properties: { product_id: "savvy.pro.annual", is_restore: false },
      }),
    });
    assert.equal(first.status, 202);
    assert.deepEqual(await first.json(), { ok: true, accepted: true });

    const second = await fetch(`http://127.0.0.1:${port}/v0/analytics/events`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        event: "purchase_completed",
        distinct_id: "acct_112233445566",
      }),
    });
    assert.equal(second.status, 202);
    assert.deepEqual(await second.json(), {
      ok: true,
      accepted: false,
      reason: "rate_limited",
    });
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});

test("normalizeFunnelEventPayload accepts session_identified with opaque install_id correlation", () => {
  const result = normalizeFunnelEventPayload({
    event: "session_identified",
    distinct_id: "acct_11223344556677889900aabb",
    properties: {
      install_id: "inst_abcdef1234567890",
      platform: "ios",
    },
  });
  assert.equal(result.ok, true);
  if (result.ok) {
    assert.equal(result.value.event, "session_identified");
    assert.equal(result.value.distinct_id, "acct_11223344556677889900aabb");
    assert.equal(result.value.properties.install_id, "inst_abcdef1234567890");
  }
});

test("normalizeFunnelEventPayload strictly allowlists properties and rejects raw user IDs", () => {
  const rawUserDistinctId = normalizeFunnelEventPayload({
    event: "app_first_open",
    distinct_id: "did:privy:raw-user-123",
  });
  assert.equal(rawUserDistinctId.ok, false);

  const piiPayload = normalizeFunnelEventPayload({
    event: "paywall_viewed",
    distinct_id: "acct_0123456789abcdef01234567",
    properties: {
      trigger: "onboarding_offer",
      platform: "ios",
      install_id: "raw_not_inst_prefix",
      phone_number: "+15550199999",
      first_name: "Alice",
      user_id: "did:privy:raw-user-123",
      custom_pii: "should-drop",
    },
  });
  assert.equal(piiPayload.ok, true);
  if (piiPayload.ok) {
    assert.deepEqual(piiPayload.value.properties, {
      trigger: "onboarding_offer",
      platform: "ios",
    });
  }
});

test("normalizeFunnelEventPayload retains allowlisted onboarding source_app and backlog_tier and drops invalid values", () => {
  const valid = normalizeFunnelEventPayload({
    event: "onboarding_completed",
    distinct_id: "inst_abcdef1234567890",
    properties: {
      platform: "ios",
      source_app: "instagram",
      backlog_tier: "hundredPlus",
    },
  });
  assert.equal(valid.ok, true);
  if (valid.ok) {
    assert.deepEqual(valid.value.properties, {
      platform: "ios",
      source_app: "instagram",
      backlog_tier: "hundredPlus",
    });
  }

  const invalid = normalizeFunnelEventPayload({
    event: "onboarding_completed",
    distinct_id: "inst_abcdef1234567890",
    properties: {
      platform: "ios",
      source_app: "alice@example.com",
      backlog_tier: "123 Secret Cafe Rd",
    },
  });
  assert.equal(invalid.ok, true);
  if (invalid.ok) {
    assert.deepEqual(invalid.value.properties, {
      platform: "ios",
    });
  }
});
