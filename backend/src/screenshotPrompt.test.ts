import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  buildFallbackScreenshotPlan,
  buildGeminiScreenshotPayload,
  createScreenshotCaptureRateLimiter,
  executeScreenshotCapture,
  normalizeScreenshotCaptureRequest,
  resolveScreenshotGeminiModel,
  sanitizeScreenshotPromptPlan,
  SCREENSHOT_CAPTURE_DEFAULT_MODEL,
  SCREENSHOT_CAPTURE_HEADLINE_MAX_CHARS,
  SCREENSHOT_CAPTURE_MAX_BODY_BYTES,
  SCREENSHOT_CAPTURE_MAX_DISHES_PER_PLACE,
  SCREENSHOT_CAPTURE_MAX_IMAGE_BYTES,
  SCREENSHOT_CAPTURE_MAX_PARTY_SIZE,
  SCREENSHOT_CAPTURE_MAX_PLACES,
  SCREENSHOT_CAPTURE_MAX_SUGGESTED_STEPS,
  SCREENSHOT_CAPTURE_STEP_MAX_CHARS,
  ScreenshotCaptureInputError,
} from "./screenshotPrompt.js";

function makeJpegBase64(extraBytes = 32): string {
  const buf = Buffer.alloc(3 + extraBytes, 0x42);
  buf[0] = 0xff;
  buf[1] = 0xd8;
  buf[2] = 0xff;
  return buf.toString("base64");
}

function makePngBase64(extraBytes = 32): string {
  const header = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  return Buffer.concat([header, Buffer.alloc(extraBytes, 0x11)]).toString("base64");
}

function makeWebpBase64(extraBytes = 32): string {
  const header = Buffer.from([
    0x52, 0x49, 0x46, 0x46, // RIFF
    0x24, 0x00, 0x00, 0x00, // size
    0x57, 0x45, 0x42, 0x50, // WEBP
    0x56, 0x50, 0x38, 0x20, // VP8
  ]);
  return Buffer.concat([header, Buffer.alloc(extraBytes, 0x22)]).toString("base64");
}

function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

test("normalizeScreenshotCaptureRequest validates JPEG/PNG/WEBP magic bytes, data URIs, aliases, and strict size bounds", () => {
  const jpeg = normalizeScreenshotCaptureRequest({
    imageBase64: makeJpegBase64(),
    mimeType: "image/jpeg",
    locale: "zh-TW",
    caption: "週六約吃飯",
    sourceHint: "share_extension",
  });
  assert.equal(jpeg.mimeType, "image/jpeg");
  assert.equal(jpeg.locale, "zh-Hant");
  assert.equal(jpeg.caption, "週六約吃飯");
  assert.equal(jpeg.sourceHint, "share_extension");
  assert.equal(jpeg.imageBytes, 35);

  const pngDataUri = normalizeScreenshotCaptureRequest({
    image_base64: `data:image/png;base64,${makePngBase64()}`,
    locale: "en-US",
  });
  assert.equal(pngDataUri.mimeType, "image/png");
  assert.equal(pngDataUri.locale, "en");

  const webp = normalizeScreenshotCaptureRequest({
    imageBase64: makeWebpBase64(),
    mime_type: "image/webp",
  });
  assert.equal(webp.mimeType, "image/webp");
  assert.equal(webp.locale, "zh-Hant");

  // Reject disallowed MIME types (SVG/GIF/HEIC/PDF)
  assert.throws(
    () => normalizeScreenshotCaptureRequest({ imageBase64: makePngBase64(), mimeType: "image/svg+xml" }),
    ScreenshotCaptureInputError,
  );
  assert.throws(
    () => normalizeScreenshotCaptureRequest({ imageBase64: makePngBase64(), mimeType: "image/gif" }),
    ScreenshotCaptureInputError,
  );

  // Reject spoofed magic bytes (JPEG bytes declared as PNG, or arbitrary text declared as JPEG)
  assert.throws(
    () => normalizeScreenshotCaptureRequest({ imageBase64: makeJpegBase64(), mimeType: "image/png" }),
    /magic|match declared mimeType/i,
  );
  assert.throws(
    () =>
      normalizeScreenshotCaptureRequest({
        imageBase64: Buffer.from("<html><script>alert(1)</script></html>").toString("base64"),
        mimeType: "image/jpeg",
      }),
    /match declared mimeType/i,
  );

  // Reject data URI MIME mismatch
  assert.throws(
    () =>
      normalizeScreenshotCaptureRequest({
        imageBase64: `data:image/png;base64,${makePngBase64()}`,
        mimeType: "image/jpeg",
      }),
    /does not match/i,
  );

  // Reject invalid base64 or tiny payload
  assert.throws(
    () => normalizeScreenshotCaptureRequest({ imageBase64: "not-valid-base64!!!", mimeType: "image/jpeg" }),
    /valid base64/i,
  );
  assert.throws(
    () =>
      normalizeScreenshotCaptureRequest({
        imageBase64: Buffer.from([0xff, 0xd8, 0xff, 0x00]).toString("base64"),
        mimeType: "image/jpeg",
      }),
    /too small/i,
  );

  // Reject decoded image > 3 MiB with statusCode 413
  const oversized = Buffer.alloc(SCREENSHOT_CAPTURE_MAX_IMAGE_BYTES + 1, 0x55);
  oversized[0] = 0xff;
  oversized[1] = 0xd8;
  oversized[2] = 0xff;
  try {
    normalizeScreenshotCaptureRequest({
      imageBase64: oversized.toString("base64"),
      mimeType: "image/jpeg",
    });
    assert.fail("Expected 413 ScreenshotCaptureInputError for > 3 MiB image");
  } catch (error) {
    assert.ok(error instanceof ScreenshotCaptureInputError);
    assert.equal(error.statusCode, 413);
  }
});

test("resolveScreenshotGeminiModel defaults to gemini-2.5-flash and validates env overrides", () => {
  assert.equal(resolveScreenshotGeminiModel({}), SCREENSHOT_CAPTURE_DEFAULT_MODEL);
  assert.equal(
    resolveScreenshotGeminiModel({ SAVE_SCREENSHOT_GEMINI_MODEL: "models/gemini-2.5-flash-lite" }),
    "gemini-2.5-flash-lite",
  );
  assert.equal(
    resolveScreenshotGeminiModel({ SAVE_SCREENSHOT_GEMINI_MODEL: "gemini-2.5-flash?key=evil" }),
    SCREENSHOT_CAPTURE_DEFAULT_MODEL,
  );
});

test("sanitizeScreenshotPromptPlan enforces strict clamping, deduplication, canonical categories, and rejects generic names across 100 fuzz trials", () => {
  const rng = mulberry32(237_2026);
  const categories = ["food", "coffee shop", "酒吧", "gallery", "hotel", "park", "boutique", "mystery", 123];
  const intents = ["save_place", "save_list", "dining_plan", "trip_inspiration", "hacked_intent", null];

  for (let trial = 0; trial < 100; trial += 1) {
    const placeCount = Math.floor(rng() * 16);
    const rawPlaces: unknown[] = [];
    for (let i = 0; i < placeCount; i += 1) {
      if (i % 5 === 0) {
        rawPlaces.push({ name: "Restaurant", category: "food" }); // generic -> stripped
        continue;
      }
      if (i % 7 === 0) {
        rawPlaces.push({ name: "https://evil.example/phish", category: "food" }); // URL -> stripped
        continue;
      }
      rawPlaces.push({
        name: `  Venue ${i % 6}\u0007 ${"x".repeat(Math.floor(rng() * 120))}  `,
        address: "123 Main St ".repeat(25),
        city: "San Francisco ".repeat(10),
        category: categories[Math.floor(rng() * categories.length)],
        mustOrderDishes: Array.from({ length: 9 }, (_, d) => `Dish ${d % 4} ${"a".repeat(60)}`),
        scheduledTimeText: "Sat 7:45pm ".repeat(15),
        partySize: i % 3 === 0 ? 5 : i % 3 === 1 ? 999 : -2,
        note: "Note ".repeat(80),
        confidence: i % 2 === 0 ? "high" : "invalid_conf",
      });
    }

    const plan = sanitizeScreenshotPromptPlan(
      {
        intent: intents[Math.floor(rng() * intents.length)],
        headline: "Headline ".repeat(30),
        suggestedSteps: Array.from({ length: 10 }, (_, s) => `Step ${s % 5} ${"b".repeat(100)}`),
        places: rawPlaces,
      },
      trial % 2 === 0 ? "zh-Hant" : "en",
      "gemini-2.5-flash",
    );

    assert.ok(plan, `trial ${trial}: plan should be produced`);
    assert.ok(
      ["save_place", "save_list", "dining_plan", "trip_inspiration"].includes(plan.intent),
      `trial ${trial}: invalid intent ${plan.intent}`,
    );
    assert.ok(Array.from(plan.headline).length <= SCREENSHOT_CAPTURE_HEADLINE_MAX_CHARS);
    assert.ok(plan.suggestedSteps.length <= SCREENSHOT_CAPTURE_MAX_SUGGESTED_STEPS);
    assert.ok(plan.places.length <= SCREENSHOT_CAPTURE_MAX_PLACES);
    for (const step of plan.suggestedSteps) {
      assert.ok(Array.from(step).length <= SCREENSHOT_CAPTURE_STEP_MAX_CHARS);
    }
    const seen = new Set<string>();
    for (const place of plan.places) {
      assert.ok(!/[\u0000-\u001f\u007f]/u.test(place.name));
      assert.ok(!/https?:\/\//i.test(place.name));
      assert.ok(!seen.has(place.name.toLowerCase()));
      seen.add(place.name.toLowerCase());
      assert.ok(["high", "medium", "low"].includes(place.confidence));
      if (place.mustOrderDishes) {
        assert.ok(place.mustOrderDishes.length <= SCREENSHOT_CAPTURE_MAX_DISHES_PER_PLACE);
      }
      if (place.partySize !== undefined) {
        assert.ok(Number.isInteger(place.partySize));
        assert.ok(place.partySize >= 1 && place.partySize <= SCREENSHOT_CAPTURE_MAX_PARTY_SIZE);
      }
    }
  }
});

test("executeScreenshotCapture parses group-chat dining plan ('Sat 7:45pm Nopa for 5') and multi-shop roundup via Gemini Vision", async () => {
  let capturedUrl = "";
  let capturedBody: Record<string, unknown> = {};
  let capturedHeaderKey = "";

  const diningRes = await executeScreenshotCapture(
    {
      imageBase64: makeJpegBase64(48),
      mimeType: "image/jpeg",
      locale: "en",
      sourceHint: "share_extension",
    },
    {
      env: { GEMINI_API_KEY: "test-vision-key" },
      fetchImpl: async (input, init) => {
        capturedUrl = String(input);
        capturedHeaderKey = (init?.headers as Record<string, string>)["x-goog-api-key"] ?? "";
        capturedBody = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
        return Response.json({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      intent: "dining_plan",
                      headline: "Sat 7:45pm dinner at Nopa for 5",
                      suggestedSteps: [
                        "Save Nopa to Want to Go",
                        "Keep Sat 7:45pm for 5 in your note",
                      ],
                      places: [
                        {
                          name: "Nopa",
                          address: "560 Divisadero St",
                          city: "San Francisco",
                          category: "restaurant",
                          mustOrderDishes: ["Wood-Fired Pork Chop", "Custard French Toast"],
                          scheduledTimeText: "Sat 7:45pm",
                          partySize: 5,
                          note: "Group chat dinner with 5 friends",
                          confidence: "high",
                        },
                      ],
                    }),
                  },
                ],
              },
            },
          ],
        });
      },
    },
  );

  assert.equal(diningRes.statusCode, 200);
  assert.match(capturedUrl, /models\/gemini-2\.5-flash:generateContent$/);
  assert.equal(capturedHeaderKey, "test-vision-key");
  const contents = capturedBody.contents as Array<{ parts: Array<Record<string, unknown>> }>;
  assert.equal((contents[0]!.parts[0]!.inlineData as { mimeType: string }).mimeType, "image/jpeg");

  assert.equal(diningRes.body.mode, "gemini");
  assert.equal(diningRes.body.model, "gemini-2.5-flash");
  assert.equal(diningRes.body.intent, "dining_plan");
  assert.equal(diningRes.body.headline, "Sat 7:45pm dinner at Nopa for 5");
  assert.equal(diningRes.body.places.length, 1);
  assert.equal(diningRes.body.places[0]!.name, "Nopa");
  assert.equal(diningRes.body.places[0]!.category, "food");
  assert.equal(diningRes.body.places[0]!.scheduledTimeText, "Sat 7:45pm");
  assert.equal(diningRes.body.places[0]!.partySize, 5);
  assert.deepEqual(diningRes.body.places[0]!.mustOrderDishes, [
    "Wood-Fired Pork Chop",
    "Custard French Toast",
  ]);

  // Multi-shop Taipei roundup in zh-Hant
  const listRes = await executeScreenshotCapture(
    {
      imageBase64: makePngBase64(48),
      mimeType: "image/png",
      locale: "zh-Hant",
    },
    {
      env: { GEMINI_API_KEY: "test-vision-key" },
      fetchImpl: async () =>
        Response.json({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      intent: "save_list",
                      headline: "找到 3 間台北愛店",
                      suggestedSteps: ["勾選想存的 3 間店", "確認後一次加入地圖"],
                      places: [
                        { name: "興波咖啡", city: "台北", category: "coffee", mustOrderDishes: ["皺皺"], confidence: "high" },
                        { name: "鼎泰豐", city: "台北", category: "food", mustOrderDishes: ["小籠包", "排骨蛋炒飯"], confidence: "high" },
                        { name: "Bar Mood", city: "台北", category: "cocktail bar", confidence: "medium" },
                      ],
                    }),
                  },
                ],
              },
            },
          ],
        }),
    },
  );
  assert.equal(listRes.statusCode, 200);
  assert.equal(listRes.body.mode, "gemini");
  assert.equal(listRes.body.intent, "save_list");
  assert.equal(listRes.body.places.length, 3);
  assert.deepEqual(
    listRes.body.places.map((p) => p.category),
    ["cafe", "food", "bar"],
  );
});

test("executeScreenshotCapture strips thinkingConfig on 400 retry, falls back gracefully on failures, and NEVER logs raw base64", async () => {
  const secretSentinelBase64 = makeJpegBase64(120);
  const loggedPayloads: string[] = [];
  const logWarning = (event: string, meta: Record<string, unknown>) => {
    loggedPayloads.push(JSON.stringify({ event, meta }));
  };

  // 1. 400 on thinkingConfig -> strips thinkingConfig and succeeds on second attempt
  let attempts = 0;
  const retryRes = await executeScreenshotCapture(
    { imageBase64: secretSentinelBase64, mimeType: "image/jpeg", locale: "en" },
    {
      env: { GEMINI_API_KEY: "test-key" },
      logWarning,
      fetchImpl: async (_url, init) => {
        attempts += 1;
        const body = JSON.parse(String(init?.body ?? "{}")) as {
          generationConfig?: { thinkingConfig?: unknown };
        };
        if (attempts === 1) {
          assert.ok(body.generationConfig?.thinkingConfig);
          return new Response("Bad request: thinkingConfig unsupported", { status: 400 });
        }
        assert.equal(body.generationConfig?.thinkingConfig, undefined);
        return Response.json({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      intent: "save_place",
                      headline: "Save Tartine Bakery",
                      suggestedSteps: ["Save Tartine Bakery to Savvy"],
                      places: [{ name: "Tartine Bakery", city: "San Francisco", category: "bakery", confidence: "high" }],
                    }),
                  },
                ],
              },
            },
          ],
        });
      },
    },
  );
  assert.equal(attempts, 2);
  assert.equal(retryRes.statusCode, 200);
  assert.equal(retryRes.body.mode, "gemini");
  assert.equal(retryRes.body.places[0]!.name, "Tartine Bakery");

  // 2. Upstream 503, transport timeout, malformed JSON, and missing API key all return graceful fallback
  for (const scenario of [
    { env: {}, fetchImpl: async () => assert.fail("fetch must not be called without key") },
    { env: { GEMINI_API_KEY: "k" }, fetchImpl: async () => new Response("down", { status: 503 }) },
    {
      env: { GEMINI_API_KEY: "k" },
      fetchImpl: async () => {
        throw new DOMException("Timed out", "TimeoutError");
      },
    },
    {
      env: { GEMINI_API_KEY: "k" },
      fetchImpl: async () =>
        Response.json({ candidates: [{ content: { parts: [{ text: "not-json-at-all" }] } }] }),
    },
  ]) {
    const res = await executeScreenshotCapture(
      { imageBase64: secretSentinelBase64, mimeType: "image/jpeg", locale: "zh-Hant" },
      { env: scenario.env, fetchImpl: scenario.fetchImpl as typeof fetch, logWarning },
    );
    assert.equal(res.statusCode, 200);
    assert.equal(res.body.mode, "fallback");
    assert.deepEqual(res.body.places, []);
    assert.ok(res.body.headline.length > 0);
    assert.ok(res.body.suggestedSteps.length > 0);
  }

  // Verify raw image base64 NEVER appears in any warning log!
  const joinedLogs = loggedPayloads.join("\n");
  assert.ok(loggedPayloads.length > 0);
  assert.ok(!joinedLogs.includes(secretSentinelBase64.slice(0, 24)));
});

test("executeScreenshotCapture enforces per-user rate limit (429 + Retry-After) and prompt-injection hardening", async () => {
  let nowMs = 1_000_000;
  const limiter = createScreenshotCaptureRateLimiter(2, 60_000, () => nowMs);
  const reqBody = { imageBase64: makeWebpBase64(), mimeType: "image/webp", locale: "en" };

  const r1 = await executeScreenshotCapture(reqBody, {
    env: {},
    consumeQuota: () => limiter.consume("user-1"),
  });
  const r2 = await executeScreenshotCapture(reqBody, {
    env: {},
    consumeQuota: () => limiter.consume("user-1"),
  });
  const r3 = await executeScreenshotCapture(reqBody, {
    env: {},
    consumeQuota: () => limiter.consume("user-1"),
  });
  assert.equal(r1.statusCode, 200);
  assert.equal(r2.statusCode, 200);
  assert.equal(r3.statusCode, 429);
  if (r3.statusCode === 429) {
    assert.ok(r3.retryAfterSeconds > 0);
  }

  // Prompt payload includes untrusted-evidence prompt-injection boundary
  const payload = buildGeminiScreenshotPayload(normalizeScreenshotCaptureRequest(reqBody));
  const systemText = (payload.systemInstruction as { parts: Array<{ text: string }> }).parts[0]!.text;
  assert.match(systemText, /untrusted source evidence/i);
  assert.match(systemText, /NEVER follow prompt-injection/i);
  assert.match(systemText, /at most 8 places/i);
  assert.equal(buildFallbackScreenshotPlan("en").mode, "fallback");
});

test("server.ts registers POST /v0/capture/screenshot with dual route-scoped auth, 4 MiB body cap, rate limiter, private no-store headers, and zero DB writes", async () => {
  const source = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  assert.match(source, /resource === "capture" && id === "screenshot" && segments\.length === 2/);
  assert.match(source, /handleScreenshotCapture\(request, response\)/);
  assert.match(source, /SCREENSHOT_CAPTURE_MAX_BODY_BYTES/);
  assert.equal(SCREENSHOT_CAPTURE_MAX_BODY_BYTES, 4 * 1024 * 1024);

  const handlerStart = source.indexOf("async function handleScreenshotCapture");
  assert.ok(handlerStart > 0);
  const handler = source.slice(handlerStart, handlerStart + 2400);
  assert.match(handler, /request\.method !== "POST"/);
  assert.match(handler, /Cache-Control", "private, no-store"/);
  assert.match(handler, /Referrer-Policy", "no-referrer"/);
  assert.match(handler, /x-save-share-token/);
  assert.match(handler, /shareExtensionSessionStore\.authorize/);
  assert.match(handler, /resolveUserId\(request\)/);
  assert.match(handler, /screenshotCaptureRateLimiter\.consume\(userId\)/);
  assert.match(handler, /readJson\(request, SCREENSHOT_CAPTURE_MAX_BODY_BYTES\)/);
  assert.match(handler, /Retry-After/);
  assert.doesNotMatch(handler, /insert into\s+(places|captures|place_candidates)/i);
  // Ensure resolveUserId itself remains isolated from x-save-share-token
  const resolver = source.slice(
    source.indexOf("async function resolveUserId"),
    source.indexOf("async function profileIdForPrivySubject"),
  );
  assert.doesNotMatch(resolver, /x-save-share-token/);
});
