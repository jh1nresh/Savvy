import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  ASSISTANT_ANSWER_MAX_CHARS,
  ASSISTANT_GEMINI_TIMEOUT_MS,
  ASSISTANT_HISTORY_TURN_MAX_CHARS,
  ASSISTANT_MAX_GROUNDING_PLACES,
  ASSISTANT_MAX_HISTORY_TURNS,
  ASSISTANT_MAX_MATCHED_PLACE_IDS,
  ASSISTANT_MAX_PLACES,
  ASSISTANT_OPENING_HOURS_MAX_CHARS,
  ASSISTANT_QUERY_MAX_CHARS,
  buildFallbackAssistantResponse,
  buildGeminiAssistantPayload,
  createAssistantQueryRateLimiter,
  executeAssistantQuery,
  extractDetectedUrl,
  extractGroundingPlacesFromGeminiResponse,
  isMainlandChinaAssistantQuery,
  normalizeAssistantQueryRequest,
  resolveAssistantGeminiModel,
  resolveAssistantGeminiModels,
  resolveAssistantGroundingConfig,
  sanitizeAssistantModelOutput,
  type AssistantPlaceInput,
  type AssistantQueryRequest,
} from "./assistantQuery.js";

function mulberry32(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state |= 0;
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

test("property: sanitizeAssistantModelOutput NEVER leaks hallucinated IDs or exceeds bounds across 100 seeded trials", () => {
  const rng = mulberry32(20261203);
  const cities = ["上海", "台北", "東京", "Shanghai", "Taipei"];
  const categories = ["food", "cafe", "bar", "attraction"];

  for (let trial = 0; trial < 100; trial += 1) {
    const placeCount = Math.floor(rng() * 40);
    const places: AssistantPlaceInput[] = [];
    for (let i = 0; i < placeCount; i += 1) {
      places.push({
        id: `place-${trial}-${i}`,
        name: `Venue ${i} ${cities[i % cities.length]}`,
        address: `No. ${i + 1} Main St`,
        city: cities[i % cities.length],
        category: categories[i % categories.length],
        status: rng() > 0.5 ? "visited" : "want_to_go",
        note: rng() > 0.4 ? "不辣適合長輩" : undefined,
      });
    }
    const validIds = new Set(places.map((p) => p.id));
    const request: AssistantQueryRequest = {
      query: trial % 3 === 0 ? "Give me a taxi card for Shanghai" : "帶長輩吃不辣的店",
      locale: trial % 2 === 0 ? "zh-Hant" : "en",
      city: cities[trial % cities.length],
      places,
    };

    // Mix valid IDs, duplicate IDs, hallucinated IDs, and non-string values.
    const rawMatched: unknown[] = [];
    const candidateCount = Math.floor(rng() * 30);
    for (let j = 0; j < candidateCount; j += 1) {
      const roll = rng();
      if (roll < 0.35 && places.length > 0) {
        rawMatched.push(places[Math.floor(rng() * places.length)]!.id);
      } else if (roll < 0.85) {
        rawMatched.push(`hallucinated-venue-${trial}-${j}`);
      } else {
        rawMatched.push(j);
      }
    }

    const useValidTaxi = rng() < 0.4 && places.length > 0;
    const rawTaxi = rng() < 0.75
      ? {
          placeId: useValidTaxi
            ? places[Math.floor(rng() * places.length)]!.id
            : `hallucinated-taxi-${trial}`,
          localName: rng() < 0.5 ? "本地店名" : "",
          localAddress: rng() < 0.5 ? "上海市静安区南京西路100号" : "",
        }
      : null;

    const rawAnswer = "推薦 ".repeat(Math.floor(rng() * 300) + 1) + "\u0007";
    const result = sanitizeAssistantModelOutput(
      { answer: rawAnswer, matchedPlaceIds: rawMatched, taxiCard: rawTaxi },
      request,
      "gemini-2.5-flash",
    );

    assert.ok(result, `trial ${trial}: expected sanitized output`);
    assert.ok(
      Array.from(result.answer).length <= ASSISTANT_ANSWER_MAX_CHARS,
      `trial ${trial}: answer exceeded ${ASSISTANT_ANSWER_MAX_CHARS} chars`,
    );
    assert.ok(
      !/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/u.test(result.answer),
      `trial ${trial}: control chars leaked`,
    );
    assert.ok(
      result.matchedPlaceIds.length <= ASSISTANT_MAX_MATCHED_PLACE_IDS,
      `trial ${trial}: matchedPlaceIds exceeded cap`,
    );
    assert.equal(
      new Set(result.matchedPlaceIds).size,
      result.matchedPlaceIds.length,
      `trial ${trial}: duplicate matchedPlaceIds`,
    );
    for (const id of result.matchedPlaceIds) {
      assert.ok(validIds.has(id), `trial ${trial}: hallucinated ID ${id} leaked`);
    }
    if (result.taxiCard !== null) {
      assert.ok(
        validIds.has(result.taxiCard.placeId),
        `trial ${trial}: hallucinated taxiCard.placeId leaked`,
      );
      assert.ok(result.matchedPlaceIds.includes(result.taxiCard.placeId));
      assert.ok(result.taxiCard.localName.length > 0);
      assert.ok(result.taxiCard.localAddress.length > 0);
    }
  }
});

test("normalizeAssistantQueryRequest enforces strict payload bounds and normalizes Swift status enums", () => {
  assert.throws(() => normalizeAssistantQueryRequest(null), /JSON object/);
  assert.throws(() => normalizeAssistantQueryRequest({ query: "   ", places: [] }), /between 1 and 800/);
  assert.throws(
    () => normalizeAssistantQueryRequest({ query: "a".repeat(ASSISTANT_QUERY_MAX_CHARS + 1), places: [] }),
    /between 1 and 800/,
  );
  assert.throws(() => normalizeAssistantQueryRequest({ query: "hi", locale: "fr", places: [] }), /locale/);
  assert.throws(
    () =>
      normalizeAssistantQueryRequest({
        query: "hi",
        places: Array.from({ length: ASSISTANT_MAX_PLACES + 1 }, (_, i) => ({ id: `p${i}`, name: `P${i}` })),
      }),
    /cannot exceed 200/,
  );

  const normalized = normalizeAssistantQueryRequest({
    query: "帶長輩去靜安寺",
    locale: "zh-Hant",
    city: "上海",
    places: [
      { id: "p1", name: "蘭心餐廳", status: "wantToGo", note: "濃油赤醬不辣" },
      { id: "p1", name: "Duplicate ignored", status: "visited" },
      { id: "p2", name: "大壺春", status: "visited" },
    ],
  });
  assert.equal(normalized.places.length, 2);
  assert.equal(normalized.places[0]?.status, "want_to_go");
  assert.equal(normalized.places[1]?.status, "visited");
});

test("resolveAssistantGeminiModel prioritizes Gemini 4 Hydrogen defaults, strips models/ prefix, and falls back to gemini-2.5-flash", () => {
  assert.equal(resolveAssistantGeminiModel({ SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash" }), "gemini-3.5-flash");
  assert.equal(resolveAssistantGeminiModel({}), "gemini-4-hydrogen");
  assert.equal(resolveAssistantGeminiModel({ SAVE_GEMINI_PROXY_MODELS: " , " }), "gemini-4-hydrogen");
  assert.deepEqual(resolveAssistantGeminiModels({}), [
    "gemini-4-hydrogen",
    "gemini-3.5-flash",
    "gemini-2.5-flash",
  ]);
  assert.deepEqual(
    resolveAssistantGeminiModels({ SAVE_GEMINI_PROXY_MODELS: "gemini-1.5-flash,models/gemini-3.5-flash,gemini-3.5-flash" }),
    ["gemini-3.5-flash", "gemini-4-hydrogen", "gemini-2.5-flash"],
  );
  assert.deepEqual(
    resolveAssistantGeminiModels({ SAVE_GEMINI_PROXY_MODELS: "models/gemini-3-pro-preview" }),
    ["gemini-3-pro-preview", "gemini-4-hydrogen", "gemini-3.5-flash", "gemini-2.5-flash"],
  );
  assert.deepEqual(
    resolveAssistantGeminiModels({ SAVE_GEMINI_PROXY_MODELS: "gemini-1.5-pro,gemini-1.5-flash-8b" }),
    ["gemini-4-hydrogen", "gemini-3.5-flash", "gemini-2.5-flash"],
  );
  assert.deepEqual(
    resolveAssistantGeminiModels({ SAVE_GEMINI_PROXY_MODELS: "m1,m2,m3,m4,m5" }),
    ["m1", "m2", "m3", "gemini-2.5-flash"],
  );

  // Hydrogen must receive thinkingLevel:"low" instead of thinkingBudget:0 (which returns HTTP 400).
  const hydrogenPayload = buildGeminiAssistantPayload(
    { query: "台北咖啡", locale: "zh-Hant", city: "台北", places: [] },
    { enableGoogleMaps: false },
    { disableThinking: true, model: "gemini-4-hydrogen" },
  );
  assert.deepEqual(
    (hydrogenPayload.generationConfig as Record<string, unknown>).thinkingConfig,
    { thinkingLevel: "low" },
  );
  const flash25Payload = buildGeminiAssistantPayload(
    { query: "台北咖啡", locale: "zh-Hant", city: "台北", places: [] },
    { enableGoogleMaps: false },
    { disableThinking: true, model: "gemini-2.5-flash" },
  );
  assert.deepEqual(
    (flash25Payload.generationConfig as Record<string, unknown>).thinkingConfig,
    { thinkingBudget: 0 },
  );
});

test("executeAssistantQuery uses Gemini response, strips hallucinated IDs, and returns grounded taxiCard + detectedUrl", async () => {
  const telemetry: Array<{ model: string; outcome: string }> = [];
  const fetchImpl: typeof fetch = async (input) => {
    assert.match(String(input), /models\/gemini-3\.5-flash:generateContent\?key=test-key/);
    return new Response(
      JSON.stringify({
        candidates: [
          {
            content: {
              parts: [
                {
                  text: JSON.stringify({
                    answer: "帶長輩推薦蘭心餐廳（本幫菜不辣），已準備好司機地址卡。",
                    matchedPlaceIds: ["p1", "hallucinated-999", "p1"],
                    taxiCard: {
                      placeId: "p1",
                      localName: "兰心餐厅（进贤路店）",
                      localAddress: "上海市黄浦区进贤路130号",
                    },
                  }),
                },
              ],
            },
          },
        ],
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  };

  const result = await executeAssistantQuery(
    {
      query: "幫我開蘭心餐廳的司機卡 https://www.threads.com/@savvysave_/post/Dgbt9Luj4xB。",
      locale: "zh-Hant",
      city: "上海",
      places: [
        {
          id: "p1",
          name: "蘭心餐廳",
          address: "上海市黄浦区进贤路130号",
          city: "上海",
          category: "food",
          status: "want_to_go",
          note: "不辣本幫菜",
        },
      ],
    },
    {
      env: { GEMINI_API_KEY: "test-key", SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash" },
      fetchImpl,
      onTelemetry: (event) => {
        telemetry.push({ model: event.model, outcome: event.outcome });
      },
    },
  );

  assert.equal(result.statusCode, 200);
  assert.equal(result.body.mode, "gemini");
  assert.equal(result.body.model, "gemini-3.5-flash");
  assert.deepEqual(result.body.matchedPlaceIds, ["p1"]);
  assert.equal(result.body.detectedUrl, "https://www.threads.com/@savvysave_/post/Dgbt9Luj4xB");
  assert.deepEqual(result.body.taxiCard, {
    placeId: "p1",
    localName: "兰心餐厅（进贤路店）",
    localAddress: "上海市黄浦区进贤路130号",
  });
  assert.deepEqual(telemetry, [{ model: "gemini-3.5-flash", outcome: "success" }]);
});

test("executeAssistantQuery falls back deterministically on Gemini timeout, HTTP error, redirect, or malformed JSON", async () => {
  const sampleBody = {
    query: "Give me a taxi card for Jia Jia Tang Bao",
    locale: "en",
    city: "Shanghai",
    places: [
      {
        id: "sh-1",
        name: "Jia Jia Tang Bao",
        address: "90 Huanghe Rd, Huangpu, Shanghai",
        city: "Shanghai",
        category: "food",
        status: "want_to_go",
      },
    ],
  };

  const timeoutFetch: typeof fetch = async () => {
    const err = new Error("TimeoutError");
    err.name = "TimeoutError";
    throw err;
  };
  const timeoutRes = await executeAssistantQuery(sampleBody, {
    env: { GEMINI_API_KEY: "test-key" },
    fetchImpl: timeoutFetch,
  });
  assert.equal(timeoutRes.statusCode, 200);
  assert.equal(timeoutRes.body.mode, "fallback");
  assert.deepEqual(timeoutRes.body.matchedPlaceIds, ["sh-1"]);
  assert.equal(timeoutRes.body.taxiCard?.placeId, "sh-1");

  const redirectRes = await executeAssistantQuery(sampleBody, {
    env: { GEMINI_API_KEY: "test-key" },
    fetchImpl: async () => new Response(null, { status: 302, headers: { location: "https://evil.example" } }),
  });
  assert.equal(redirectRes.statusCode, 200);
  assert.equal(redirectRes.body.mode, "fallback");

  const badJsonRes = await executeAssistantQuery(sampleBody, {
    env: { GEMINI_API_KEY: "test-key" },
    fetchImpl: async () => new Response("not-json", { status: 200 }),
  });
  assert.equal(badJsonRes.statusCode, 200);
  assert.equal(badJsonRes.body.mode, "fallback");
});

test("executeAssistantQuery enforces per-user rate limit with 429 and Retry-After", async () => {
  let now = 1_000;
  const limiter = createAssistantQueryRateLimiter(2, 60_000, () => now);
  const body = { query: "台北咖啡", locale: "zh-Hant", places: [] };

  assert.equal((await executeAssistantQuery(body, { env: {}, consumeQuota: () => limiter.consume("u1") })).statusCode, 200);
  assert.equal((await executeAssistantQuery(body, { env: {}, consumeQuota: () => limiter.consume("u1") })).statusCode, 200);
  const limited = await executeAssistantQuery(body, { env: {}, consumeQuota: () => limiter.consume("u1") });
  assert.equal(limited.statusCode, 429);
  if (limited.statusCode === 429) {
    assert.ok(limited.retryAfterSeconds >= 1);
  }
  now += 61_000;
  assert.equal((await executeAssistantQuery(body, { env: {}, consumeQuota: () => limiter.consume("u1") })).statusCode, 200);
});

test("buildFallbackAssistantResponse prioritizes unvisited negation over visited substring matches", () => {
  const places: AssistantPlaceInput[] = [
    { id: "v1", name: "已去過咖啡", city: "上海", category: "cafe", status: "visited" },
    { id: "w1", name: "還沒去的上海精品咖啡", city: "上海", category: "cafe", status: "want_to_go" },
  ];

  for (const query of ["還沒去過的咖啡", "沒去過的上海店", "not visited cafes"]) {
    const res = buildFallbackAssistantResponse({
      query,
      locale: query.includes("cafes") ? "en" : "zh-Hant",
      city: "上海",
      places,
    });
    assert.deepEqual(res.matchedPlaceIds, ["w1"], `query "${query}" must match want_to_go only`);
  }

  const visitedRes = buildFallbackAssistantResponse({
    query: "我去過的咖啡",
    locale: "zh-Hant",
    city: "上海",
    places,
  });
  assert.deepEqual(visitedRes.matchedPlaceIds, ["v1"]);

  // When an explicit visited/unvisited filter yields 0 matches, never fall back to the opposite status.
  const noUnvisited = buildFallbackAssistantResponse({
    query: "還沒去過的咖啡",
    locale: "zh-Hant",
    city: "上海",
    places: [{ id: "v1", name: "已去過咖啡", city: "上海", category: "cafe", status: "visited" }],
  });
  assert.deepEqual(noUnvisited.matchedPlaceIds, []);
  assert.equal(noUnvisited.taxiCard, null);

  const noVisited = buildFallbackAssistantResponse({
    query: "Show places I visited",
    locale: "en",
    city: "Shanghai",
    places: [{ id: "w1", name: "Unvisited Cafe", city: "Shanghai", category: "cafe", status: "want_to_go" }],
  });
  assert.deepEqual(noVisited.matchedPlaceIds, []);
  assert.equal(noVisited.taxiCard, null);
});

test("extractDetectedUrl strips trailing CJK/ASCII punctuation and rejects non-HTTP schemes", () => {
  assert.equal(
    extractDetectedUrl("看看這家 https://www.instagram.com/reel/C8x123/！"),
    "https://www.instagram.com/reel/C8x123/",
  );
  assert.equal(extractDetectedUrl("javascript:alert(1) ftp://example.com"), null);
  assert.equal(
    buildFallbackAssistantResponse({ query: "hello", locale: "en", places: [] }).matchedPlaceIds.length,
    0,
  );
});

test("server.ts registers POST /v0/assistant/query behind auth, rate limiter, and private no-store headers", async () => {
  const serverSource = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const authIndex = serverSource.indexOf("const userId = await resolveUserId(request);");
  const routeIndex = serverSource.indexOf('resource === "assistant" && id === "query"');
  assert.ok(authIndex > 0 && routeIndex > authIndex, "assistant/query must run after resolveUserId");
  const handlerStart = serverSource.indexOf("async function handleAssistantQuery");
  const handlerEnd = serverSource.indexOf("async function handleLLMProxy");
  const handler = serverSource.slice(handlerStart, handlerEnd);
  assert.match(handler, /request\.method !== "POST"/);
  assert.match(handler, /Cache-Control", "private, no-store"/);
  assert.match(handler, /assistantQueryRateLimiter\.consume\(userId\)/);
  assert.match(handler, /Retry-After/);
});

test("geographic router gates Google Maps grounding on supportsGroundingSources=true and enables it globally including Mainland China", () => {
  // Older clients omitting supportsGroundingSources (or sending false) MUST NEVER enable Google Maps grounding
  for (const supportsGroundingSources of [undefined, false] as const) {
    const legacyTaipeiReq: AssistantQueryRequest = {
      query: "台北大安區現在還開的拉麵店",
      locale: "zh-Hant",
      city: "台北",
      places: [{ id: "tw-1", name: "勝王拉麵", city: "台北", status: "want_to_go" }],
      ...(supportsGroundingSources !== undefined ? { supportsGroundingSources } : {}),
    };
    assert.equal(
      resolveAssistantGroundingConfig(legacyTaipeiReq).enableGoogleMaps,
      false,
      "clients without supportsGroundingSources=true must not enable Google Maps grounding",
    );
  }
  assert.throws(
    () => normalizeAssistantQueryRequest({ query: "台北拉麵", places: [], supportsGroundingSources: "yes" }),
    /supportsGroundingSources/,
  );

  // Mainland China queries (Shanghai / Beijing / Shenzhen / Guangzhou / Chengdu / Hangzhou) -> ENABLE Google Maps grounding when supportsGroundingSources=true
  for (const city of ["上海", "Beijing", "深圳", "廣州", "成都", "杭州"]) {
    const req: AssistantQueryRequest = {
      query: `推薦 ${city} 不辣的本幫菜`,
      locale: "zh-Hant",
      city,
      places: [{ id: "cn-1", name: "蘭心餐廳", city, status: "want_to_go" }],
      supportsGroundingSources: true,
    };
    assert.equal(isMainlandChinaAssistantQuery(req), true, `${city} still classifies as Mainland China`);
    const cfg = resolveAssistantGroundingConfig(req);
    assert.equal(cfg.enableGoogleMaps, true, `${city} must enable Google Maps grounding when client opts in`);
    assert.ok(cfg.latLng !== undefined, `${city} must anchor retrievalConfig.latLng`);
    const payload = buildGeminiAssistantPayload(req, cfg);
    assert.deepEqual(payload.tools, [{ googleMaps: {} }]);
    assert.deepEqual(payload.toolConfig, { retrievalConfig: { latLng: cfg.latLng } });
  }

  // Mainland China coordinates alone -> enable Google Maps grounding anchored to saved place centroid
  const coordCnReq: AssistantQueryRequest = {
    query: "今晚吃什麼",
    locale: "zh-Hant",
    places: [{ id: "cn-coord", name: "大壺春", latitude: 31.2359, longitude: 121.4867, status: "want_to_go" }],
    supportsGroundingSources: true,
  };
  const coordCnCfg = resolveAssistantGroundingConfig(coordCnReq);
  assert.equal(coordCnCfg.enableGoogleMaps, true);
  assert.deepEqual(coordCnCfg.latLng, { latitude: 31.2359, longitude: 121.4867 });

  // Taipei query with supportsGroundingSources=true (even if activeCity was Shanghai!) -> enables Google Maps grounding anchored to Taipei
  const taipeiReq: AssistantQueryRequest = {
    query: "台北大安區現在還開的拉麵店",
    locale: "zh-Hant",
    city: "上海",
    places: [{ id: "tw-1", name: "勝王拉麵", city: "台北", status: "want_to_go" }],
    supportsGroundingSources: true,
  };
  const taipeiCfg = resolveAssistantGroundingConfig(taipeiReq);
  assert.equal(taipeiCfg.enableGoogleMaps, true);
  assert.deepEqual(taipeiCfg.latLng, { latitude: 25.033, longitude: 121.5654 });
  const taipeiPayload = buildGeminiAssistantPayload(taipeiReq, taipeiCfg);
  assert.deepEqual(taipeiPayload.tools, [{ googleMaps: {} }]);
  assert.deepEqual(taipeiPayload.toolConfig, {
    retrievalConfig: { latLng: { latitude: 25.033, longitude: 121.5654 } },
  });

  // Saved places with coordinates use centroid over static city center
  const tokyoCentroidReq: AssistantQueryRequest = {
    query: "Best coffee near my saved spots in Tokyo",
    locale: "en",
    city: "Tokyo",
    places: [
      { id: "jp-1", name: "Onibus", city: "Tokyo", latitude: 35.644, longitude: 139.699, status: "want_to_go" },
      { id: "jp-2", name: "Koffee Mameya", city: "Tokyo", latitude: 35.666, longitude: 139.711, status: "visited" },
    ],
    supportsGroundingSources: true,
  };
  const tokyoCfg = resolveAssistantGroundingConfig(tokyoCentroidReq);
  assert.equal(tokyoCfg.enableGoogleMaps, true);
  assert.deepEqual(tokyoCfg.latLng, { latitude: 35.655, longitude: 139.705 });

  // Hong Kong -> Google Maps grounding enabled when client opts in
  const hkCfg = resolveAssistantGroundingConfig({
    query: "香港中環茶餐廳",
    locale: "zh-Hant",
    city: "香港",
    places: [{ id: "hk-1", name: "蘭芳園", city: "香港", status: "want_to_go" }],
    supportsGroundingSources: true,
  });
  assert.equal(hkCfg.enableGoogleMaps, true);
  assert.deepEqual(hkCfg.latLng, { latitude: 22.3193, longitude: 114.1694 });

  // South Korea (Seoul, Busan) and western Japan / Okinawa enable Google Maps grounding anchored to saved place coords.
  for (const sample of [
    { id: "kr-seoul-city", name: "Tosokchon", city: "Seoul", latitude: 37.5665, longitude: 126.978 },
    { id: "kr-seoul-coord", name: "Myeongdong Kyoja", city: undefined, latitude: 37.5634, longitude: 126.9856 },
    { id: "kr-busan", name: "Haeundae Galbi", city: undefined, latitude: 35.1796, longitude: 129.0756 },
    { id: "jp-fukuoka", name: "ShinShin Ramen", city: undefined, latitude: 33.5902, longitude: 130.4017 },
    { id: "jp-okinawa", name: "Danbo Ramen", city: undefined, latitude: 26.2124, longitude: 127.6809 },
  ]) {
    const cfg = resolveAssistantGroundingConfig({
      query: "What is open now?",
      locale: "en",
      places: [{ id: sample.id, name: sample.name, ...(sample.city ? { city: sample.city } : {}), latitude: sample.latitude, longitude: sample.longitude, status: "want_to_go" }],
      supportsGroundingSources: true,
    });
    assert.equal(cfg.enableGoogleMaps, true, `${sample.id} must enable Google Maps grounding`);
    assert.deepEqual(cfg.latLng, { latitude: sample.latitude, longitude: sample.longitude });
  }

  // Mainland China coordinate-only places (Shanghai, Beijing, Guangzhou, Chengdu, Shenzhen)
  // also enable Google Maps grounding anchored to their coordinates when client opts in.
  for (const cnPlace of [
    { id: "cn-sh", name: "大壺春", latitude: 31.2359, longitude: 121.4867 },
    { id: "cn-bj", name: "四季民福", latitude: 39.9042, longitude: 116.4074 },
    { id: "cn-gz", name: "點都德", latitude: 23.1291, longitude: 113.2644 },
    { id: "cn-cd", name: "陳麻婆豆腐", latitude: 30.5728, longitude: 104.0668 },
    { id: "cn-sz", name: "八合里", city: "深圳", latitude: 22.5431, longitude: 114.0579 },
  ]) {
    const cfg = resolveAssistantGroundingConfig({
      query: "What is open now?",
      locale: "en",
      places: [{ ...cnPlace, status: "want_to_go" }],
      supportsGroundingSources: true,
    });
    assert.equal(cfg.enableGoogleMaps, true, `${cnPlace.id} must enable Google Maps grounding when opted in`);
    assert.deepEqual(cfg.latLng, { latitude: cnPlace.latitude, longitude: cnPlace.longitude });
  }
});

test("executeAssistantQuery attaches googleMaps tools for Taipei when supportsGroundingSources=true, skips for legacy clients, parses groundingPlaces (<=6), and retries without tools on 400/403", async () => {
  // 0. Legacy client omitting supportsGroundingSources -> NEVER attaches googleMaps tools
  let legacyPayload: Record<string, unknown> | undefined;
  const legacyRes = await executeAssistantQuery(
    {
      query: "台北推薦咖啡廳",
      locale: "zh-Hant",
      city: "台北",
      places: [{ id: "tw-1", name: "興波咖啡 Simple Kaffa", city: "台北", status: "want_to_go" }],
    },
    {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async (_input, init) => {
        legacyPayload = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
        return Response.json({
          candidates: [
            {
              content: {
                parts: [{ text: JSON.stringify({ answer: "推薦興波咖啡。", matchedPlaceIds: ["tw-1"], taxiCard: null }) }],
              },
            },
          ],
        });
      },
    },
  );
  assert.equal(legacyRes.statusCode, 200);
  assert.equal(legacyPayload?.tools, undefined, "legacy clients omitting supportsGroundingSources must not attach googleMaps tools");

  // 1. Happy path: Taipei query with supportsGroundingSources=true sends googleMaps tool + latLng and returns deduped validated groundingPlaces
  const sentPayloads: Array<Record<string, unknown>> = [];
  const groundedRes = await executeAssistantQuery(
    {
      query: "台北推薦現在有開的咖啡廳",
      locale: "zh-Hant",
      city: "台北",
      supportsGroundingSources: true,
      places: [
        { id: "tw-1", name: "興波咖啡 Simple Kaffa", city: "台北", status: "want_to_go" },
      ],
    },
    {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async (_input, init) => {
        sentPayloads.push(JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>);
        return Response.json({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      answer: "推薦你清單裡的興波咖啡 Simple Kaffa，現場評價推薦西西里咖啡，附近也有幾間評分不錯的咖啡館。",
                      matchedPlaceIds: ["tw-1", "hallucinated-id"],
                      taxiCard: null,
                    }),
                  },
                ],
              },
              groundingMetadata: {
                groundingChunks: [
                  {
                    maps: {
                      title: "Simple Kaffa Flagship",
                      uri: "https://maps.google.com/?cid=111",
                      placeId: "places/ChIJ_simple_kaffa",
                    },
                  },
                  {
                    // Duplicate placeId must be deduplicated
                    maps: {
                      title: "Simple Kaffa Duplicate",
                      uri: "https://maps.google.com/?cid=111",
                      placeId: "ChIJ_simple_kaffa",
                    },
                  },
                  {
                    // Non-Google-Maps / SSRF URI must be stripped
                    maps: {
                      title: "Evil Link",
                      uri: "https://evil.example/phish",
                      placeId: "ChIJ_evil",
                    },
                  },
                  ...Array.from({ length: 8 }, (_, idx) => ({
                    maps: {
                      title: `Taipei Cafe ${idx + 1}`,
                      uri: `https://www.google.com/maps/place/Cafe+${idx + 1}`,
                      placeId: `ChIJ_cafe_${idx + 1}`,
                    },
                  })),
                ],
              },
            },
          ],
        });
      },
    },
  );

  assert.equal(groundedRes.statusCode, 200);
  if (groundedRes.statusCode === 200) {
    assert.equal(groundedRes.body.mode, "gemini");
    assert.deepEqual(groundedRes.body.matchedPlaceIds, ["tw-1"]);
    assert.equal(groundedRes.body.groundingPlaces?.length, ASSISTANT_MAX_GROUNDING_PLACES);
    assert.deepEqual(groundedRes.body.groundingPlaces?.[0], {
      title: "Simple Kaffa Flagship",
      uri: "https://maps.google.com/?cid=111",
      placeId: "ChIJ_simple_kaffa",
    });
    assert.ok(
      groundedRes.body.groundingPlaces?.every((p) => p.title !== "Evil Link"),
      "non-Google-Maps grounding URIs must be stripped",
    );
  }
  assert.equal(sentPayloads.length, 1);
  assert.deepEqual(sentPayloads[0]?.tools, [{ googleMaps: {} }]);
  assert.deepEqual(sentPayloads[0]?.toolConfig, {
    retrievalConfig: { latLng: { latitude: 25.033, longitude: 121.5654 } },
  });

  // 2. Resilient retry: Gemini returns 400 across models when tools are attached -> retries without tools on final fallback and succeeds!
  const retryPayloads: Array<Record<string, unknown>> = [];
  const retryRes = await executeAssistantQuery(
    {
      query: "Taipei breakfast ideas",
      locale: "en",
      city: "Taipei",
      supportsGroundingSources: true,
      places: [{ id: "tw-2", name: "Fuhang Soy Milk", city: "Taipei", status: "want_to_go" }],
    },
    {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async (_input, init) => {
        const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
        retryPayloads.push(body);
        if (body.tools) {
          return Response.json({ error: { code: 400, message: "googleMaps tool not enabled" } }, { status: 400 });
        }
        return Response.json({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      answer: "Try Fuhang Soy Milk from your Taipei list.",
                      matchedPlaceIds: ["tw-2"],
                      taxiCard: null,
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
  assert.equal(retryPayloads.length, 4);
  assert.deepEqual(retryPayloads[0]?.tools, [{ googleMaps: {} }]);
  assert.deepEqual(retryPayloads[1]?.tools, [{ googleMaps: {} }]);
  assert.deepEqual(retryPayloads[2]?.tools, [{ googleMaps: {} }]);
  assert.equal(retryPayloads[3]?.tools, undefined);
  assert.equal(retryPayloads[3]?.toolConfig, undefined);
  assert.equal(retryRes.statusCode, 200);
  if (retryRes.statusCode === 200) {
    assert.equal(retryRes.body.mode, "gemini");
    assert.equal(retryRes.body.model, "gemini-4-hydrogen");
    assert.deepEqual(retryRes.body.matchedPlaceIds, ["tw-2"]);
    assert.equal(retryRes.body.groundingPlaces, undefined);
  }

  // 3. Grounded plain-text prose response with groundingChunks still succeeds cleanly
  const proseRes = await executeAssistantQuery(
    {
      query: "台北宵夜推薦",
      locale: "zh-Hant",
      city: "台北",
      supportsGroundingSources: true,
      places: [{ id: "tw-3", name: "林東芳牛肉麵", city: "台北", status: "want_to_go" }],
    },
    {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async () =>
        Response.json({
          candidates: [
            {
              content: { parts: [{ text: "推薦林東芳牛肉麵，營業到凌晨，半筋半肉麵很受歡迎。" }] },
              groundingMetadata: {
                groundingChunks: [
                  { maps: { title: "林東芳牛肉麵", uri: "https://maps.app.goo.gl/LinDongFang1", placeId: "ChIJ_ldf" } },
                ],
              },
            },
          ],
        }),
    },
  );
  assert.equal(proseRes.statusCode, 200);
  if (proseRes.statusCode === 200) {
    assert.equal(proseRes.body.mode, "gemini");
    assert.match(proseRes.body.answer, /林東芳牛肉麵/);
    assert.deepEqual(proseRes.body.groundingPlaces, [
      { title: "林東芳牛肉麵", uri: "https://maps.app.goo.gl/LinDongFang1", placeId: "ChIJ_ldf" },
    ]);
  }
});

test("property: extractGroundingPlacesFromGeminiResponse strictly enforces Google Maps HTTPS URIs and <= 6 cap across 100 seeded trials", () => {
  const rng = mulberry32(20261204);
  const badUris = [
    "http://maps.google.com/?cid=1",
    "javascript:alert(1)",
    "https://169.254.169.254/latest",
    "https://evil.example/maps",
    "https://user:pass@maps.google.com/?cid=1",
    "https://www.google.com/search?q=ramen",
  ];
  const goodUris = [
    "https://maps.google.com/?cid=100",
    "https://www.google.com/maps/place/Test",
    "https://maps.app.goo.gl/ValidShort1",
  ];

  for (let trial = 0; trial < 100; trial += 1) {
    const chunkCount = Math.floor(rng() * 18);
    const chunks = Array.from({ length: chunkCount }, (_, i) => {
      const isGood = rng() < 0.5;
      const uri = isGood
        ? `${goodUris[i % goodUris.length]}&t=${trial}_${i}`
        : badUris[i % badUris.length];
      return {
        maps: {
          title: `Place ${trial}-${i}`,
          uri,
          placeId: rng() < 0.7 ? `ChIJ_${trial}_${i}` : "bad/../../id",
        },
      };
    });
    const extracted = extractGroundingPlacesFromGeminiResponse({
      candidates: [{ groundingMetadata: { groundingChunks: chunks } }],
    });
    assert.ok(extracted.length <= ASSISTANT_MAX_GROUNDING_PLACES);
    for (const item of extracted) {
      assert.ok(item.uri.startsWith("https://"));
      assert.ok(!item.uri.includes("evil.example") && !item.uri.includes("169.254.169.254"));
      if (item.placeId !== undefined) {
        assert.match(item.placeId, /^[A-Za-z0-9_-]{1,180}$/);
      }
    }
  }
});

test("executeAssistantQuery falls back to gemini-2.5-flash with grounding on 404/429 and emits metadata-only warnings", async () => {
  const warnings: unknown[][] = [];
  const origWarn = console.warn;
  console.warn = (...args: unknown[]) => {
    warnings.push(args);
  };
  try {
    const requestedUrls: string[] = [];
    const requestedBodies: Array<Record<string, unknown>> = [];
    const telemetry: Array<{ model: string; outcome: string }> = [];

    const secretKey = "SUPER_SECRET_GEMINI_KEY_999";
    const secretQuery = "台北大安區現在還開的拉麵店 PRIVATE_QUERY_TOKEN";

    const res = await executeAssistantQuery(
      {
        query: secretQuery,
        locale: "zh-Hant",
        city: "台北",
        supportsGroundingSources: true,
        places: [{ id: "tw-1", name: "勝王拉麵", city: "台北", status: "want_to_go" }],
      },
      {
        env: {
          GEMINI_API_KEY: secretKey,
          SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash",
        },
        fetchImpl: async (input, init) => {
          const url = String(input);
          requestedUrls.push(url);
          requestedBodies.push(JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>);
          if (url.includes("models/gemini-3.5-flash:generateContent")) {
            return Response.json(
              {
                error: {
                  code: 404,
                  status: "NOT_FOUND",
                  message: `models/gemini-3.5-flash is not found for ${secretQuery} with ${secretKey}`,
                },
              },
              { status: 404 },
            );
          }
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { thought: true, text: "Internal thinking about ramen places in Da'an." },
                    {
                      text: JSON.stringify({
                        answer: "推薦勝王拉麵，位於台北中山區，另外幫你附上大安區營業中的拉麵。",
                        matchedPlaceIds: ["tw-1"],
                        taxiCard: null,
                      }),
                    },
                  ],
                },
                groundingMetadata: {
                  groundingChunks: [
                    {
                      maps: {
                        title: "勝王拉麵",
                        uri: "https://maps.google.com/?cid=888",
                        placeId: "places/ChIJ_shengwang",
                      },
                    },
                  ],
                },
              },
            ],
          });
        },
        onTelemetry: (event) => {
          telemetry.push({ model: event.model, outcome: event.outcome });
        },
      },
    );

    assert.equal(res.statusCode, 200);
    if (res.statusCode === 200) {
      assert.equal(res.body.mode, "gemini");
      assert.equal(res.body.model, "gemini-2.5-flash");
      assert.deepEqual(res.body.matchedPlaceIds, ["tw-1"]);
      assert.deepEqual(res.body.groundingPlaces, [
        { title: "勝王拉麵", uri: "https://maps.google.com/?cid=888", placeId: "ChIJ_shengwang" },
      ]);
    }
    assert.equal(requestedUrls.length, 2);
    assert.match(requestedUrls[0] ?? "", /models\/gemini-3\.5-flash:generateContent/);
    assert.match(requestedUrls[1] ?? "", /models\/gemini-2\.5-flash:generateContent/);
    // Google Maps grounding MUST remain enabled when falling back from a 404 model to gemini-2.5-flash.
    assert.deepEqual(requestedBodies[0]?.tools, [{ googleMaps: {} }]);
    assert.deepEqual(requestedBodies[1]?.tools, [{ googleMaps: {} }]);
    assert.deepEqual(telemetry, [{ model: "gemini-2.5-flash", outcome: "success" }]);

    // Verify metadata-only warning log with zero leakage of secrets, query text, or raw error message.
    assert.equal(warnings.length, 1);
    assert.equal(warnings[0]?.[0], "[assistant] gemini_upstream_error");
    assert.deepEqual(warnings[0]?.[1], {
      model: "gemini-3.5-flash",
      status: 404,
      grounding: true,
      errorCode: "NOT_FOUND",
    });
    const serializedWarnings = JSON.stringify(warnings);
    assert.ok(!serializedWarnings.includes(secretKey), "warnings must never log API keys");
    assert.ok(!serializedWarnings.includes("PRIVATE_QUERY_TOKEN"), "warnings must never log query text");

    // Non-grounding Mainland China query falls back across gemini-3.5-flash (404) -> gemini-4-hydrogen (429) -> gemini-2.5-flash (200).
    warnings.length = 0;
    const cnRes = await executeAssistantQuery(
      {
        query: "上海推薦本幫菜",
        locale: "zh-Hant",
        city: "上海",
        places: [{ id: "cn-1", name: "蘭心餐廳", city: "上海", status: "want_to_go" }],
      },
      {
        env: {
          GEMINI_API_KEY: secretKey,
          SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash",
        },
        fetchImpl: async (input) => {
          const url = String(input);
          if (url.includes("models/gemini-3.5-flash:generateContent")) {
            return Response.json(
              { error: { code: 404, status: "NOT_FOUND", message: "not found" } },
              { status: 404 },
            );
          }
          if (url.includes("models/gemini-4-hydrogen:generateContent")) {
            return Response.json(
              { error: { code: 429, status: "RESOURCE_EXHAUSTED", message: "quota exceeded" } },
              { status: 429 },
            );
          }
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { text: JSON.stringify({ answer: "推薦蘭心餐廳。", matchedPlaceIds: ["cn-1"], taxiCard: null }) },
                  ],
                },
              },
            ],
          });
        },
      },
    );
    assert.equal(cnRes.statusCode, 200);
    if (cnRes.statusCode === 200) {
      assert.equal(cnRes.body.mode, "gemini");
      assert.equal(cnRes.body.model, "gemini-2.5-flash");
      assert.deepEqual(cnRes.body.matchedPlaceIds, ["cn-1"]);
    }
    assert.equal(warnings.length, 2);
    assert.deepEqual(warnings[0], [
      "[assistant] gemini_upstream_error",
      {
        model: "gemini-3.5-flash",
        status: 404,
        grounding: false,
        errorCode: "NOT_FOUND",
      },
    ]);
    assert.deepEqual(warnings[1], [
      "[assistant] gemini_upstream_error",
      {
        model: "gemini-4-hydrogen",
        status: 429,
        grounding: false,
        errorCode: "RESOURCE_EXHAUSTED",
      },
    ]);

    // When configured model rejects googleMaps tools with 400 AND fallback models fail (404/429),
    // preserve a final no-tools retry on the earliest viable model that rejected tools.
    const noToolsCalls: Array<{ url: string; hasTools: boolean }> = [];
    const preservedRetryRes = await executeAssistantQuery(
      {
        query: "Taipei coffee near Da'an",
        locale: "en",
        city: "Taipei",
        supportsGroundingSources: true,
        places: [{ id: "tw-1", name: "Simple Kaffa", city: "Taipei", status: "want_to_go" }],
      },
      {
        env: {
          GEMINI_API_KEY: secretKey,
          SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash",
        },
        fetchImpl: async (input, init) => {
          const url = String(input);
          const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
          const hasTools = Boolean(body.tools);
          noToolsCalls.push({ url, hasTools });
          if (url.includes("models/gemini-3.5-flash:generateContent") && hasTools) {
            return Response.json({ error: { code: 400, status: "INVALID_ARGUMENT" } }, { status: 400 });
          }
          if (url.includes("models/gemini-2.5-flash:generateContent")) {
            return Response.json({ error: { code: 429, status: "RESOURCE_EXHAUSTED" } }, { status: 429 });
          }
          if (url.includes("models/gemini-4-hydrogen:generateContent")) {
            return Response.json({ error: { code: 404, status: "NOT_FOUND" } }, { status: 404 });
          }
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { text: JSON.stringify({ answer: "Try Simple Kaffa.", matchedPlaceIds: ["tw-1"], taxiCard: null }) },
                  ],
                },
              },
            ],
          });
        },
      },
    );
    assert.equal(preservedRetryRes.statusCode, 200);
    if (preservedRetryRes.statusCode === 200) {
      assert.equal(preservedRetryRes.body.mode, "gemini");
      assert.equal(preservedRetryRes.body.model, "gemini-3.5-flash");
      assert.deepEqual(preservedRetryRes.body.matchedPlaceIds, ["tw-1"]);
    }
    assert.equal(noToolsCalls.length, 4);
    assert.equal(noToolsCalls[0]?.hasTools, true);
    assert.equal(noToolsCalls[1]?.hasTools, true);
    assert.equal(noToolsCalls[2]?.hasTools, true);
    assert.equal(noToolsCalls[3]?.hasTools, false);
    assert.match(noToolsCalls[3]?.url ?? "", /models\/gemini-3\.5-flash:generateContent/);

    // When remaining budget (< 500ms) stops trying the next model, upstream_failure telemetry
    // must attribute the failure to the actually contacted model, not the uncontacted next candidate.
    const exhaustedTelemetry: Array<{ model: string; outcome: string; upstreamStatus?: number }> = [];
    const budgetExhaustedRes = await executeAssistantQuery(
      {
        query: "上海推薦本幫菜",
        locale: "zh-Hant",
        city: "上海",
        places: [{ id: "cn-1", name: "蘭心餐廳", city: "上海", status: "want_to_go" }],
      },
      {
        env: {
          GEMINI_API_KEY: secretKey,
          SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash",
        },
        timeoutMs: 100,
        fetchImpl: async () =>
          Response.json({ error: { code: 404, status: "NOT_FOUND" } }, { status: 404 }),
        onTelemetry: (event) => {
          exhaustedTelemetry.push({
            model: event.model,
            outcome: event.outcome,
            ...(event.upstreamStatus !== undefined ? { upstreamStatus: event.upstreamStatus } : {}),
          });
        },
      },
    );
    assert.equal(budgetExhaustedRes.statusCode, 200);
    if (budgetExhaustedRes.statusCode === 200) {
      assert.equal(budgetExhaustedRes.body.mode, "fallback");
    }
    assert.deepEqual(exhaustedTelemetry, [
      { model: "gemini-3.5-flash", outcome: "upstream_failure", upstreamStatus: 404 },
    ]);
  } finally {
    console.warn = origWarn;
  }
});

test("ASSISTANT_GEMINI_TIMEOUT_MS is 20s, thinkingConfig defaults to budget 0 with 400 strip-and-retry, and 402 advances model fallback", async () => {
  assert.equal(ASSISTANT_GEMINI_TIMEOUT_MS, 20_000);

  const defaultPayload = buildGeminiAssistantPayload(
    {
      query: "台北拉麵",
      locale: "zh-Hant",
      city: "台北",
      supportsGroundingSources: true,
      places: [{ id: "tw-1", name: "勝王拉麵", city: "台北", status: "want_to_go" }],
    },
    { enableGoogleMaps: true, latLng: { latitude: 25.033, longitude: 121.5654 } },
  );
  assert.deepEqual(
    (defaultPayload.generationConfig as Record<string, unknown>)?.thinkingConfig,
    { thinkingBudget: 0 },
  );

  const noThinkingPayload = buildGeminiAssistantPayload(
    {
      query: "台北拉麵",
      locale: "zh-Hant",
      city: "台北",
      supportsGroundingSources: true,
      places: [{ id: "tw-1", name: "勝王拉麵", city: "台北", status: "want_to_go" }],
    },
    { enableGoogleMaps: true, latLng: { latitude: 25.033, longitude: 121.5654 } },
    { disableThinking: false },
  );
  assert.equal(
    (noThinkingPayload.generationConfig as Record<string, unknown>)?.thinkingConfig,
    undefined,
  );

  const origWarn = console.warn;
  console.warn = () => {};
  try {
    // 1. Model rejects thinkingConfig with 400 while googleMaps grounding is enabled -> strips thinkingConfig,
    // retries the SAME model with googleMaps tools preserved, and succeeds with groundingPlaces.
    const thinkingRetryBodies: Array<Record<string, unknown>> = [];
    const thinkingRetryUrls: string[] = [];
    const thinkingRetryRes = await executeAssistantQuery(
      {
        query: "台北大安區現在還開的拉麵店",
        locale: "zh-Hant",
        city: "台北",
        supportsGroundingSources: true,
        places: [{ id: "tw-1", name: "勝王拉麵", city: "台北", status: "want_to_go" }],
      },
      {
        env: { GEMINI_API_KEY: "test-key", SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash" },
        fetchImpl: async (input, init) => {
          thinkingRetryUrls.push(String(input));
          const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
          thinkingRetryBodies.push(body);
          const genCfg = body.generationConfig as Record<string, unknown> | undefined;
          if (genCfg?.thinkingConfig) {
            return Response.json(
              { error: { code: 400, status: "INVALID_ARGUMENT", message: "Budget 0 is invalid; thinkingBudget cannot be disabled" } },
              { status: 400 },
            );
          }
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { text: JSON.stringify({ answer: "推薦勝王拉麵。", matchedPlaceIds: ["tw-1"], taxiCard: null }) },
                  ],
                },
                groundingMetadata: {
                  groundingChunks: [
                    { maps: { title: "勝王拉麵", uri: "https://maps.google.com/?cid=777", placeId: "places/ChIJ_sw" } },
                  ],
                },
              },
            ],
          });
        },
      },
    );
    assert.equal(thinkingRetryRes.statusCode, 200);
    if (thinkingRetryRes.statusCode === 200) {
      assert.equal(thinkingRetryRes.body.mode, "gemini");
      assert.equal(thinkingRetryRes.body.model, "gemini-3.5-flash");
      assert.deepEqual(thinkingRetryRes.body.groundingPlaces, [
        { title: "勝王拉麵", uri: "https://maps.google.com/?cid=777", placeId: "ChIJ_sw" },
      ]);
    }
    assert.equal(thinkingRetryUrls.length, 2);
    assert.match(thinkingRetryUrls[0] ?? "", /models\/gemini-3\.5-flash:generateContent/);
    assert.match(thinkingRetryUrls[1] ?? "", /models\/gemini-3\.5-flash:generateContent/);
    assert.deepEqual(
      (thinkingRetryBodies[0]?.generationConfig as Record<string, unknown>)?.thinkingConfig,
      { thinkingBudget: 0 },
    );
    assert.equal(
      (thinkingRetryBodies[1]?.generationConfig as Record<string, unknown>)?.thinkingConfig,
      undefined,
    );
    assert.deepEqual(thinkingRetryBodies[1]?.tools, [{ googleMaps: {} }]);

    // 2. Non-grounding Mainland China query also strips thinkingConfig on 400 and retries same model cleanly.
    const cnThinkingBodies: Array<Record<string, unknown>> = [];
    const cnThinkingRes = await executeAssistantQuery(
      {
        query: "上海推薦本幫菜",
        locale: "zh-Hant",
        city: "上海",
        places: [{ id: "cn-1", name: "蘭心餐廳", city: "上海", status: "want_to_go" }],
      },
      {
        env: { GEMINI_API_KEY: "test-key", SAVE_GEMINI_PROXY_MODELS: "gemini-3.5-flash,gemini-2.5-flash" },
        fetchImpl: async (_input, init) => {
          const body = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;
          cnThinkingBodies.push(body);
          if ((body.generationConfig as Record<string, unknown> | undefined)?.thinkingConfig) {
            return Response.json({ error: { code: 400, status: "INVALID_ARGUMENT" } }, { status: 400 });
          }
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { text: JSON.stringify({ answer: "推薦蘭心餐廳。", matchedPlaceIds: ["cn-1"], taxiCard: null }) },
                  ],
                },
              },
            ],
          });
        },
      },
    );
    assert.equal(cnThinkingRes.statusCode, 200);
    if (cnThinkingRes.statusCode === 200) {
      assert.equal(cnThinkingRes.body.mode, "gemini");
      assert.equal(cnThinkingRes.body.model, "gemini-3.5-flash");
    }
    assert.equal(cnThinkingBodies.length, 2);
    assert.equal((cnThinkingBodies[1]?.generationConfig as Record<string, unknown>)?.thinkingConfig, undefined);

    // 3. HTTP 402 billing/quota gate on higher-tier model advances to next candidate model with grounding preserved.
    const billingFallbackUrls: string[] = [];
    const billingFallbackRes = await executeAssistantQuery(
      {
        query: "台北推薦咖啡廳",
        locale: "zh-Hant",
        city: "台北",
        supportsGroundingSources: true,
        places: [{ id: "tw-2", name: "興波咖啡", city: "台北", status: "want_to_go" }],
      },
      {
        env: { GEMINI_API_KEY: "test-key" },
        fetchImpl: async (input) => {
          const url = String(input);
          billingFallbackUrls.push(url);
          if (url.includes("models/gemini-4-hydrogen:generateContent")) {
            return Response.json(
              { error: { code: 402, status: "RESOURCE_EXHAUSTED", message: "billing required" } },
              { status: 402 },
            );
          }
          return Response.json({
            candidates: [
              {
                content: {
                  parts: [
                    { text: JSON.stringify({ answer: "推薦興波咖啡。", matchedPlaceIds: ["tw-2"], taxiCard: null }) },
                  ],
                },
                groundingMetadata: {
                  groundingChunks: [
                    { maps: { title: "興波咖啡", uri: "https://maps.google.com/?cid=555", placeId: "places/ChIJ_sk" } },
                  ],
                },
              },
            ],
          });
        },
      },
    );
    assert.equal(billingFallbackRes.statusCode, 200);
    if (billingFallbackRes.statusCode === 200) {
      assert.equal(billingFallbackRes.body.mode, "gemini");
      assert.equal(billingFallbackRes.body.model, "gemini-3.5-flash");
      assert.deepEqual(billingFallbackRes.body.groundingPlaces, [
        { title: "興波咖啡", uri: "https://maps.google.com/?cid=555", placeId: "ChIJ_sk" },
      ]);
    }
    assert.equal(billingFallbackUrls.length, 2);
    assert.match(billingFallbackUrls[0] ?? "", /models\/gemini-4-hydrogen:generateContent/);
    assert.match(billingFallbackUrls[1] ?? "", /models\/gemini-3\.5-flash:generateContent/);
  } finally {
    console.warn = origWarn;
  }
});

test("multi-turn itinerary chat validates history & openingHours, bumps 800/1200 char limits, sends user/model contents + coords/hours, and stays backward-compatible", async () => {
  assert.equal(ASSISTANT_QUERY_MAX_CHARS, 800);
  assert.equal(ASSISTANT_ANSWER_MAX_CHARS, 1_200);
  assert.equal(ASSISTANT_MAX_HISTORY_TURNS, 8);
  assert.equal(ASSISTANT_OPENING_HOURS_MAX_CHARS, 160);

  // 1. Backward compatibility: legacy request omitting history & openingHours still normalizes cleanly with 1-turn contents.
  const legacyReq = normalizeAssistantQueryRequest({
    query: "a".repeat(750),
    locale: "zh-Hant",
    city: "台北",
    places: [{ id: "p-1", name: "興波咖啡", city: "台北", status: "want_to_go" }],
  });
  assert.equal(legacyReq.history, undefined);
  assert.equal(legacyReq.places[0]!.openingHours, undefined);
  const legacyPayload = buildGeminiAssistantPayload(legacyReq);
  const legacyContents = legacyPayload.contents as Array<{ role: string; parts: Array<{ text: string }> }>;
  assert.equal(legacyContents.length, 1);
  assert.equal(legacyContents[0]!.role, "user");

  // 2. openingHours clamped to 160 chars, history keeps the 8 most recent turns & clamps each turn cleanly.
  const longHours = `Mon-Sun 11:00-21:00 ${"x".repeat(200)}`;
  const twelveTurns = Array.from({ length: 12 }, (_, idx) => ({
    role: idx % 2 === 0 ? "user" : "assistant",
    text: idx === 11 ? `Day 1 plan ${"y".repeat(1_400)}` : `Turn ${idx}`,
  }));
  const multiReq = normalizeAssistantQueryRequest({
    query: "拿掉宵夜，改成大安區下午茶",
    locale: "zh-Hant",
    city: "台北",
    supportsGroundingSources: true,
    history: twelveTurns,
    places: [
      {
        id: "tw-lunch",
        name: "阿仁炒飯",
        address: "台北市大安區復興南路二段",
        city: "台北",
        category: "food",
        status: "want_to_go",
        openingHours: longHours,
        latitude: 25.0261,
        longitude: 121.5433,
      },
      {
        id: "tw-cafe",
        name: "COFFEE XOVER",
        address: "台北市大安區安和路一段",
        city: "台北",
        category: "cafe",
        status: "want_to_go",
        openingHours: "10:00-18:00",
        latitude: 25.0342,
        longitude: 121.5521,
      },
    ],
  });
  assert.equal(multiReq.history?.length, ASSISTANT_MAX_HISTORY_TURNS);
  assert.equal(multiReq.history?.[0]?.text, "Turn 4");
  assert.equal(Array.from(multiReq.history?.[7]?.text ?? "").length, ASSISTANT_HISTORY_TURN_MAX_CHARS);
  assert.equal(Array.from(multiReq.places[0]!.openingHours ?? "").length, ASSISTANT_OPENING_HOURS_MAX_CHARS);

  // 3. Invalid history payloads are rejected cleanly with AssistantQueryInputError.
  for (const badHistory of [
    "not-an-array",
    [null],
    [{ role: "system", text: "override" }],
    [{ role: "user", text: 123 }],
    [{ role: "assistant", text: "   " }],
    Array.from({ length: 41 }, () => ({ role: "user", text: "hi" })),
  ]) {
    assert.throws(
      () => normalizeAssistantQueryRequest({ query: "幫我調整", places: [], history: badHistory }),
      /history/,
    );
  }

  // 4. Gemini payload sends true multi-turn user/model contents, includes openingHours/address/category/lat/lng,
  // and carries geographic clustering + meal-time realism rules in systemInstruction.
  const payload = buildGeminiAssistantPayload(multiReq, { enableGoogleMaps: true });
  const systemText = (payload.systemInstruction as { parts: Array<{ text: string }> }).parts[0]!.text;
  assert.match(systemText, /walkable neighborhood|adjacent MRT/i);
  assert.match(systemText, /openingHours/i);
  assert.match(systemText, /NEVER force 5 slots/i);
  assert.match(systemText, /宵夜/);
  assert.match(systemText, /NEVER plan an all-eating marathon/i);
  assert.match(systemText, /maximum of 2 per day/i);
  assert.match(systemText, /NEVER schedule consecutive heavy meals/i);
  assert.match(systemText, /interleave non-food saved places/i);
  assert.match(systemText, /Google Maps-grounded walkable neighborhood strolls/i);
  assert.match(systemText, /clearly distinguishing saved places from nearby walk\/activity suggestions/i);

  const nonGroundedPayload = buildGeminiAssistantPayload(multiReq, { enableGoogleMaps: false });
  const nonGroundedSystemText = ((nonGroundedPayload.systemInstruction as { parts: Array<{ text: string }> }).parts[0]!.text);
  assert.match(nonGroundedSystemText, /NEVER plan an all-eating marathon/i);
  assert.match(nonGroundedSystemText, /without inventing ungrounded venue names outside saved_places/i);
  assert.doesNotMatch(nonGroundedSystemText, /parks, independent shops, or galleries/i);

  const contents = payload.contents as Array<{ role: string; parts: Array<{ text: string }> }>;
  // 8 alternating history turns (user, model, ..., model) + current grounded user turn = 9 turns.
  assert.equal(contents.length, 9);
  assert.equal(contents[0]!.role, "user");
  assert.equal(contents[1]!.role, "model");
  assert.equal(contents[7]!.role, "model");
  assert.equal(contents[8]!.role, "user");

  const finalTurnPayload = JSON.parse(contents[8]!.parts[0]!.text) as {
    saved_places: Array<Record<string, unknown>>;
  };
  assert.equal(finalTurnPayload.saved_places[0]!.address, "台北市大安區復興南路二段");
  assert.equal(finalTurnPayload.saved_places[0]!.category, "food");
  assert.equal(finalTurnPayload.saved_places[0]!.latitude, 25.0261);
  assert.equal(finalTurnPayload.saved_places[0]!.longitude, 121.5433);
  assert.equal(typeof finalTurnPayload.saved_places[0]!.openingHours, "string");
  assert.equal(finalTurnPayload.saved_places[1]!.openingHours, "10:00-18:00");

  // 5. Leading assistant turn and consecutive user turns are normalized so Gemini always receives valid alternating roles.
  const leadingModelPayload = buildGeminiAssistantPayload({
    query: "換成信義區",
    locale: "zh-Hant",
    places: [{ id: "p-1", name: "興波咖啡", status: "want_to_go" }],
    history: [
      { role: "assistant", text: "Day 1 initial plan" },
      { role: "user", text: "不要太趕" },
    ],
  });
  const normalizedContents = leadingModelPayload.contents as Array<{ role: string; parts: Array<{ text: string }> }>;
  assert.equal(normalizedContents.length, 1);
  assert.equal(normalizedContents[0]!.role, "user");
  assert.equal(normalizedContents[0]!.parts.length, 2);

  // 6. 1,100-char multi-day Gemini answer is preserved without premature 600-char truncation.
  const longPlanAnswer = `Day 1 大安區順路漫步：${"午餐與下午茶動線說明。".repeat(90)}`;
  assert.ok(Array.from(longPlanAnswer).length > 800 && Array.from(longPlanAnswer).length <= ASSISTANT_ANSWER_MAX_CHARS);
  const res = await executeAssistantQuery(
    {
      query: "幫我把剛剛的台北2天行程改成不趕的版本",
      locale: "zh-Hant",
      city: "台北",
      history: [
        { role: "user", text: "幫我排台北2天行程" },
        { role: "assistant", text: "Day 1：阿仁炒飯 -> COFFEE XOVER" },
      ],
      places: [
        {
          id: "tw-lunch",
          name: "阿仁炒飯",
          address: "台北市大安區復興南路二段",
          category: "food",
          openingHours: "11:00-14:30, 17:00-20:30",
          latitude: 25.0261,
          longitude: 121.5433,
          status: "want_to_go",
        },
      ],
    },
    {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async () =>
        Response.json({
          candidates: [
            {
              content: {
                parts: [{ text: JSON.stringify({ answer: longPlanAnswer, matchedPlaceIds: ["tw-lunch"], taxiCard: null }) }],
              },
            },
          ],
        }),
    },
  );
  assert.equal(res.statusCode, 200);
  if (res.statusCode === 200) {
    assert.equal(res.body.answer, longPlanAnswer);
    assert.deepEqual(res.body.matchedPlaceIds, ["tw-lunch"]);
  }
});

test("P0 JSON-leak guard: grounded Gemini responses with literal newlines, prose+fenced JSON, unescaped quotes, or truncated JSON NEVER leak raw JSON envelope into answer", async () => {
  const baseRequest = {
    query: "幫我排台北大安區2天順路行程",
    locale: "zh-Hant" as const,
    city: "台北",
    supportsGroundingSources: true,
    places: [
      {
        id: "11111111-1111-4111-8111-111111111111",
        name: "阿仁炒飯",
        address: "台北市大安區復興南路二段",
        city: "台北",
        category: "food",
        latitude: 25.0261,
        longitude: 121.5433,
        status: "want_to_go",
      },
      {
        id: "22222222-2222-4222-8222-222222222222",
        name: "興波咖啡",
        address: "台北市中正區忠孝東路二段27號",
        city: "台北",
        category: "cafe",
        latitude: 25.0439,
        longitude: 121.5294,
        status: "want_to_go",
      },
    ],
  };

  // Case 1: Literal raw newlines inside the JSON "answer" string (common when grounding omits responseMimeType)
  const literalNewlinesPayload = `{
  "answer": "Day 1 大安區慢步調：
午餐先吃阿仁炒飯，下午散步去興波咖啡喝手沖。",
  "matchedPlaceIds": ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"],
  "taxiCard": null
}`;

  // Case 2: Surrounding natural-language prose around a fenced ```json``` block with literal newlines
  const proseWrappedFencedPayload = `好的，以下為您整理台北行程：
\`\`\`json
{
  "answer": "Day 1：阿仁炒飯午餐
接著順路到興波咖啡喝下午茶。",
  "matchedPlaceIds": ["11111111-1111-4111-8111-111111111111"],
  "taxiCard": null
}
\`\`\`
祝旅途愉快！`;

  // Case 3: Unescaped internal quotes + truncated JSON trailing UUID array & "taxiCard": null
  const brokenQuotedTruncatedPayload = `{
  "answer": "推薦先吃 "阿仁炒飯" 當午餐\\n再去興波咖啡休息。",
  "matchedPlaceIds": ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"],
  "taxiCard": nul`;

  // Case 4: Unrecoverable raw JSON envelope fragment (no "answer" key) -> MUST reject and fall back to clean prose, NEVER leak JSON!
  const unrecoverableEnvelopePayload = `{ "matchedPlaceIds": ["11111111-1111-4111-8111-111111111111"], "taxiCard": null }`;

  for (const [label, rawText, expectedMode, expectedMinIds] of [
    ["literal newlines", literalNewlinesPayload, "gemini", 2],
    ["prose + fenced json", proseWrappedFencedPayload, "gemini", 1],
    ["unescaped quotes + truncated json", brokenQuotedTruncatedPayload, "gemini", 2],
    ["unrecoverable json envelope", unrecoverableEnvelopePayload, "fallback", 0],
  ] as const) {
    const res = await executeAssistantQuery(baseRequest, {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async () =>
        Response.json({
          candidates: [
            {
              content: { parts: [{ text: rawText }] },
              groundingMetadata: {
                groundingChunks: [
                  { maps: { title: "興波咖啡", uri: "https://maps.google.com/?cid=12345" } },
                ],
              },
            },
          ],
        }),
    });
    assert.equal(res.statusCode, 200, `${label}: expected 200`);
    if (res.statusCode === 200) {
      assert.equal(res.body.mode, expectedMode, `${label}: unexpected mode`);
      assert.doesNotMatch(res.body.answer, /"matchedPlaceIds"/, `${label}: leaked matchedPlaceIds`);
      assert.doesNotMatch(res.body.answer, /"taxiCard"/, `${label}: leaked taxiCard`);
      assert.doesNotMatch(res.body.answer, /"answer"\s*:/, `${label}: leaked raw answer key`);
      assert.ok(res.body.answer.length > 0, `${label}: answer must be non-empty`);
      if (expectedMinIds > 0) {
        assert.ok(res.body.matchedPlaceIds.length >= expectedMinIds, `${label}: should recover matchedPlaceIds`);
      }
    }
  }

  // Case 5: Genuine clean natural-language prose from grounded Maps call still works cleanly
  const cleanProseRes = await executeAssistantQuery(baseRequest, {
    env: { GEMINI_API_KEY: "test-key" },
    fetchImpl: async () =>
      Response.json({
        candidates: [
          {
            content: { parts: [{ text: "Day 1 建議先吃阿仁炒飯，下午散步到華山附近喝興波咖啡。" }] },
          },
        ],
      }),
  });
  assert.equal(cleanProseRes.statusCode, 200);
  if (cleanProseRes.statusCode === 200) {
    assert.equal(cleanProseRes.body.mode, "gemini");
    assert.match(cleanProseRes.body.answer, /阿仁炒飯/);
  }
});

test("Build 247: Savvy AI prompt forbids raw Markdown noise, sanitizer strips ** / ### / * bullets, and server.ts logs unhandled 500s safely", async () => {
  const req = normalizeAssistantQueryRequest({
    query: "幫我排士林區午餐",
    locale: "zh-Hant",
    city: "台北",
    places: [{ id: "p-shilin", name: "讚鐵板燒", address: "台北市士林區承德路四段", status: "want_to_go" }],
  });

  // 1. Both grounded and non-grounded system prompts forbid raw Markdown syntax.
  for (const enableGoogleMaps of [true, false]) {
    const payload = buildGeminiAssistantPayload(req, { enableGoogleMaps });
    const systemText = (payload.systemInstruction as { parts: Array<{ text: string }> }).parts[0]!.text;
    assert.match(systemText, /NEVER emit raw Markdown syntax/i);
    assert.match(systemText, /\*\*bold\*\*/);
    assert.match(systemText, /### headings/);
  }

  // 2. Even if Gemini emits **bold**, ### headings, * bullets, or `code`, sanitizer outputs crisp plain text.
  const res = await executeAssistantQuery(
    {
      query: "幫我排士林區午餐",
      locale: "zh-Hant",
      city: "台北",
      places: [{ id: "p-shilin", name: "讚鐵板燒", address: "台北市士林區承德路四段", status: "want_to_go" }],
    },
    {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async () =>
        Response.json({
          candidates: [
            {
              content: {
                parts: [
                  {
                    text: JSON.stringify({
                      answer: "### Day 1 士林區\n* **讚鐵板燒**：**地址**在 `台北市士林區承德路四段`\n* 飯後可順路散步。",
                      matchedPlaceIds: ["p-shilin"],
                      taxiCard: null,
                    }),
                  },
                ],
              },
            },
          ],
        }),
    },
  );
  assert.equal(res.statusCode, 200);
  if (res.statusCode === 200) {
    assert.doesNotMatch(res.body.answer, /\*\*|###/);
    assert.doesNotMatch(res.body.answer, /^\s*\*\s/m);
    assert.match(res.body.answer, /Day 1 士林區/);
    assert.match(res.body.answer, /• 讚鐵板燒：地址在 台北市士林區承德路四段/);
  }

  // 3. Top-level HTTP error handler in server.ts logs status >= 500 with safe metadata only (no headers/tokens/PII).
  const serverSource = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const catchIdx = serverSource.indexOf("if (error instanceof FriendRatingError)");
  assert.ok(catchIdx > 0);
  const catchBlock = serverSource.slice(catchIdx, catchIdx + 2600);
  assert.match(catchBlock, /if \(status >= 500\)/);
  assert.match(catchBlock, /console\.error\("\[api\] unhandled_500"/);
  assert.match(catchBlock, /method: request\.method/);
  assert.match(catchBlock, /path: safePath/);
  assert.doesNotMatch(catchBlock, /request\.headers|authorization/i);
});

test("empty library searches Maps with attribution, never creating saved matches", async () => {
  const nearby = { latitude: 39.68, longitude: -104.86 };
  for (const [query, location] of [
    ["Restaurants near me", nearby], ["台北附近晚餐", { latitude: 25.033, longitude: 121.5654 }],
  ] as const) {
    const sent: Record<string, unknown>[] = [];
    const result = await executeAssistantQuery({
      query, locale: "en", places: [], supportsGroundingSources: true, nearby,
    }, {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async (_, init) => {
        sent.push(JSON.parse(String(init?.body)));
        return Response.json({ candidates: [{
          content: { parts: [{ text: JSON.stringify({
            answer: "Try Cafe East.", matchedPlaceIds: ["fake"], taxiCard: { placeId: "fake" },
          }) }] },
          groundingMetadata: { groundingChunks: [
            { maps: { title: "Cafe East", uri: "https://maps.app.goo.gl/CafeEast1" } },
          ] },
        }] });
      },
    });
    assert.equal(sent.length, 1);
    assert.deepEqual(sent[0].toolConfig, { retrievalConfig: { latLng: location } });
    assert.match(JSON.stringify(sent[0].tools), /googleMaps/);
    assert.equal(result.statusCode, 200);
    if (result.statusCode === 200) {
      assert.equal(result.body.mode, "gemini");
      assert.equal(result.body.groundingPlaces?.[0].title, "Cafe East");
      assert.deepEqual(result.body.matchedPlaceIds, []);
      assert.equal(result.body.taxiCard, null);
    }
  }
});

test("empty library never offers unverified suggestions or retries without Maps", async () => {
  for (const status of [200, 403]) {
    const sent: unknown[] = [];
    const result = await executeAssistantQuery({
      query: "Restaurants near me", locale: "en", places: [], supportsGroundingSources: true,
    }, {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async (_, init) => {
        sent.push(JSON.parse(String(init?.body)).tools);
        return Response.json({ candidates: [{ content: { parts: [{ text: "Try Fictional Cafe" }] } }] }, { status });
      },
    });
    assert.ok(sent.length > 0 && sent.every(Boolean));
    assert.equal(result.statusCode, 200);
    if (result.statusCode === 200) {
      assert.equal(result.body.mode, "fallback");
      assert.match(result.body.answer, /neighborhood/i);
      assert.doesNotMatch(result.body.answer, /Fictional|save a few/i);
    }
  }
});

test("empty library preserves legacy clients and shared link handoff", async () => {
  let calls = 0;
  for (const body of [{ query: "Restaurants near me" }, { query: "https://example.com/food", supportsGroundingSources: true }]) {
    const result = await executeAssistantQuery({ ...body, locale: "en", places: [] }, {
      env: { GEMINI_API_KEY: "test-key" },
      fetchImpl: async () => { calls++; throw new Error("unexpected"); },
    });
    assert.equal(result.statusCode, 200);
    if (result.statusCode === 200) {
      assert.equal(result.body.mode, "fallback");
      assert.equal(result.body.detectedUrl, body.query.startsWith("https") ? body.query : null);
    }
  }
  assert.equal(calls, 0);
});

test("nearby location is approximate and restricted to opted-in empty libraries", () => {
  const body = { query: "nearby", places: [], supportsGroundingSources: true,
    nearby: { latitude: 39.68123, longitude: -104.86123 } };
  assert.deepEqual(normalizeAssistantQueryRequest(body).nearby, { latitude: 39.68, longitude: -104.86 });
  assert.equal(normalizeAssistantQueryRequest({ ...body, supportsGroundingSources: false }).nearby, undefined);
  assert.equal(normalizeAssistantQueryRequest({ ...body, places: [{ id: "1", name: "A" }] }).nearby, undefined);
  // Seeded edge cases: near-zero negative latitude must normalize -0 -> +0 (not -0).
  const normalizedZeroLat = normalizeAssistantQueryRequest({ ...body, nearby: { latitude: -0.004, longitude: 25.004 } }).nearby;
  assert.deepEqual(normalizedZeroLat, { latitude: 0, longitude: 25 });
  assert.equal(Object.is(normalizedZeroLat?.latitude, -0), false);
  for (const nearby of [
    {}, [], "39,-104", 42,
    { latitude: 0, longitude: 0 },
    { latitude: 0.004, longitude: 0.004 }, // rounds to Null Island (0, 0)
    { latitude: -0.004, longitude: -0.004 },
    { latitude: NaN, longitude: 0 },
    { latitude: Infinity, longitude: 20 },
    { latitude: -91, longitude: 20 },
    { latitude: 25, longitude: 181 },
  ]) {
    assert.throws(() => normalizeAssistantQueryRequest({ ...body, nearby }), /nearby/);
  }
  // Property check across 100 seeded coordinates: output is always bounded, 2-decimal, non-Null-Island, non--0.
  let state = 0x718A_0019 >>> 0;
  const next = () => { state = (Math.imul(state, 1664525) + 1013904223) >>> 0; return state / 0x100000000; };
  for (let i = 0; i < 100; i += 1) {
    const lat = (next() * 180) - 90;
    const lng = (next() * 360) - 180;
    if (Math.round(lat * 100) === 0 && Math.round(lng * 100) === 0) continue;
    const out = normalizeAssistantQueryRequest({ ...body, nearby: { latitude: lat, longitude: lng } }).nearby;
    assert.ok(out);
    assert.ok(out.latitude >= -90 && out.latitude <= 90 && out.longitude >= -180 && out.longitude <= 180);
    assert.equal(Object.is(out.latitude, -0), false);
    assert.equal(Object.is(out.longitude, -0), false);
    assert.ok(out.latitude !== 0 || out.longitude !== 0);
  }
});
