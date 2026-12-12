import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  classifyMonidSourceURL,
  detectAntiShillFlags,
  MONID_DEFAULT_TIMEOUT_MS,
  MONID_ENDPOINTS,
  MONID_MAX_TIMEOUT_MS,
  MonidBudgetExceededError,
  MonidClient,
  regionalSocialRouting,
  resolveMonidSocialPost,
  searchMonidCitySocialPosts,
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
    ["https://www.tiktok.com/@foodie/video/7400000000000000001", "tiktok", "7400000000000000001"],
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
