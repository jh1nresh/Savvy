import test from "node:test";
import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import {
  classifyMonidSourceURL,
  createMonidClientFromEnv,
  describeSocialSourceConfig,
  detectAntiShillFlags,
  extractCostMicros,
  hasSocialSourceCredentials,
  isAllowedTikTokRedirectURL,
  MONID_DEFAULT_TIMEOUT_MS,
  MONID_ENDPOINTS,
  MONID_MAX_TIMEOUT_MS,
  MonidBudgetExceededError,
  MonidClient,
  regionalSocialRouting,
  resolveMonidSocialPost,
  searchMonidCitySocialPosts,
  unwrapTikTokShortURL,
} from "./monidSocialSource.js";
import { runSourceSearchRecovery } from "./sourceSearchWorker.js";
import { AnalysisControlError } from "./analysisUsage.js";
import { canonicalSourceURL } from "./linkPlaceIntelligence.js";

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

test("regionalSocialRouting keeps CN_MAINLAND strictly on Xiaohongshu + Douyin + Amap and non-mainland on international platforms", () => {
  const cn = regionalSocialRouting("CN_MAINLAND");
  assert.deepEqual(cn.primaryPlatforms, ["xiaohongshu", "douyin"]);
  assert.deepEqual(cn.monidSearchPlatforms, ["douyin", "xiaohongshu"]);
  assert.equal(cn.groundingProvider, "amap");

  const tw = regionalSocialRouting("TW");
  assert.equal(tw.groundingProvider, "google_places");
  assert.equal(tw.monidSearchPlatforms.includes("douyin"), false);
  assert.equal(tw.monidSearchPlatforms.includes("xiaohongshu"), false);

  const global = regionalSocialRouting("GLOBAL");
  assert.equal(global.groundingProvider, "google_places");
  assert.deepEqual(global.monidSearchPlatforms, ["reddit", "youtube", "tiktok"]);
});

test("classifyMonidSourceURL handles all 5 platforms and rejects unsafe or spoofed URLs", () => {
  const validCases: Array<[string, string, string | undefined]> = [
    ["https://v.douyin.com/iRNBhojb/", "douyin", undefined],
    ["https://www.douyin.com/video/7412345678901234567", "douyin", "7412345678901234567"],
    ["https://www.xiaohongshu.com/explore/66a0eacb000000000f03ac00", "xiaohongshu", "66a0eacb000000000f03ac00"],
    ["https://xhslink.com/a/abc123", "xiaohongshu", undefined],
    ["https://vt.tiktok.com/ZS2abcd/", "tiktok", undefined],
    ["https://vm.tiktok.com/ZM8xyz/", "tiktok", undefined],
    ["https://www.tiktok.com/t/ZT8abc123/", "tiktok", undefined],
    ["https://www.tiktok.com/@foodie/video/7400000000000000001", "tiktok", "7400000000000000001"],
    ["https://www.tiktok.com/@foodie/photo/7650052642089225493", "tiktok", "7650052642089225493"],
    ["https://m.tiktok.com/v/7650052642089225493.html?is_from_webapp=1", "tiktok", "7650052642089225493"],
    ["https://m.tiktok.com/v/7650052642089225493", "tiktok", "7650052642089225493"],
    ["https://www.youtube.com/watch?v=dQw4w9WgXcQ", "youtube", "dQw4w9WgXcQ"],
    ["https://youtu.be/dQw4w9WgXcQ?si=abc", "youtube", "dQw4w9WgXcQ"],
    ["https://www.reddit.com/r/Tokyo/comments/1abcde/best_ramen/", "reddit", "1abcde"],
    ["https://redd.it/1abcde", "reddit", "1abcde"],
  ];

  for (const [url, expectedPlatform, expectedId] of validCases) {
    const classified = classifyMonidSourceURL(url);
    assert.ok(classified, `expected ${url} to classify`);
    assert.equal(classified.platform, expectedPlatform);
    assert.equal(classified.contentId, expectedId);
    assert.ok(canonicalSourceURL(url), `expected canonicalSourceURL to accept ${url}`);
  }

  const invalidCases = [
    "http://www.douyin.com/video/7412345678901234567",
    "https://user:pass@www.douyin.com/video/7412345678901234567",
    "https://www.douyin.com:8443/video/7412345678901234567",
    "https://evil-douyin.com/video/7412345678901234567",
    "https://douyin.com.attacker.test/video/7412345678901234567",
    `https://www.reddit.com/r/food/comments/1abcde/${"a".repeat(2100)}`,
  ];

  for (const url of invalidCases) {
    assert.equal(classifyMonidSourceURL(url), undefined, `expected ${url} to be rejected`);
  }
});

test("MonidClient handles sync runs, async 202 polling, rate limits, and hard budget caps", async () => {
  const calls: string[] = [];
  let pollCount = 0;
  const mockFetch: typeof fetch = async (input, init) => {
    const url = String(input);
    calls.push(`${init?.method ?? "GET"} ${url}`);
    if (url.endsWith("/v1/run")) {
      const body = JSON.parse(String(init?.body)) as { endpoint: string };
      if (body.endpoint === MONID_ENDPOINTS.douyinVideoByShareUrl.endpoint) {
        return jsonResponse({
          runId: "run_sync_1",
          status: "COMPLETED",
          providerResponse: { httpStatus: 200 },
          cost: { value: 0.001, currency: "USD" },
          output: { aweme_detail: { aweme_id: "7412345678901234567", desc: "OK" } },
        });
      }
      if (body.endpoint === MONID_ENDPOINTS.xiaohongshuNoteDetail.endpoint) {
        return jsonResponse({ runId: "run_async_1", status: "RUNNING" }, 202);
      }
      return jsonResponse({ code: 429, message: "Free daily limit reached" }, 429);
    }
    if (url.endsWith("/v1/runs/run_async_1")) {
      pollCount += 1;
      if (pollCount < 2) {
        return jsonResponse({ runId: "run_async_1", status: "RUNNING" });
      }
      return jsonResponse({
        runId: "run_async_1",
        status: "COMPLETED",
        providerResponse: { httpStatus: 200 },
        cost: { value: 0.01, currency: "USD" },
        output: { note: { note_id: "abc123", title: "Async Note" } },
      });
    }
    return jsonResponse({ message: "Not found" }, 404);
  };

  const client = new MonidClient({
    apiKey: "monid_test_key",
    fetchImpl: mockFetch,
    pollIntervalMs: 10,
    maxPollAttempts: 5,
    maxBudgetMicros: 15_000,
    sleep: async () => {},
  });

  const syncRun = await client.run(MONID_ENDPOINTS.douyinVideoByShareUrl, {
    share_url: "https://v.douyin.com/test/",
  });
  assert.equal(syncRun.ok, true);
  assert.equal(syncRun.costMicros, 1_000);

  const asyncRun = await client.run(MONID_ENDPOINTS.xiaohongshuNoteDetail, {
    note_id: "abc123",
  });
  assert.equal(asyncRun.ok, true);
  assert.equal(pollCount, 2);
  assert.equal(client.totalSpentMicros, 11_000);

  const limitedRun = await client.run(MONID_ENDPOINTS.redditPostFree, {
    url: "https://www.reddit.com/r/Tokyo/comments/1abcde/test/",
  });
  assert.equal(limitedRun.ok, false);
  assert.equal(limitedRun.rateLimited, true);

  // Next $0.01 call would exceed $0.015 budget cap (11_000 + 10_000 > 15_000).
  await assert.rejects(
    () => client.run(MONID_ENDPOINTS.xiaohongshuNoteDetail, { note_id: "over_budget" }),
    MonidBudgetExceededError,
  );
});

test("resolveMonidSocialPost extracts Douyin POI, fails over Xiaohongshu to AnyAPI, and pulls TikTok/Reddit transcripts & comments", async () => {
  const mockFetch: typeof fetch = async (_input, init) => {
    const body = JSON.parse(String(init?.body)) as { provider: string; endpoint: string };

    if (body.endpoint === MONID_ENDPOINTS.douyinVideoByShareUrl.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0.001 },
        output: {
          aweme_detail: {
            aweme_id: "7499999999999999999",
            desc: "上海静安寺这家本帮面绝了，必点：蟹黄拌面！",
            create_time: 1765324800,
            author: { unique_id: "shanghai_eats", nickname: "魔都吃货" },
            statistics: { digg_count: 1200, comment_count: 85, collect_count: 640 },
            poi_info: {
              poi_id: "B00155L123",
              poi_name: "老弄堂蟹黄面(静安店)",
              poi_latitude: 31.224361,
              poi_longitude: 121.445512,
              address_info: { city: "上海市", district: "静安区", simple_addr: "愚园路168号" },
            },
          },
        },
      });
    }

    if (body.endpoint === MONID_ENDPOINTS.douyinVideoComments.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0.001 },
        output: {
          comments: [{ text: "中午12点排队半小时，避雷不要太晚去" }],
        },
      });
    }

    if (body.endpoint === MONID_ENDPOINTS.xiaohongshuNoteDetail.endpoint) {
      return jsonResponse({ message: "upstream down" }, 502);
    }
    if (body.endpoint === MONID_ENDPOINTS.xiaohongshuNoteFallback.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0.012 },
        output: {
          note: {
            note_id: "66a0eacb000000000f03ac00",
            title: "成都本地人私藏火锅 #探店合作",
            desc: "点击左下角团购超划算，地址在武侯区玉林南路12号",
            author: { id: "cd_blogger", name: "成都美食君" },
            likes: "2.3万",
          },
        },
      });
    }
    if (body.endpoint === MONID_ENDPOINTS.xiaohongshuNoteComments.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0.01 },
        output: { comments: [{ content: "本地人说实话有点偏贵" }] },
      });
    }

    if (body.endpoint === MONID_ENDPOINTS.tiktokVideoFree.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0 },
        output: {
          id: "7400000000000000001",
          desc: "Best late-night ramen in Shinjuku",
          author: { uniqueId: "tokyo_eats", nickname: "Tokyo Eats" },
        },
      });
    }
    if (body.endpoint === MONID_ENDPOINTS.tiktokTranscriptFree.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0 },
        output: {
          transcript: "Head to Fuunji Ramen at 2-14-3 Yoyogi Shibuya right behind Shinjuku station.",
        },
      });
    }

    if (body.endpoint === MONID_ENDPOINTS.redditPostFree.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0 },
        output: {
          id: "1abcde",
          title: "Favorite coffee in Taipei?",
          selftext: "Looking for quiet pour-over spots near Da'an.",
          permalink: "/r/taiwan/comments/1abcde/favorite_coffee_in_taipei/",
          author: "taipei_traveler",
          score: 180,
        },
      });
    }
    if (body.endpoint === MONID_ENDPOINTS.redditCommentsFree.endpoint) {
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0 },
        output: {
          comments: [{ body: "Rufous Coffee at No. 339, Section 2, Fuxing S Rd is still the gold standard." }],
        },
      });
    }

    return jsonResponse({ message: "unexpected endpoint" }, 404);
  };

  const client = new MonidClient({ apiKey: "monid_test_key", fetchImpl: mockFetch });

  const douyin = await resolveMonidSocialPost("https://v.douyin.com/iRNBhojb/", { client });
  assert.ok(douyin);
  assert.equal(douyin.platform, "douyin");
  assert.equal(douyin.poi?.name, "老弄堂蟹黄面(静安店)");
  assert.equal(douyin.poi?.douyinPoiId, "B00155L123");
  assert.equal(douyin.poi?.amapId, undefined);
  assert.match(douyin.caption, /📍 老弄堂蟹黄面\(静安店\) \(愚园路168号\)/);
  assert.match(douyin.caption, /中午12点排队半小时/);

  const xhs = await resolveMonidSocialPost(
    "https://www.xiaohongshu.com/explore/66a0eacb000000000f03ac00",
    { client },
  );
  assert.ok(xhs);
  assert.equal(xhs.platform, "xiaohongshu");
  assert.equal(xhs.engagement.likes, 23_000);
  assert.ok(xhs.antiShillFlags.includes("sponsored_hashtag"));
  assert.ok(xhs.antiShillFlags.includes("promo_code_or_affiliate_shill"));

  const tiktok = await resolveMonidSocialPost(
    "https://www.tiktok.com/@tokyo_eats/video/7400000000000000001",
    { client },
  );
  assert.ok(tiktok);
  assert.match(tiktok.caption, /Fuunji Ramen/);
  assert.equal(tiktok.costMicros, 0);

  const reddit = await resolveMonidSocialPost(
    "https://www.reddit.com/r/taiwan/comments/1abcde/favorite_coffee_in_taipei/",
    { client },
  );
  assert.ok(reddit);
  assert.match(reddit.caption, /Rufous Coffee/);
});

test("detectAntiShillFlags catches CN and Global ads while leaving organic reviews and #address clean", () => {
  const cleanSamples = [
    "今天自己花钱来吃这家老字号面馆，排队有点久但是蟹黄很鲜",
    "Great ramen spot #address 2-14-3 Yoyogi #adventure #taipeifood",
    "Authentic local spot, no sponsorship, paid out of pocket",
  ];
  for (const sample of cleanSamples) {
    assert.deepEqual(detectAntiShillFlags(sample), [], `expected clean sample not flagged: ${sample}`);
  }

  const sponsoredSamples = [
    "上海探店 #探店合作 今天来打卡",
    "必吃榜推荐 #广告#上海美食",
    "Loved this cafe #sponsored #tokyo",
    "Trying this spot #ad",
  ];
  for (const sample of sponsoredSamples) {
    assert.ok(
      detectAntiShillFlags(sample).includes("sponsored_hashtag"),
      `expected sponsored_hashtag for: ${sample}`,
    );
  }

  const shill = detectAntiShillFlags("新店开业半价打卡送饮料 #探店合作 点击左下角团购");
  assert.ok(shill.includes("sponsored_hashtag"));
  assert.ok(shill.includes("promo_code_or_affiliate_shill"));
  assert.ok(shill.includes("opening_promo_burst"));
});

test("runSourceSearchRecovery resolves Douyin and Reddit shares via monidSocialResolver into grounded map candidates", async () => {
  let seenCaption = "";
  const douyinOutput = await runSourceSearchRecovery(
    { sourceUrl: "https://v.douyin.com/iRNBhojb/" },
    async () => {
      throw new Error("raw HTML fetch should not be called when Monid resolves");
    },
    async () => [],
    {
      includeMediaEvidence: false,
      monidSocialResolver: async (url) => ({
        platform: "douyin",
        originalURL: url,
        resolvedURL: "https://www.douyin.com/video/7499999999999999999",
        canonicalContentID: "7499999999999999999",
        title: "上海老弄堂蟹黄面",
        caption: "📍 老弄堂蟹黄面 (愚园路168号)\n必点蟹黄拌面，中午要排队",
        comments: ["中午要排队"],
        poi: { name: "老弄堂蟹黄面", address: "愚园路168号" },
        engagement: { likes: 500, replies: 20, reposts: 10, views: 8000, saves: 100 },
        antiShillFlags: [],
        costMicros: 1_000,
      }),
      semanticAnalyzer: async ({ caption }) => {
        seenCaption = caption;
        return {
          status: "ready",
          venues: [
            {
              name: { value: "老弄堂蟹黄面", quote: "📍 老弄堂蟹黄面 (愚园路168号)", source: "caption" },
              branch: null,
              address: { value: "愚园路168号", quote: "📍 老弄堂蟹黄面 (愚园路168号)", source: "caption" },
              transport: null,
              mapStatus: "matched",
              matches: [
                {
                  id: "B00155L123",
                  name: "老弄堂蟹黄面",
                  address: "上海市静安区愚园路168号",
                  latitude: 31.224361,
                  longitude: 121.445512,
                },
              ],
            },
          ],
        };
      },
    },
  );

  assert.match(seenCaption, /老弄堂蟹黄面/);
  assert.equal(douyinOutput.receipt.input, "social_url");
  assert.equal(douyinOutput.candidates.length, 1);
  assert.equal(douyinOutput.candidates[0]?.name, "老弄堂蟹黄面");
  assert.equal(douyinOutput.sourceResolution?.resolvedURL, "https://www.douyin.com/video/7499999999999999999");

  // Budget/quota AnalysisControlError from Monid must fail closed and never swallow the error.
  await assert.rejects(
    () =>
      runSourceSearchRecovery(
        { sourceUrl: "https://www.reddit.com/r/Tokyo/comments/1abcde/best_ramen/" },
        async () => "<html></html>",
        async () => [],
        {
          includeMediaEvidence: false,
          monidSocialResolver: async () => {
            throw new AnalysisControlError(429, "analysis_budget_exceeded", "Daily budget reached");
          },
        },
      ),
    AnalysisControlError,
  );
});

test("analysis_usage_events schema and standalone migration allow monid_social and idempotently upgrade legacy constraints", async () => {
  for (const relPath of ["../sql/analysis-usage.sql", "../sql/schema.sql"]) {
    const sql = await readFile(new URL(relPath, import.meta.url), "utf8");
    assert.match(
      sql,
      /create table if not exists analysis_usage_events\s*\([\s\S]*?'monid_social'[\s\S]*?\);/i,
      `${relPath} must include 'monid_social' in analysis_usage_events.operation CHECK`,
    );
    assert.match(
      sql,
      /pg_constraint[\s\S]*?analysis_usage_events[\s\S]*?not like '%monid_social%'[\s\S]*?add constraint analysis_usage_events_operation_check/i,
      `${relPath} must idempotently upgrade legacy analysis_usage_events operation constraints`,
    );
  }
});

test("searchMonidCitySocialPosts executes every supplied query per platform and deduplicates URLs", async () => {
  const seenQueries: string[] = [];
  const client = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body ?? "{}")) as { input?: { query?: string } };
      const q = payload.input?.query ?? "";
      seenQueries.push(q);
      return jsonResponse({
        status: "COMPLETED",
        cost: { value: 0.001 },
        output: {
          posts: [
            {
              id: q.includes("cafe") ? "post_cafe" : "post_food",
              permalink: q.includes("cafe") ? "/r/taipei/comments/post_cafe/x/" : "/r/taipei/comments/post_food/x/",
              title: `Result for ${q}`,
              selftext: `Venue from ${q}`,
              score: 20,
            },
            {
              id: "post_shared",
              permalink: "/r/taipei/comments/post_shared/x/",
              title: "Shared overlap",
              selftext: "Overlap venue",
              score: 10,
            },
          ],
        },
      });
    },
    sleep: async () => {},
  });

  const posts = await searchMonidCitySocialPosts({
    cityName: "Taipei",
    jurisdiction: "TW",
    platforms: ["reddit"],
    cityQueryTerms: ["Taipei best food", "Taipei specialty cafe"],
    client,
  });

  assert.deepEqual(seenQueries, ["Taipei best food", "Taipei specialty cafe"]);
  assert.equal(posts.length, 3);
});

test("Monid timeout defaults stay strictly nested inside client HTTP (50s/55s) and UI (65s) timeouts", () => {
  assert.ok(MONID_DEFAULT_TIMEOUT_MS <= 40_000, `expected default <= 40s, got ${MONID_DEFAULT_TIMEOUT_MS}`);
  assert.ok(MONID_MAX_TIMEOUT_MS <= 45_000, `expected max <= 45s, got ${MONID_MAX_TIMEOUT_MS}`);
  assert.ok(MONID_DEFAULT_TIMEOUT_MS <= MONID_MAX_TIMEOUT_MS);
});

test("unwrapTikTokShortURL follows bounded TikTok redirects and blocks SSRF/non-TikTok hops", async () => {
  // 1. Single-hop vt.tiktok.com -> /video/<id>
  const singleHop = await unwrapTikTokShortURL("https://vt.tiktok.com/ZS2abcd/", {
    isSafePublicURL: async () => true,
    fetchImpl: async () =>
      new Response(null, {
        status: 301,
        headers: { location: "https://www.tiktok.com/@koji_japanese_food/video/7650052642089225493?_r=1" },
      }),
  });
  assert.deepEqual(singleHop, {
    resolvedURL: "https://www.tiktok.com/@koji_japanese_food/video/7650052642089225493?_r=1",
    contentId: "7650052642089225493",
  });

  // 2. Multi-hop vm.tiktok.com -> /t/... -> /photo/<id>
  let hop = 0;
  const multiHop = await unwrapTikTokShortURL("https://vm.tiktok.com/ZM8xyz/", {
    isSafePublicURL: async () => true,
    fetchImpl: async () => {
      hop += 1;
      if (hop === 1) {
        return new Response(null, { status: 302, headers: { location: "https://www.tiktok.com/t/ZT8hop2/" } });
      }
      return new Response(null, { status: 301, headers: { location: "https://www.tiktok.com/@foodie/photo/7650052642089225493" } });
    },
  });
  assert.equal(hop, 2);
  assert.equal(multiHop?.contentId, "7650052642089225493");

  // 3. Redirect to m.tiktok.com/v/<id>.html extracts numeric ID in 1 hop
  const mobileRedirect = await unwrapTikTokShortURL("https://www.tiktok.com/t/ZT8mobile/", {
    isSafePublicURL: async () => true,
    fetchImpl: async () =>
      new Response(null, { status: 302, headers: { location: "https://m.tiktok.com/v/7605525706268806414.html?_r=1" } }),
  });
  assert.equal(mobileRedirect?.contentId, "7605525706268806414");

  // 4. SSRF attacks must all be blocked cleanly
  const unsafeTargets = [
    "http://169.254.169.254/latest/meta-data/",
    "https://127.0.0.1/video/7650052642089225493",
    "https://evil.test/@u/video/7650052642089225493",
    "https://tiktok.com.attacker.test/@u/video/7650052642089225493",
    "https://user:pass@www.tiktok.com/@u/video/7650052642089225493",
    "https://www.tiktok.com:8443/@u/video/7650052642089225493",
    "http://www.tiktok.com/@u/video/7650052642089225493",
  ];
  for (const location of unsafeTargets) {
    assert.equal(isAllowedTikTokRedirectURL(new URL(location)), false, `expected host guard to reject ${location}`);
    const blocked = await unwrapTikTokShortURL("https://vt.tiktok.com/ZS2ssrf/", {
      isSafePublicURL: async () => true,
      fetchImpl: async () => new Response(null, { status: 302, headers: { location } }),
    });
    assert.equal(blocked, undefined, `expected unwrap to reject redirect to ${location}`);
  }

  // 5. DNS rebinding (isSafePublicURL -> false) blocks before issuing any network request
  let fetchCalled = false;
  const dnsBlocked = await unwrapTikTokShortURL("https://vt.tiktok.com/ZS2rebind/", {
    isSafePublicURL: async () => false,
    fetchImpl: async () => {
      fetchCalled = true;
      return new Response(null, { status: 200 });
    },
  });
  assert.equal(dnsBlocked, undefined);
  assert.equal(fetchCalled, false);

  // 6. Redirect loop & max hop cap
  let loopCalls = 0;
  const loopBlocked = await unwrapTikTokShortURL("https://vt.tiktok.com/ZS2loop1/", {
    isSafePublicURL: async () => true,
    maxHops: 4,
    fetchImpl: async () => {
      loopCalls += 1;
      return new Response(null, { status: 302, headers: { location: `https://vt.tiktok.com/ZS2hop${loopCalls}/` } });
    },
  });
  assert.equal(loopBlocked, undefined);
  assert.equal(loopCalls, 4);
});

test("resolveMonidSocialPost passes numeric TikTok ID, gates transcript on desc < 250, fails over to litescrape, and parses billing.reportedCost", async () => {
  // 1. Long caption (>= 250 chars) on m.tiktok.com/v/<id>.html passes numeric ID & skips transcript call
  const longDesc = "Best tonkotsu ramen in Shinjuku: ".padEnd(250, "a");
  const seenCallsLong: Array<{ provider: string; endpoint: string; input: Record<string, unknown> }> = [];
  const clientLong = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body)) as { provider: string; endpoint: string; input: Record<string, unknown> };
      seenCallsLong.push(payload);
      return jsonResponse({
        status: "COMPLETED",
        billing: { reportedCost: { value: 0, unit: "MICRO_DOLLAR" } },
        output: {
          id: "7650052642089225493",
          text: longDesc,
          author: { uniqueId: "koji_japanese_food", nickname: "Koji" },
        },
      });
    },
  });

  const longPost = await resolveMonidSocialPost("https://m.tiktok.com/v/7650052642089225493.html?_r=1", {
    client: clientLong,
  });
  assert.ok(longPost);
  assert.equal(seenCallsLong.length, 1, "desc.length >= 250 must skip /free/tiktok/transcript");
  assert.equal(seenCallsLong[0]?.endpoint, MONID_ENDPOINTS.tiktokVideoFree.endpoint);
  assert.deepEqual(seenCallsLong[0]?.input, { video: "7650052642089225493" });
  assert.equal(longPost.costMicros, 0);

  // 2. Boundary desc.length === 249 DOES fetch transcript using pure numeric ID
  const boundaryDesc = "Ramen spot: ".padEnd(249, "b");
  const seenCallsShort: Array<{ provider: string; endpoint: string; input: Record<string, unknown> }> = [];
  const clientShort = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body)) as { provider: string; endpoint: string; input: Record<string, unknown> };
      seenCallsShort.push(payload);
      if (payload.endpoint === MONID_ENDPOINTS.tiktokVideoFree.endpoint) {
        return jsonResponse({
          status: "COMPLETED",
          billing: { reportedCost: { value: 0, unit: "MICRO_DOLLAR" } },
          output: { id: "7650052642089225493", text: boundaryDesc },
        });
      }
      return jsonResponse({
        status: "COMPLETED",
        billing: { reportedCost: { value: 0, unit: "MICRO_DOLLAR" } },
        output: { transcript: "Visit Ichiran Shinjuku East." },
      });
    },
  });

  const shortPost = await resolveMonidSocialPost("https://vt.tiktok.com/ZS2boundary/", {
    client: clientShort,
    isSafePublicURL: async () => true,
    redirectFetchImpl: async () =>
      new Response(null, {
        status: 301,
        headers: { location: "https://www.tiktok.com/@koji/photo/7650052642089225493" },
      }),
  });
  assert.ok(shortPost);
  assert.equal(seenCallsShort.length, 2, "desc.length === 249 must call /free/tiktok/transcript");
  assert.deepEqual(seenCallsShort[0]?.input, { video: "7650052642089225493" });
  assert.deepEqual(seenCallsShort[1]?.input, { video: "7650052642089225493" });
  assert.equal(shortPost.resolvedURL, "https://www.tiktok.com/@koji/photo/7650052642089225493");
  assert.match(shortPost.caption, /Ichiran Shinjuku East/);

  // 3. sft 429 fails over to litescrape /tiktok/video, unwraps item, skips sft transcript on 429, and records billing.reportedCost (150 micros)
  const seenFailover: Array<{ provider: string; endpoint: string; input: Record<string, unknown> }> = [];
  const clientFailover = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body)) as { provider: string; endpoint: string; input: Record<string, unknown> };
      seenFailover.push(payload);
      if (payload.provider === "sft") {
        return jsonResponse({ code: 429, message: "Free daily limit reached" }, 429);
      }
      return jsonResponse({
        status: "COMPLETED",
        billing: { reportedCost: { value: 150, unit: "MICRO_DOLLAR" } },
        output: {
          item: {
            id: "7650052642089225493",
            desc: "Hidden izakaya in Shimokitazawa: Shirube 2-18-2 Kitazawa",
            createTime: 1765324800,
            author: { uniqueId: "tokyo_hidden", nickname: "Tokyo Hidden" },
            stats: { diggCount: 4200, commentCount: 91, shareCount: 310, playCount: 88000, collectCount: 1500 },
            video: { cover: "https://p16-sign.tiktokcdn.com/cover.jpg" },
          },
        },
      });
    },
  });

  const failoverPost = await resolveMonidSocialPost("https://www.tiktok.com/@tokyo_hidden/video/7650052642089225493", {
    client: clientFailover,
  });
  assert.ok(failoverPost);
  assert.equal(seenFailover.length, 2, "must not hammer sft transcript/comments after sft 429");
  assert.equal(seenFailover[0]?.provider, "sft");
  assert.equal(seenFailover[1]?.provider, "litescrape");
  assert.equal(seenFailover[1]?.endpoint, "/tiktok/video");
  assert.deepEqual(seenFailover[1]?.input, { video_id: "7650052642089225493" });
  assert.equal(failoverPost.costMicros, 150);
  assert.equal(clientFailover.totalSpentMicros, 150);
  assert.equal(failoverPost.authorHandle, "@tokyo_hidden");
  assert.equal(failoverPost.engagement.likes, 4200);
  assert.equal(failoverPost.thumbnailURL, "https://p16-sign.tiktokcdn.com/cover.jpg");

  // 4. Shortlink where redirect unwrap fails & sft rejects 400 -> fails over to litescrape with { url }
  const seenShortFailover: Array<{ provider: string; endpoint: string; input: Record<string, unknown> }> = [];
  const clientShortFailover = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body)) as { provider: string; endpoint: string; input: Record<string, unknown> };
      seenShortFailover.push(payload);
      if (payload.provider === "sft" && payload.endpoint === "/free/tiktok/video") {
        return jsonResponse({ message: "VALIDATION_FAILED: body.video: Not a TikTok video" }, 400);
      }
      if (payload.provider === "litescrape") {
        return jsonResponse({
          status: "COMPLETED",
          billing: { reportedCost: { value: "150", unit: "MICRO_DOLLAR" } },
          output: {
            item: {
              id: "7650052642089225493",
              desc: "Must-try bakery in Kyoto: ".padEnd(260, "!"),
            },
          },
        });
      }
      return jsonResponse({ message: "unexpected" }, 404);
    },
  });

  const shortFailoverPost = await resolveMonidSocialPost("https://vt.tiktok.com/ZS2blocked/", {
    client: clientShortFailover,
    isSafePublicURL: async () => true,
    redirectFetchImpl: async () => new Response(null, { status: 403 }),
  });
  assert.ok(shortFailoverPost);
  assert.equal(seenShortFailover[1]?.provider, "litescrape");
  assert.deepEqual(seenShortFailover[1]?.input, { url: "https://vt.tiktok.com/ZS2blocked/" });
  assert.equal(shortFailoverPost.canonicalContentID, "7650052642089225493");
  assert.equal(shortFailoverPost.resolvedURL, "https://www.tiktok.com/@/video/7650052642089225493");
  assert.equal(shortFailoverPost.costMicros, 150);
});

test("extractCostMicros parses billing.reportedCost MICRO_DOLLAR, USD, CENT, and legacy cost formats", () => {
  assert.equal(extractCostMicros({ billing: { reportedCost: { value: 150, unit: "MICRO_DOLLAR" } } }), 150);
  assert.equal(extractCostMicros({ billing: { reportedCost: { value: "150", unit: "MICRO_DOLLAR" } } }), 150);
  assert.equal(extractCostMicros({ billing: { reportedCost: { value: 0, unit: "MICRO_DOLLAR" } } }), 0);
  assert.equal(extractCostMicros({ billing: { reportedCost: { value: 0.00015, unit: "USD" } } }), 150);
  assert.equal(extractCostMicros({ billing: { reportedCost: { value: 1.5, unit: "CENT" } } }), 15_000);
  assert.equal(extractCostMicros({ cost: { value: 0.001, currency: "USD" } }), 1_000);
  assert.equal(extractCostMicros({ billing: { reportedCost: { value: -10, unit: "MICRO_DOLLAR" } } }), undefined);
  assert.equal(extractCostMicros(undefined), undefined);
});

test("runSourceSearchRecovery retries Monid once after redirect unwraps TikTok shortlink to canonical URL with empty shell HTML", async () => {
  const monidCalls: string[] = [];
  const canonicalURL = "https://www.tiktok.com/@koji_japanese_food/photo/7650052642089225493";
  const output = await runSourceSearchRecovery(
    { sourceUrl: "https://vt.tiktok.com/ZS2retry/" },
    async () => "",
    async () => [],
    {
      includeMediaEvidence: false,
      sourceDocumentResolver: async (url) => ({
        html: "<html><head><title>TikTok - Make Your Day</title></head><body></body></html>",
        resolution: {
          originalURL: url,
          resolvedURL: canonicalURL,
          redirectChain: [url, canonicalURL],
          canonicalContentID: "7650052642089225493",
          status: "resolved",
          title: "TikTok - Make Your Day",
        },
      }),
      monidSocialResolver: async (url) => {
        monidCalls.push(url);
        if (url.includes("vt.tiktok.com")) return undefined;
        return {
          platform: "tiktok",
          originalURL: url,
          resolvedURL: canonicalURL,
          canonicalContentID: "7650052642089225493",
          title: "Koji Ramen",
          caption: "Fuunji Ramen 2-14-3 Yoyogi Shibuya Tokyo",
          comments: [],
          engagement: { likes: 100, replies: 5, reposts: 2, views: 2000, saves: 50 },
          antiShillFlags: [],
          costMicros: 0,
        };
      },
      semanticAnalyzer: async ({ caption }) => {
        assert.match(caption, /Fuunji Ramen/);
        return {
          status: "ready",
          venues: [
            {
              name: { value: "Fuunji Ramen", quote: "Fuunji Ramen", source: "caption" },
              branch: null,
              address: { value: "2-14-3 Yoyogi Shibuya Tokyo", quote: "2-14-3 Yoyogi Shibuya Tokyo", source: "caption" },
              transport: null,
              mapStatus: "matched",
              matches: [{ id: "ChIJ_fuunji", name: "Fuunji Ramen", address: "2-14-3 Yoyogi, Shibuya, Tokyo", latitude: 35.686, longitude: 139.696 }],
            },
          ],
        };
      },
    },
  );

  assert.deepEqual(monidCalls, ["https://vt.tiktok.com/ZS2retry/", canonicalURL]);
  assert.equal(output.candidates.length, 1);
  assert.equal(output.candidates[0]?.name, "Fuunji Ramen");
  assert.equal(output.sourceResolution?.originalURL, "https://vt.tiktok.com/ZS2retry/");
  assert.equal(output.sourceResolution?.resolvedURL, canonicalURL);

  // Expired 404 redirect must NOT retry Monid.
  const expiredCalls: string[] = [];
  await runSourceSearchRecovery(
    { sourceUrl: "https://vt.tiktok.com/ZS2gone/" },
    async () => "",
    async () => [],
    {
      includeMediaEvidence: false,
      sourceDocumentResolver: async (url) => ({
        html: "",
        resolution: {
          originalURL: url,
          resolvedURL: canonicalURL,
          redirectChain: [url, canonicalURL],
          status: "expired",
        },
      }),
      monidSocialResolver: async (url) => {
        expiredCalls.push(url);
        return undefined;
      },
    },
  );
  assert.deepEqual(expiredCalls, ["https://vt.tiktok.com/ZS2gone/"]);
});

test("resolveTikTokPost tolerates transport errors in primary sft and optional transcript/comments enrichment without discarding litescrape recovery", async () => {
  // (a) sft 502 -> litescrape recovers < 250 caption -> transcript & comments transport errors still preserve recovered post
  const seenEnrichmentCalls: string[] = [];
  const clientEnrichmentError = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body)) as { provider: string; endpoint: string };
      seenEnrichmentCalls.push(`${payload.provider}${payload.endpoint}`);
      if (payload.provider === "sft" && payload.endpoint === "/free/tiktok/video") {
        return jsonResponse({ message: "Bad Gateway" }, 502);
      }
      if (payload.provider === "litescrape" && payload.endpoint === "/tiktok/video") {
        return jsonResponse({
          status: "COMPLETED",
          billing: { reportedCost: { value: 150, unit: "MICRO_DOLLAR" } },
          output: {
            item: {
              id: "7650052642089225493",
              desc: "Kichi Kichi Omurice Kyoto",
            },
          },
        });
      }
      throw new Error("socket hang up");
    },
  });

  const preserved = await resolveMonidSocialPost("https://www.tiktok.com/@foodie/video/7650052642089225493", {
    client: clientEnrichmentError,
  });
  assert.ok(preserved, "transport error in optional transcript/comments must not discard recovered post");
  assert.equal(preserved.canonicalContentID, "7650052642089225493");
  assert.match(preserved.caption, /Kichi Kichi Omurice Kyoto/);
  assert.equal(preserved.costMicros, 150);
  assert.deepEqual(seenEnrichmentCalls, [
    "sft/free/tiktok/video",
    "litescrape/tiktok/video",
    "sft/free/tiktok/transcript",
    "sft/free/tiktok/comments",
  ]);

  // (b) Primary sft transport error (e.g. ETIMEDOUT) still fails over to litescrape /tiktok/video
  const seenPrimaryErrorCalls: string[] = [];
  const clientPrimaryError = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async (_url, init) => {
      const payload = JSON.parse(String(init?.body)) as { provider: string; endpoint: string };
      seenPrimaryErrorCalls.push(`${payload.provider}${payload.endpoint}`);
      if (payload.provider === "sft") {
        throw new Error("ETIMEDOUT");
      }
      return jsonResponse({
        status: "COMPLETED",
        billing: { reportedCost: { value: 150, unit: "MICRO_DOLLAR" } },
        output: {
          item: {
            id: "7650052642089225493",
            desc: "Best gyukatsu in Shibuya: Gyukatsu Motomura 3-18-10 Shibuya ".padEnd(260, "."),
          },
        },
      });
    },
  });

  const failoverAfterThrow = await resolveMonidSocialPost("https://www.tiktok.com/@foodie/video/7650052642089225493", {
    client: clientPrimaryError,
  });
  assert.ok(failoverAfterThrow, "transport error on primary sft must still trigger litescrape failover");
  assert.match(failoverAfterThrow.caption, /Gyukatsu Motomura/);
  assert.equal(failoverAfterThrow.costMicros, 150);
  assert.deepEqual(seenPrimaryErrorCalls, ["sft/free/tiktok/video", "litescrape/tiktok/video"]);

  // (c) AnalysisControlError must still rethrow (never swallowed by transport error catch)
  const clientControlError = new MonidClient({
    apiKey: "monid_test",
    fetchImpl: async () => {
      throw new AnalysisControlError(429, "analysis_budget_exceeded", "Daily budget reached");
    },
  });
  await assert.rejects(
    () =>
      resolveMonidSocialPost("https://www.tiktok.com/@foodie/video/7650052642089225493", {
        client: clientControlError,
      }),
    AnalysisControlError,
  );
});

test("MonidClient supports standalone TREG_TOKEN with :free routes, exact X-Treg-Cost-Micro accounting, and payload normalization", async () => {
  const seenRequests: Array<{ method: string; url: string; token: string | null; body?: unknown }> = [];
  const mockFetch: typeof fetch = async (input, init) => {
    const url = String(input);
    const headers = new Headers(init?.headers);
    const parsedBody = init?.body ? JSON.parse(String(init.body)) : undefined;
    seenRequests.push({
      method: init?.method ?? "GET",
      url,
      token: headers.get("x-treg-token"),
      body: parsedBody,
    });

    if (url.includes("/call/treg.tiktok.search.videos:free")) {
      return new Response(
        JSON.stringify({
          output: {
            videos: [
              {
                post_id: "7704617120688131336",
                description: "Cheesy ramen in Taipei Zhongshan District",
                created_at: "2026-11-05T09:29:29Z",
                url: "https://www.tiktok.com/@theroycelee/video/7704617120688131336",
                author: { username: "theroycelee", name: "Royce Lee" },
                stats: { likes: 26, comments: 0, plays: 1729, saves: 9, shares: 10 },
              },
            ],
          },
        }),
        {
          status: 200,
          headers: {
            "content-type": "application/json",
            "x-treg-cost-micro": "0",
            "x-treg-call-id": "sf1_tiktok_free_1",
          },
        },
      );
    }

    if (url.includes("/call/treg.reddit.post.detail:free")) {
      return new Response(
        JSON.stringify({
          output: {
            post: {
              id: "1abcde",
              title: "Best Taipei beef noodle soup?",
              selftext: "Try Liu Shandong near Taipei Main Station.",
              permalink: "/r/taiwan/comments/1abcde/best_taipei_beef_noodle_soup/",
              score: 120,
              num_comments: 42,
            },
          },
        }),
        {
          status: 200,
          headers: {
            "content-type": "application/json",
            "x-treg-cost-micro": "0",
            "x-treg-call-id": "sf1_reddit_free_1",
          },
        },
      );
    }

    if (url.includes("/call/crawl4ai.reddit.post.comments:free")) {
      return new Response(
        JSON.stringify({ comments: [{ text: "Go before 11:30am to avoid the queue." }] }),
        {
          status: 200,
          headers: { "content-type": "application/json", "x-treg-cost-micro": "0" },
        },
      );
    }

    if (url.includes("/call/tikhub.xiaohongshu-app-v2-search-notes")) {
      return new Response(
        JSON.stringify({
          items: [
            {
              note_card: {
                note_id: "66a0eacb000000000f03ac01",
                display_title: "上海老弄堂蟹黄面",
                desc: "静安寺附近本地人常去",
              },
            },
          ],
        }),
        {
          status: 200,
          headers: {
            "content-type": "application/json",
            "x-treg-cost-micro": "10000",
            "x-treg-call-id": "sf1_xhs_paid_1",
          },
        },
      );
    }

    return jsonResponse({ message: `unexpected URL ${url}` }, 404);
  };

  assert.equal(createMonidClientFromEnv({}), undefined);

  const client = createMonidClientFromEnv(
    { TREG_TOKEN: "treg_agent_secret_123" },
    { fetchImpl: mockFetch, maxBudgetMicros: 15_000 },
  );
  assert.ok(client, "createMonidClientFromEnv must instantiate from TREG_TOKEN alone");

  // Free TikTok search should hit :free and charge $0
  const ttPosts = await searchMonidCitySocialPosts({
    cityName: "Taipei",
    cityQueryTerms: ["Taipei ramen"],
    jurisdiction: "TW",
    platforms: ["tiktok"],
    limitPerPlatform: 5,
    client,
  });
  assert.equal(ttPosts.length, 1);
  assert.equal(ttPosts[0]?.canonicalContentID, "7704617120688131336");
  assert.equal(ttPosts[0]?.authorHandle, "@theroycelee");
  assert.equal(ttPosts[0]?.authorDisplayName, "Royce Lee");
  assert.equal(ttPosts[0]?.engagement.views, 1729);
  assert.equal(ttPosts[0]?.costMicros, 0);
  assert.equal(client.totalSpentMicros, 0);

  // Free Reddit post detail maps URL -> t3_<id>
  const redditPost = await resolveMonidSocialPost(
    "https://www.reddit.com/r/taiwan/comments/1abcde/best_taipei_beef_noodle_soup/",
    { client },
  );
  assert.ok(redditPost);
  assert.match(redditPost.caption, /Liu Shandong/);
  assert.match(redditPost.caption, /11:30am/);
  assert.equal(redditPost.costMicros, 0);
  const redditDetailReq = seenRequests.find((r) => r.url.includes("treg.reddit.post.detail:free"));
  assert.deepEqual(redditDetailReq?.body, { post_id: "t3_1abcde" });

  // Paid Xiaohongshu search must NOT append :free and must charge exact X-Treg-Cost-Micro
  const xhsRun = await client.run(MONID_ENDPOINTS.xiaohongshuSearch, { keyword: "上海美食", page: 1 });
  assert.equal(xhsRun.ok, true);
  assert.equal(xhsRun.costMicros, 10_000);
  assert.equal(client.totalSpentMicros, 10_000);
  const xhsReq = seenRequests.find((r) => r.url.includes("tikhub.xiaohongshu-app-v2-search-notes"));
  assert.ok(xhsReq && !xhsReq.url.includes(":free"), "non-free endpoint must not append :free");
  assert.equal(xhsReq?.method, "GET");
  assert.equal(xhsReq?.token, "treg_agent_secret_123");
});

test("MonidClient prefers Treg :free, falls back to Monid on 429/5xx while enforcing budget caps and HTTPS invariants", async () => {
  // Reject insecure Treg base URLs
  assert.throws(
    () => new MonidClient({ tregToken: "tok", tregBaseURL: "http://treg.to" }),
    /TREG_BASE_URL must use a public https URL/,
  );
  assert.throws(
    () => new MonidClient({ tregToken: "tok", tregBaseURL: "https://user:pass@treg.to" }),
    /TREG_BASE_URL must use a public https URL/,
  );
  assert.throws(() => new MonidClient({}), /MONID_API_KEY or TREG_TOKEN is required/);

  // Hybrid client: Treg :free exhausted (429) -> falls back to Monid and respects budget cap
  const hitUrls: string[] = [];
  const hybridClient = createMonidClientFromEnv(
    { TREG_TOKEN: "treg_tok", MONID_API_KEY: "monid_tok", TREG_USE_FREE: "true" },
    {
      maxBudgetMicros: 2_000,
      fetchImpl: async (input) => {
        const url = String(input);
        hitUrls.push(url);
        if (url.startsWith("https://treg.to/call/")) {
          return new Response(JSON.stringify({ detail: "daily_free_exhausted" }), {
            status: 429,
            headers: { "content-type": "application/json", "x-treg-cost-micro": "0" },
          });
        }
        return jsonResponse({
          runId: "monid_fb_1",
          status: "COMPLETED",
          providerResponse: { httpStatus: 200 },
          cost: { value: 0.001, currency: "USD" },
          output: { aweme_detail: { aweme_id: "7412345678901234567", desc: "Fallback OK" } },
        });
      },
    },
  );
  assert.ok(hybridClient);

  const fallbackRes = await hybridClient.run(MONID_ENDPOINTS.douyinVideoById, {
    aweme_id: "7412345678901234567",
  });
  assert.equal(fallbackRes.ok, true);
  assert.equal(fallbackRes.costMicros, 1_000);
  assert.equal(hitUrls.length, 2);
  assert.match(hitUrls[0] ?? "", /^https:\/\/treg\.to\/call\/tikhub\.douyin-app-v3-fetch-one-video:free\?aweme_id=7412345678901234567$/);
  assert.equal(hitUrls[1], "https://api.monid.ai/v1/run");

  // Budget cap must STILL block Monid fallback when Treg :free fails and Monid call exceeds remaining budget
  await assert.rejects(
    () => hybridClient.run(MONID_ENDPOINTS.douyinSearch, { keyword: "上海美食", count: 5 }),
    MonidBudgetExceededError,
  );

  // TREG_USE_FREE=false omits :free suffix
  let paidUrl = "";
  const paidTregClient = createMonidClientFromEnv(
    { TREG_TOKEN: "treg_tok", TREG_USE_FREE: "false" },
    {
      fetchImpl: async (input) => {
        paidUrl = String(input);
        return new Response(JSON.stringify({ aweme_detail: { aweme_id: "1", desc: "Paid OK" } }), {
          status: 200,
          headers: { "content-type": "application/json", "x-treg-cost-micro": "1000" },
        });
      },
    },
  );
  assert.ok(paidTregClient);
  const paidRes = await paidTregClient.run(MONID_ENDPOINTS.douyinVideoById, { aweme_id: "1" });
  assert.equal(paidRes.ok, true);
  assert.equal(paidRes.costMicros, 1_000);
  assert.equal(paidUrl.includes(":free"), false);
});

test("Overlord grief: concurrent MonidClient budget conservation, 451 opt-out non-fallback, SSRF hosts, and hostile headers", async () => {
  // 1. SSRF / loopback / private-IP gateway base URLs must be rejected for both Treg and Monid
  const hostileBaseURLs = [
    "https://localhost",
    "https://api.localhost",
    "https://127.0.0.1",
    "https://169.254.169.254",
    "https://10.0.0.1",
    "https://192.168.1.5",
    "https://[::1]",
    "http://treg.to",
    "https://user:pass@treg.to",
  ];
  for (const badURL of hostileBaseURLs) {
    assert.throws(
      () => new MonidClient({ tregToken: "tok", tregBaseURL: badURL }),
      /TREG_BASE_URL must use a public https URL/,
      `expected TREG_BASE_URL=${badURL} to be rejected`,
    );
    assert.throws(
      () => new MonidClient({ apiKey: "key", baseURL: badURL }),
      /MONID_API_BASE_URL must use a public https URL/,
      `expected MONID_API_BASE_URL=${badURL} to be rejected`,
    );
  }

  // 1b. Custom HTTPS gateway hostnames resolving to private/loopback IPs MUST be blocked before sending credentials
  let leakedFetchCalls = 0;
  const dnsRebindClient = new MonidClient({
    tregToken: "tok_secret_must_not_leak",
    tregBaseURL: "https://evil-private.example.test",
    resolveHostImpl: async () => ["127.0.0.1"],
    fetchImpl: async () => {
      leakedFetchCalls += 1;
      return jsonResponse({});
    },
  });
  await assert.rejects(
    () => dnsRebindClient.run(MONID_ENDPOINTS.douyinVideoById, { aweme_id: "12345" }),
    /Blocked non-public gateway host/,
  );
  assert.equal(leakedFetchCalls, 0, "fetchImpl must never be invoked for private-IP DNS resolution");

  // 2. Concurrent burst conservation fuzz: Promise.all must NEVER overrun maxBudgetMicros
  for (let seed = 0; seed < 25; seed += 1) {
    const cap = 25_000; // allows at most 2 calls of 10_000 each
    let livePaidCalls = 0;
    const seenMaxCostHeaders: string[] = [];
    const client = new MonidClient({
      tregToken: "tok_concurrent",
      maxBudgetMicros: cap,
      fetchImpl: async (_url, init) => {
        const hdrs = new Headers(init?.headers);
        const maxCost = hdrs.get("x-treg-route-max-cost");
        if (maxCost) seenMaxCostHeaders.push(maxCost);
        livePaidCalls += 1;
        await new Promise((r) => setTimeout(r, (seed % 3) + 1));
        return new Response(JSON.stringify({ items: [] }), {
          status: 200,
          headers: { "content-type": "application/json", "x-treg-cost-micro": "10000" },
        });
      },
    });
    const outcomes = await Promise.allSettled(
      Array.from({ length: 6 }, (_, i) =>
        client.run(MONID_ENDPOINTS.xiaohongshuSearch, { keyword: `q${seed}_${i}`, page: 1 }),
      ),
    );
    const fulfilled = outcomes.filter((o) => o.status === "fulfilled").length;
    const budgetRejected = outcomes.filter(
      (o) => o.status === "rejected" && o.reason instanceof MonidBudgetExceededError,
    ).length;
    assert.equal(fulfilled, 2, `seed ${seed}: expected exactly 2 paid calls within 25_000 cap`);
    assert.equal(budgetRejected, 4, `seed ${seed}: expected 4 concurrent calls rejected by reservation cap`);
    assert.equal(livePaidCalls, 2);
    assert.ok(client.totalSpentMicros <= cap, `seed ${seed}: spent ${client.totalSpentMicros} > cap ${cap}`);
    assert.equal(seenMaxCostHeaders.length, 2);
    const totalAdvertisedMicros = seenMaxCostHeaders.reduce(
      (sum, usd) => sum + Math.round(Number(usd) * 1_000_000),
      0,
    );
    assert.ok(
      totalAdvertisedMicros <= cap,
      `seed ${seed}: concurrent X-Treg-Route-Max-Cost sum ${totalAdvertisedMicros} must not exceed cap ${cap}`,
    );
  }

  // 3. HTTP 451 opted-out compliance refusal MUST NOT fall back to Monid
  const optOutHits: string[] = [];
  const optOutClient = new MonidClient({
    tregToken: "tok_optout",
    apiKey: "monid_should_not_be_called",
    fetchImpl: async (input) => {
      optOutHits.push(String(input));
      return new Response(JSON.stringify({ detail: "opted_out" }), {
        status: 451,
        headers: { "content-type": "application/json", "x-treg-cost-micro": "0" },
      });
    },
  });
  const optOutRes = await optOutClient.run(MONID_ENDPOINTS.douyinVideoById, { aweme_id: "12345" });
  assert.equal(optOutRes.ok, false);
  assert.equal(optOutRes.status, 451);
  assert.equal(optOutHits.length, 1, "451 opted_out must never retry or fall back to Monid");

  // 4. Hostile X-Treg-Cost-Micro headers + null output trigger safe accounting & Monid fallback
  for (const badCost of ["NaN", "-500", "1e30", "abc", ""]) {
    const hits: string[] = [];
    const client = new MonidClient({
      tregToken: "tok_badcost",
      apiKey: "monid_fb",
      fetchImpl: async (input) => {
        const url = String(input);
        hits.push(url);
        if (url.startsWith("https://treg.to/call/")) {
          return new Response(JSON.stringify({ output: { video: null } }), {
            status: 200,
            headers: { "content-type": "application/json", "x-treg-cost-micro": badCost },
          });
        }
        return jsonResponse({
          status: "COMPLETED",
          cost: { value: 0 },
          output: { id: "7400000000000000001", desc: "Recovered via fallback" },
        });
      },
    });
    const res = await client.run(MONID_ENDPOINTS.tiktokVideoFree, { video: "7400000000000000001" });
    assert.equal(res.ok, true, `null Treg output with cost=${badCost} must fall back cleanly`);
    assert.equal(hits.length, 2);
    assert.equal(client.totalSpentMicros, 0);
  }
});

test("Harness anti-drift gate: backend code outside monidSocialSource.ts never gates on MONID_API_KEY alone", async () => {
  assert.equal(hasSocialSourceCredentials({}), false);
  assert.equal(hasSocialSourceCredentials({ TREG_TOKEN: "treg_1" }), true);
  assert.equal(hasSocialSourceCredentials({ MONID_API_KEY: "monid_1" }), true);
  assert.equal(describeSocialSourceConfig({ TREG_TOKEN: "treg_1" }).provider, "treg");

  const here = dirname(fileURLToPath(import.meta.url));
  const backendRoot = dirname(here);
  const scanDirs = [join(backendRoot, "src"), join(backendRoot, "scripts")];
  const violations: string[] = [];

  for (const dir of scanDirs) {
    const entries = await readdir(dir);
    for (const entry of entries) {
      if (!entry.endsWith(".ts") || entry.endsWith(".test.ts")) continue;
      if (entry === "monidSocialSource.ts") continue;
      const fullPath = join(dir, entry);
      const source = await readFile(fullPath, "utf8");
      const lines = source.split(/\r?\n/);
      for (let i = 0; i < lines.length; i += 1) {
        if (/process\.env\.MONID_API_KEY\b/.test(lines[i] ?? "")) {
          violations.push(`${entry}:${i + 1}: ${lines[i]!.trim()}`);
        }
      }
    }
  }

  assert.deepEqual(
    violations,
    [],
    `Use hasSocialSourceCredentials() / describeSocialSourceConfig() from monidSocialSource.ts instead of bare process.env.MONID_API_KEY checks:\n${violations.join("\n")}`,
  );
});
