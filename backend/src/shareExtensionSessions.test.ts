import assert from "node:assert/strict";
import test from "node:test";
import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { canonicalSourceURL } from "./linkPlaceIntelligence.js";
import {
  isValidShareSessionTokenFormat,
  normalizeShareAnalyzeInput,
  shareAnalysisInputHash,
  shareAnalysisMatchesAsyncInput,
  shareExtensionAnalysisResponse,
  shareExtensionSessionTTLMillis,
  shareTokenHash,
  ShareExtensionSessionError,
  ShareExtensionSessionStore,
} from "./shareExtensionSessions.js";
import type { SemanticAnalysisResult } from "./socialSemanticExtraction.js";
import { runSourceSearchRecovery, semanticRecoveryCandidates } from "./sourceSearchWorker.js";

type Row = Record<string, any>;

class FakeSharePool {
  sessions: Row[] = [];
  analyses = new Map<string, Row>();
  private advisoryBusy = false;
  private advisoryWaiters: Array<() => void> = [];
  async connect() { return Object.assign(this, { release() {} }); }
  async query(sql: string, values: unknown[] = []): Promise<{ rows: Row[]; rowCount: number }> {
    if (/^begin$/i.test(sql.trim())) return { rows: [], rowCount: 0 };
    if (/^(commit|rollback)$/i.test(sql.trim())) {
      this.advisoryBusy = false;
      this.advisoryWaiters.shift()?.();
      return { rows: [], rowCount: 0 };
    }
    if (sql.includes("pg_advisory_xact_lock")) {
      if (this.advisoryBusy) await new Promise<void>(resolve => this.advisoryWaiters.push(resolve));
      this.advisoryBusy = true;
      return { rows: [], rowCount: 0 };
    }
    if (sql.includes("share-extension:issue-revoke")) {
      let count = 0;
      for (const row of this.sessions) if (row.owner_id === values[0] && row.installation_id === values[1] && row.revoked_at === null) {
        row.revoked_at = values[2]; count += 1;
      }
      return { rows: [], rowCount: count };
    }
    if (sql.includes("share-extension:issue-insert")) {
      if (this.sessions.some(row => row.owner_id === values[0] && row.installation_id === values[2] && row.revoked_at === null)) {
        throw new Error("active installation uniqueness violation");
      }
      const row = { id: randomUUID(), owner_id: values[0], owner_subject: values[1], installation_id: values[2],
        token_hash: values[3], expires_at: values[4], created_at: values[5], revoked_at: null };
      this.sessions.push(row); return { rows: [row], rowCount: 1 };
    }
    if (sql.includes("share-extension:authorize")) {
      const row = this.sessions.find(item => item.token_hash === values[0] && item.revoked_at === null
        && item.expires_at.getTime() > (values[1] as Date).getTime());
      return { rows: row ? [row] : [], rowCount: row ? 1 : 0 };
    }
    if (sql.includes("share-extension:revoke")) {
      const row = this.sessions.find(item => item.token_hash === values[0]);
      if (row && row.revoked_at === null) row.revoked_at = values[1];
      return { rows: [], rowCount: row ? 1 : 0 };
    }
    if (sql.includes("share-extension:analysis-claim")) {
      if (this.analyses.has(String(values[1]))) return { rows: [], rowCount: 0 };
      const row = { session_id: values[0], analysis_id: values[1], request_hash: values[2], status: "pending", response: null, created_at: new Date() };
      this.analyses.set(String(values[1]), row); return { rows: [row], rowCount: 1 };
    }
    if (sql.includes("share-extension:analysis-expire")) {
      const row = this.analyses.get(String(values[1]));
      if (row && row.session_id === values[0] && row.request_hash === values[2] && row.status === "pending"
          && row.created_at.getTime() < Date.now() - 10 * 60_000) row.status = "failed";
      return { rows: [], rowCount: 0 };
    }
    if (sql.includes("share-extension:analysis-existing")) {
      const row = this.analyses.get(String(values[0])); return { rows: row ? [row] : [], rowCount: row ? 1 : 0 };
    }
    if (sql.includes("share-extension:analysis-complete")) {
      const row = this.analyses.get(String(values[1]));
      if (!row || row.session_id !== values[0] || row.request_hash !== values[2] || row.status !== "pending") return { rows: [], rowCount: 0 };
      row.status = "completed"; row.response = JSON.parse(String(values[3])); return { rows: [], rowCount: 1 };
    }
    if (sql.includes("share-extension:analysis-fail")) {
      const row = this.analyses.get(String(values[1]));
      if (row && row.session_id === values[0] && row.request_hash === values[2] && row.status === "pending") row.status = "failed";
      return { rows: [], rowCount: row ? 1 : 0 };
    }
    if (sql.includes("share-extension:analysis-owner-lookup")) {
      const [analysisId, ownerId] = values as [string, string];
      const row = this.analyses.get(analysisId);
      if (!row) return { rows: [], rowCount: 0 };
      const session = this.sessions.find(item => item.id === row.session_id && item.owner_id === ownerId);
      return { rows: session ? [row] : [], rowCount: session ? 1 : 0 };
    }
    throw new Error(`Unexpected SQL: ${sql}`);
  }
}

test("share session issue stores only a token hash, scopes ownership, expires, reissues, and revokes itself", async () => {
  const pool = new FakeSharePool();
  const store = new ShareExtensionSessionStore(pool as any);
  const now = new Date("2026-09-22T00:00:00Z");
  const installation = randomUUID();
  const issued = await store.issue("profile-a", "did:privy:a", installation, now);
  assert.equal(Buffer.from(issued.token, "base64url").byteLength, 32);
  assert.equal(issued.session.expiresAt.getTime() - now.getTime(), shareExtensionSessionTTLMillis);
  assert.equal(pool.sessions[0].token_hash, shareTokenHash(issued.token));
  assert.ok(!JSON.stringify(pool.sessions).includes(issued.token));
  assert.equal((await store.authorize(issued.token, now)).ownerSubject, "did:privy:a");

  const other = await store.issue("profile-b", "did:privy:b", installation, now);
  assert.equal((await store.authorize(other.token, now)).ownerId, "profile-b", "same installation id in another account is isolated");
  const replacement = await store.issue("profile-a", "did:privy:a", installation, now);
  await assert.rejects(store.authorize(issued.token, now), error => error instanceof ShareExtensionSessionError && error.status === 401);
  assert.equal((await store.authorize(replacement.token, now)).ownerId, "profile-a");
  await assert.rejects(store.authorize(replacement.token, new Date(now.getTime() + shareExtensionSessionTTLMillis + 1)),
    error => error instanceof ShareExtensionSessionError && error.status === 401);
  await store.revoke(replacement.token, now); await store.revoke(replacement.token, now);
  await store.revoke("unknown-token", now);
  await assert.rejects(store.authorize(replacement.token, now), error => error instanceof ShareExtensionSessionError && error.status === 401);
});

test("concurrent renewal leaves exactly one active token for an owner installation", async () => {
  const pool = new FakeSharePool();
  const store = new ShareExtensionSessionStore(pool as any);
  const installation = randomUUID();
  const [first, second] = await Promise.all([
    store.issue("profile-a", "did:privy:a", installation),
    store.issue("profile-a", "did:privy:a", installation),
  ]);
  assert.equal(pool.sessions.filter(row => row.owner_id === "profile-a" && row.installation_id === installation && row.revoked_at === null).length, 1);
  await assert.rejects(store.authorize(first.token), error => error instanceof ShareExtensionSessionError && error.status === 401);
  assert.equal((await store.authorize(second.token)).ownerSubject, "did:privy:a");
});

test("share analysis claims prevent concurrent billing, replay cached output, and reject id/input or owner substitution", async () => {
  const pool = new FakeSharePool();
  const store = new ShareExtensionSessionStore(pool as any);
  const id = randomUUID(), firstSession = randomUUID(), secondSession = randomUUID();
  const input = normalizeShareAnalyzeInput({ source_url: "https://www.instagram.com/reel/fixture/", caption: "Fixture", analysis_id: id });
  const hash = shareAnalysisInputHash(input);
  assert.deepEqual(await store.claimAnalysis(firstSession, id, hash), { kind: "new" });
  await assert.rejects(store.claimAnalysis(firstSession, id, hash), /already in progress/);
  await assert.rejects(store.claimAnalysis(firstSession, id, "0".repeat(64)), /different input/);
  await assert.rejects(store.claimAnalysis(secondSession, id, hash), /different input/);
  const response = { owner_subject: "did:privy:a", candidates: [], receipt: { output: "source_only_clue" } };
  await store.completeAnalysis(firstSession, id, hash, response);
  assert.deepEqual(await store.claimAnalysis(firstSession, id, hash), { kind: "replay", response });
});

test("abandoned pending claims become terminal without expiring fresh or completed results", async () => {
  const pool = new FakeSharePool();
  const store = new ShareExtensionSessionStore(pool as any);
  const session = randomUUID(), id = randomUUID(), hash = "a".repeat(64);
  await store.claimAnalysis(session, id, hash);
  await assert.rejects(store.claimAnalysis(session, id, hash),
    error => error instanceof ShareExtensionSessionError && error.code === "analysis_in_progress");
  pool.analyses.get(id)!.created_at = new Date(Date.now() - 11 * 60_000);
  await assert.rejects(store.claimAnalysis(randomUUID(), id, hash), /different input/);
  assert.equal(pool.analyses.get(id)!.status, "pending", "another session cannot expire the claim");
  await assert.rejects(store.claimAnalysis(session, id, hash),
    error => error instanceof ShareExtensionSessionError && error.code === "analysis_failed");
  await assert.rejects(store.completeAnalysis(session, id, hash, {}), /no longer active/);
  const completed = randomUUID();
  await store.claimAnalysis(session, completed, hash);
  await store.completeAnalysis(session, completed, hash, { candidates: [] });
  pool.analyses.get(completed)!.created_at = new Date(Date.now() - 11 * 60_000);
  assert.deepEqual(await store.claimAnalysis(session, completed, hash), { kind: "replay", response: { candidates: [] } });
});

test("inline share analysis accepts the provided smith&hsu caption and returns a map-verifiable review candidate", async () => {
  const caption = "smith&hsu 中山旗艦店 台北市中山區中山北路二段50巷31號";
  const input = normalizeShareAnalyzeInput({
    source_url: "https://www.instagram.com/reel/smith-hsu-fixture/",
    caption,
    analysis_id: randomUUID(),
  });
  let receivedCaption = "";
  const output = await runSourceSearchRecovery({ sourceUrl: input.sourceUrl, semanticSourceText: input.caption },
    async () => "", async () => [], {
      includeMediaEvidence: false,
      sourceDocumentResolver: async url => ({ html: "", resolution: {
        originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved",
      } }),
      semanticAnalyzer: async source => {
        receivedCaption = source.caption;
        return { status: "ready", venues: [{
          name: { value: "smith&hsu", quote: "smith&hsu", source: "caption" },
          branch: { value: "中山旗艦店", quote: "中山旗艦店", source: "caption" },
          address: { value: "台北市中山區中山北路二段50巷31號", quote: "台北市中山區中山北路二段50巷31號", source: "caption" },
          transport: null, mapStatus: "matched", matches: [{ id: "fixture-smith-hsu", name: "smith&hsu 中山旗艦店",
            address: "台北市中山區中山北路二段50巷31號", latitude: 25.055, longitude: 121.522 }],
        }] };
      },
    });
  assert.equal(receivedCaption, caption);
  assert.equal(output.semanticStatus, "ready");
  assert.equal(output.candidates[0]?.placeId, "fixture-smith-hsu");
  assert.equal(output.candidates[0]?.address, "台北市中山區中山北路二段50巷31號");
  assert.equal(shareExtensionAnalysisResponse("did:privy:a", output).owner_subject, "did:privy:a");
  assert.throws(() => shareExtensionAnalysisResponse("did:privy:a", {
    ...output,
    candidates: [],
    receipt: { ...output.receipt, failureReason: { kind: "provider_failure", stage: "source" } },
  }), error => error instanceof ShareExtensionSessionError && error.status === 502);
});

test("share input rejects unsupported URLs, captions, ids, and API fields", () => {
  const id = randomUUID();
  assert.equal(normalizeShareAnalyzeInput({ source_url: "https://vm.tiktok.com/fixture", analysis_id: id }).sourceUrl,
    "https://vm.tiktok.com/fixture");
  for (const body of [
    { source_url: "http://instagram.com/reel/a", analysis_id: id },
    { source_url: "https://127.0.0.1/a", analysis_id: id },
    { source_url: "https://example.com/a", analysis_id: id },
    { source_url: "https://instagram.com/a", caption: 42, analysis_id: id },
    { source_url: "https://instagram.com/a", analysis_id: "not-a-uuid" },
    { source_url: "https://instagram.com/a", analysis_id: id, unexpected: true },
  ]) assert.throws(() => normalizeShareAnalyzeInput(body), ShareExtensionSessionError);
});

test("server keeps the share token route-scoped and inline analysis has no unconfirmed place writes", async () => {
  const source = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const routeIndex = source.indexOf('resource === "share-extension"');
  const normalAuthIndex = source.indexOf("const userId = await resolveUserId(request)");
  assert.ok(routeIndex > 0 && routeIndex < normalAuthIndex);
  const resolver = source.slice(source.indexOf("async function resolveUserId"), source.indexOf("async function profileIdForPrivySubject"));
  assert.doesNotMatch(resolver, /x-save-share-token/);
  const handler = source.slice(source.indexOf("async function handleShareExtension"), source.indexOf("function requiredShareExtensionToken"));
  assert.doesNotMatch(handler, /insert into\s+(places|captures|place_candidates)/i);
  assert.match(handler, /verifiedPrivyAccessSubject\(bearer\)/);
  assert.doesNotMatch(handler, /verifiedBearerPrivySubject/);
  assert.match(handler, /shareExtensionAnalysisResponse/);
  assert.match(handler, /analysisUsageStore\.start\(session\.ownerId, input\.analysisId, false, true\)/);
});

test("share input accepts bounded optional ocr_text, preserves legacy hash when omitted, and passes ocr_text into recovery", async () => {
  const id = randomUUID();
  const withoutOcr = normalizeShareAnalyzeInput({ source_url: "https://www.instagram.com/reel/ocr-fixture/", caption: "Coffee", analysis_id: id });
  const withOcr = normalizeShareAnalyzeInput({
    source_url: "https://www.instagram.com/reel/ocr-fixture/",
    caption: "Coffee",
    ocr_text: "興波咖啡 華山旗艦店\n低消一杯飲品 NT$180\n台北市中正區忠孝東路二段27號",
    analysis_id: id,
  });
  assert.equal(withoutOcr.ocrText, undefined);
  assert.match(withOcr.ocrText ?? "", /低消一杯飲品/);
  assert.notEqual(shareAnalysisInputHash(withoutOcr), shareAnalysisInputHash(withOcr));
  assert.throws(() => normalizeShareAnalyzeInput({ source_url: "https://instagram.com/a", ocr_text: 123, analysis_id: id }), ShareExtensionSessionError);
  assert.throws(() => normalizeShareAnalyzeInput({ source_url: "https://instagram.com/a", ocr_text: "x".repeat(20_001), analysis_id: id }), ShareExtensionSessionError);

  let receivedOcr: string | undefined;
  const output = await runSourceSearchRecovery({
    sourceUrl: withOcr.sourceUrl,
    semanticSourceText: withOcr.caption,
    ocrText: withOcr.ocrText,
  }, async () => "", async () => [], {
    includeMediaEvidence: false,
    sourceDocumentResolver: async url => ({ html: "", resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" } }),
    semanticAnalyzer: async source => {
      receivedOcr = source.ocrText;
      return {
        status: "ready",
        venues: [{
          name: { value: "興波咖啡", quote: "興波咖啡 華山旗艦店", source: "ocr" },
          branch: { value: "華山旗艦店", quote: "興波咖啡 華山旗艦店", source: "ocr" },
          address: { value: "台北市中正區忠孝東路二段27號", quote: "台北市中正區忠孝東路二段27號", source: "ocr" },
          transport: null,
          mapStatus: "matched",
          matches: [{
            id: "ChIJ_simple_kaffa",
            name: "Simple Kaffa 興波咖啡 華山旗艦店",
            address: "100台灣臺北市中正區梅花里忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5293,
            types: ["cafe", "coffee_shop"],
            details: {
              priceRange: { startPrice: { currencyCode: "TWD", units: "200" }, endPrice: { currencyCode: "TWD", units: "400" } },
              openNow: true,
              reservable: false,
              delivery: false,
              websiteUri: "https://simplekaffa.com/",
              nationalPhoneNumber: "02 5550 0199",
              googleMapsUri: "https://maps.google.com/?cid=100",
            },
          }],
        }],
      };
    },
  });

  assert.equal(receivedOcr, withOcr.ocrText);
  const response = shareExtensionAnalysisResponse("did:privy:a", output, {
    savedPlaceIds: new Set(["ChIJ_simple_kaffa"]),
  }) as any;
  assert.equal(response.owner_subject, "did:privy:a");
  assert.equal(response.quickFacts.priceSummary, "TWD 200–400 · 低消 一杯飲品");
  assert.equal(response.quickFacts.priceSource, "places");
  assert.equal(response.quickFacts.alreadySaved, true);
  assert.equal(response.quickFacts.openNow, true);
  assert.equal(response.quickFacts.websiteUrl, "https://simplekaffa.com/");
  assert.equal(response.quickFacts.phoneNumber, "02 5550 0199");
  assert.equal(response.quickFacts.deliveryLinks, undefined);
  assert.deepEqual(response.suggestedActions, ["save_review", "call_place"]);
  assert.ok(!response.suggestedActions.includes("draft_day_plan"));
});

test("shareExtensionAnalysisResponse preserves per-venue dishes end-to-end and isolates multi-venue dishes", async () => {
  const output = await runSourceSearchRecovery(
    {
      sourceUrl: "https://www.instagram.com/reel/dishes-fixture/",
      semanticSourceText: "初泰Pikul 必吃火山排骨",
    },
    async () => "",
    async () => [],
    {
      includeMediaEvidence: false,
      sourceDocumentResolver: async url => ({
        html: "",
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" },
      }),
      semanticAnalyzer: async () => ({
        status: "ready",
        venues: [
          {
            name: { value: "初泰Pikul", quote: "初泰Pikul", source: "caption" },
            branch: { value: "信義象山門市", quote: "信義象山門市", source: "caption" },
            address: { value: "臺北市信義區信義路五段122號", quote: "臺北市信義區信義路五段122號", source: "caption" },
            transport: null,
            dishes: [{ value: "火山排骨", quote: "必吃火山排骨", source: "caption" }],
            mapStatus: "matched",
            matches: [{
              id: "ChIJ_pikul",
              name: "初泰Pikul 信義象山門市",
              address: "臺北市信義區信義路五段122號",
              latitude: 25.032,
              longitude: 121.569,
            }],
          },
          {
            name: { value: "鼎泰豐", quote: "鼎泰豐", source: "caption" },
            branch: null,
            address: { value: "信義路二段194號", quote: "信義路二段194號", source: "caption" },
            transport: null,
            dishes: [{ value: "小籠包", quote: "小籠包", source: "caption" }],
            mapStatus: "matched",
            matches: [{
              id: "ChIJ_dtf",
              name: "鼎泰豐 信義本店",
              address: "台北市大安區信義路二段194號",
              latitude: 25.0339,
              longitude: 121.5298,
            }],
          },
        ],
        dishMentions: [
          { value: "火山排骨", quote: "必吃火山排骨", source: "caption" },
          { value: "小籠包", quote: "小籠包", source: "caption" },
        ],
      }),
    },
  );

  const response = shareExtensionAnalysisResponse("did:privy:a", output, {
    savedPlaceIds: new Set(["ChIJ_pikul"]),
  }) as any;
  assert.deepEqual(response.candidates[0]?.dishes, ["火山排骨"]);
  assert.equal(response.candidates[0]?.quickFacts?.alreadySaved, true);
  assert.deepEqual(response.candidates[1]?.dishes, ["小籠包"]);
  assert.equal(response.candidates[1]?.quickFacts?.alreadySaved, false);
});

test("Share Extension media/thumbnail OCR recovery activates only on zero verified venues and respects timeout bounds", async () => {
  const htmlWithThumb = '<html><head><meta property="og:description" content="週末小旅行 ✨"><meta property="og:image" content="https://cdn.example.com/reel-cover.jpg"></head></html>';

  // 1. Caption yields zero venues -> thumbnail OCR recovers verified venue + dish
  let mediaCalls = 0;
  const recovered = await runSourceSearchRecovery(
    { sourceUrl: "https://www.instagram.com/reel/thumb-ocr-recovery/" },
    async () => htmlWithThumb,
    async (metadata) => {
      mediaCalls += 1;
      assert.equal(metadata.imageURL, "https://cdn.example.com/reel-cover.jpg");
      return [{
        kind: "thumbnail",
        url: metadata.imageURL!,
        text: "興波咖啡 華山旗艦店 忠孝東路二段27號 必點黑糖拿鐵",
        textSource: "ocr",
      }];
    },
    {
      includeMediaEvidence: true,
      preferPublicFetchBeforeClientCaption: true,
      mediaRecoveryPolicy: "zero_verified_venues",
      mediaRecoveryTimeoutMs: 5_000,
      sourceDocumentResolver: async url => ({
        html: htmlWithThumb,
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" },
      }),
      semanticAnalyzer: async (source) => {
        if (!source.ocrText) return { status: "no_place_evidence", venues: [] };
        return {
          status: "ready",
          venues: [{
            name: { value: "興波咖啡", quote: "興波咖啡 華山旗艦店", source: "ocr" },
            branch: { value: "華山旗艦店", quote: "興波咖啡 華山旗艦店", source: "ocr" },
            address: { value: "忠孝東路二段27號", quote: "忠孝東路二段27號", source: "ocr" },
            transport: null,
            dishes: [{ value: "黑糖拿鐵", quote: "必點黑糖拿鐵", source: "ocr" }],
            mapStatus: "matched",
            matches: [{
              id: "ChIJ_simple_kaffa",
              name: "Simple Kaffa 興波咖啡 華山旗艦店",
              address: "台北市中正區忠孝東路二段27號",
              latitude: 25.0442,
              longitude: 121.5293,
            }],
          }],
        };
      },
    },
  );
  assert.equal(mediaCalls, 1);
  assert.equal(recovered.semanticStatus, "ready");
  assert.equal(recovered.candidates[0]?.placeId, "ChIJ_simple_kaffa");
  assert.deepEqual(recovered.candidates[0]?.dishes, ["黑糖拿鐵"]);

  // 2. Text already yields a verified (matched) venue -> mediaRecoveryPolicy skips thumbnail OCR (0 extra latency)
  let skippedMediaCalls = 0;
  const alreadyVerified = await runSourceSearchRecovery(
    { sourceUrl: "https://www.instagram.com/reel/already-verified/" },
    async () => htmlWithThumb,
    async () => {
      skippedMediaCalls += 1;
      return [];
    },
    {
      includeMediaEvidence: true,
      preferPublicFetchBeforeClientCaption: true,
      mediaRecoveryPolicy: "zero_verified_venues",
      mediaRecoveryTimeoutMs: 5_000,
      sourceDocumentResolver: async url => ({
        html: htmlWithThumb,
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" },
      }),
      semanticAnalyzer: async () => ({
        status: "ready",
        venues: [{
          name: { value: "興波咖啡", quote: "興波咖啡", source: "caption" },
          branch: { value: "華山旗艦店", quote: "華山旗艦店", source: "caption" },
          address: null, // even without street address, matched unique branch skips media OCR
          transport: null,
          mapStatus: "matched",
          matches: [{
            id: "ChIJ_simple_kaffa",
            name: "Simple Kaffa 興波咖啡 華山旗艦店",
            address: "台北市中正區忠孝東路二段27號",
            latitude: 25.0442,
            longitude: 121.5293,
          }],
        }],
      }),
    },
  );
  assert.equal(skippedMediaCalls, 0, "verified venue from text must skip media OCR under zero_verified_venues policy");
  assert.equal(alreadyVerified.candidates[0]?.placeId, "ChIJ_simple_kaffa");

  // 3. Slow media fetch is strictly bounded by mediaRecoveryTimeoutMs
  const startedAt = Date.now();
  const timedOut = await runSourceSearchRecovery(
    { sourceUrl: "https://www.instagram.com/reel/slow-thumb-timeout/" },
    async () => htmlWithThumb,
    async () => new Promise(() => { /* intentionally stalls */ }),
    {
      includeMediaEvidence: true,
      mediaRecoveryPolicy: "zero_verified_venues",
      mediaRecoveryTimeoutMs: 50,
      sourceDocumentResolver: async url => ({
        html: htmlWithThumb,
        resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" },
      }),
      semanticAnalyzer: async () => ({ status: "no_place_evidence", venues: [] }),
      videoVenueRecovery: async () => [],
    },
  );
  const elapsedMs = Date.now() - startedAt;
  assert.ok(elapsedMs < 1_000, `media timeout must bound latency, took ${elapsedMs}ms`);
  assert.equal(timedOut.semanticStatus, "analysis_pending");
  assert.equal(timedOut.receipt.failureReason?.kind, "provider_failure");
});

test("Overlord P0-1 hardening: rejects CRLF/control-char URLs, NUL bytes in caption/ocr_text, and malformed tokens before DB", async () => {
  const validAnalysisId = randomUUID();
  const hostileUrls = [
    "https://insta\r\ngram.com/p/abc",
    "https://instagram.com/p/abc\r\nX-Injected: 1",
    "https://instagram.com/p/abc\tinjected",
    "https://instagram.com/p/abc\u0000evil",
    "https://instagram.com@evil.com/p/abc",
    "https://instagram.com:8443/p/abc",
  ];
  for (const badUrl of hostileUrls) {
    assert.throws(
      () => normalizeShareAnalyzeInput({ source_url: badUrl, analysis_id: validAnalysisId }),
      (err: unknown) => err instanceof ShareExtensionSessionError && err.status === 400,
    );
    assert.equal(canonicalSourceURL(badUrl), undefined);
  }

  // NUL bytes in caption or ocr_text must be rejected with 400 before DB/provider use
  assert.throws(
    () => normalizeShareAnalyzeInput({
      source_url: "https://instagram.com/p/abc",
      caption: "Great ramen\u0000injected",
      analysis_id: validAnalysisId,
    }),
    (err: unknown) => err instanceof ShareExtensionSessionError && err.status === 400,
  );
  assert.throws(
    () => normalizeShareAnalyzeInput({
      source_url: "https://instagram.com/p/abc",
      ocr_text: "Menu\u0000byte",
      analysis_id: validAnalysisId,
    }),
    (err: unknown) => err instanceof ShareExtensionSessionError && err.status === 400,
  );

  // Pre-DB token format guard rejects malformed tokens with 401 and 0 DB queries
  let dbCalls = 0;
  const store = new ShareExtensionSessionStore({
    query: async () => { dbCalls += 1; return { rows: [] }; },
    connect: async () => { throw new Error("should not connect"); },
  } as any);
  for (const badToken of ["", "short", "invalid-short-token", "has spaces " + "a".repeat(40), "a".repeat(200)]) {
    assert.equal(isValidShareSessionTokenFormat(badToken), false);
    await assert.rejects(
      () => store.authorize(badToken),
      (err: unknown) => err instanceof ShareExtensionSessionError && err.status === 401,
    );
  }
  assert.equal(dbCalls, 0);
  assert.equal(isValidShareSessionTokenFormat("A".repeat(43)), true);

  // Server header guard enforces the same pre-DB token format regex
  const serverSource = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const tokenGuard = serverSource.slice(
    serverSource.indexOf("function requiredShareExtensionToken"),
    serverSource.indexOf("function requestAnalysisId"),
  );
  assert.match(tokenGuard, /\^\[A-Za-z0-9_-\]\{32,128\}\$/);
});

test("Overlord P0-1 hardening: dish resolution strips XSS, javascript/data URIs, bidi/control chars, and venue/sibling mimicry", () => {
  const semanticResult: SemanticAnalysisResult = {
    status: "ready",
    venues: [
      {
        name: { value: "鼎泰豐", quote: "鼎泰豐 信義店", source: "caption" },
        branch: { value: "信義店", quote: "鼎泰豐 信義店", source: "caption" },
        address: null,
        transport: null,
        dishes: [
          { value: "鼎泰豐", quote: "鼎泰豐", source: "caption" },
          { value: "信義店", quote: "信義店", source: "caption" },
          { value: "鼎泰豐 信義店", quote: "鼎泰豐 信義店", source: "caption" },
          { value: "鼎泰豐信義店", quote: "鼎泰豐信義店", source: "caption" },
          { value: "興波咖啡", quote: "興波咖啡", source: "caption" },
          { value: "<script>alert(1)</script>", quote: "<script>alert(1)</script>", source: "caption" },
          { value: "javascript:alert(1)", quote: "javascript:alert(1)", source: "caption" },
          { value: "data:text/html,evil", quote: "data:text/html,evil", source: "caption" },
          { value: "小籠包\u202eSpoof", quote: "小籠包\u202eSpoof", source: "caption" },
          { value: "排骨炒飯\u0007bell", quote: "排骨炒飯\u0007bell", source: "caption" },
          { value: "小籠包", quote: "必點小籠包", source: "caption" },
          { value: "排骨蛋炒飯", quote: "必點排骨蛋炒飯", source: "caption" },
        ],
        mapStatus: "unverified",
        matches: [],
      },
      {
        name: { value: "興波咖啡", quote: "興波咖啡", source: "caption" },
        branch: null,
        address: null,
        transport: null,
        dishes: [{ value: "卡布奇諾", quote: "卡布奇諾", source: "caption" }],
        mapStatus: "unverified",
        matches: [],
      },
    ],
  };

  const candidates = semanticRecoveryCandidates(semanticResult, "https://instagram.com/p/dishgrief");
  assert.equal(candidates.length, 2);
  assert.deepEqual(candidates[0]?.dishes, ["小籠包", "排骨蛋炒飯"]);
  assert.deepEqual(candidates[1]?.dishes, ["卡布奇諾"]);
});

test("mediaRecoveryTimeoutMs bounds OCR and video semantic analysis and preserves original result on timeout", async () => {
  const htmlWithThumb = `<html><head><meta property="og:image" content="https://cdn.example.com/thumb.jpg" /><meta property="og:description" content="興波咖啡" /></head></html>`;
  const timers: Array<ReturnType<typeof setTimeout>> = [];
  const slowDelay = (ms: number) => new Promise<void>(resolve => {
    const timer = setTimeout(resolve, ms);
    timer.unref?.();
    timers.push(timer);
  });

  try {
    // 1. Thumbnail OCR finishes fast, but OCR semantic analysis stalls beyond 50ms budget -> preserves original unverified venue
    const thumbStarted = Date.now();
    const thumbResult = await runSourceSearchRecovery(
      { sourceUrl: "https://www.instagram.com/reel/slow-ocr-analysis/" },
      async () => htmlWithThumb,
      async () => [{ kind: "thumbnail", url: "https://cdn.example.com/thumb.jpg", text: "興波咖啡 忠孝東路二段27號", textSource: "ocr" }],
      {
        includeMediaEvidence: true,
        mediaRecoveryPolicy: "zero_verified_venues",
        mediaRecoveryTimeoutMs: 50,
        sourceDocumentResolver: async url => ({
          html: htmlWithThumb,
          resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved", caption: "興波咖啡" },
        }),
        semanticAnalyzer: async source => {
          if (source.ocrText) {
            await slowDelay(500);
            return { status: "no_place_evidence", venues: [] };
          }
          return {
            status: "ready",
            venues: [{
              name: { value: "興波咖啡", quote: "興波咖啡", source: "caption" },
              branch: null,
              address: null,
              transport: null,
              mapStatus: "unverified",
              matches: [],
            }],
          };
        },
      },
    );
    const thumbElapsedMs = Date.now() - thumbStarted;
    assert.ok(thumbElapsedMs < 350, `thumbnail OCR semantic analysis must respect remaining budget, took ${thumbElapsedMs}ms`);
    assert.equal(thumbResult.semanticStatus, "ready");
    assert.equal(thumbResult.candidates.length, 1);
    assert.equal(thumbResult.candidates[0]?.name, "興波咖啡");

    // 2. Video OCR finishes fast, but video OCR semantic analysis stalls beyond 50ms budget -> bounded & falls back cleanly
    const htmlWithGenericCaption = `<html><head><meta property="og:description" content="Weekend vlog" /></head></html>`;
    const videoStarted = Date.now();
    const videoResult = await runSourceSearchRecovery(
      { sourceUrl: "https://www.instagram.com/reel/slow-video-analysis/" },
      async () => htmlWithGenericCaption,
      async () => [],
      {
        includeMediaEvidence: true,
        mediaRecoveryPolicy: "zero_verified_venues",
        mediaRecoveryTimeoutMs: 50,
        sourceDocumentResolver: async url => ({
          html: htmlWithGenericCaption,
          resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved", caption: "Weekend vlog" },
        }),
        videoVenueRecovery: async () => [{ name: "興波咖啡", timestampSeconds: 3, quote: "興波咖啡 忠孝東路二段27號" }],
        semanticAnalyzer: async source => {
          if (source.ocrText) {
            await slowDelay(500);
          }
          return { status: "no_place_evidence", venues: [] };
        },
      },
    );
    const videoElapsedMs = Date.now() - videoStarted;
    assert.ok(videoElapsedMs < 350, `video OCR semantic analysis must respect remaining budget, took ${videoElapsedMs}ms`);
    assert.equal(videoResult.semanticStatus, "analysis_pending");
    assert.equal(videoResult.receipt.failureReason?.kind, "provider_failure");
  } finally {
    for (const timer of timers) clearTimeout(timer);
  }
});

test("findOwnerAnalysis scopes lookup by owner and matches empty-caption async handoff inputs", async () => {
  const pool = new FakeSharePool();
  const store = new ShareExtensionSessionStore(pool as any);
  const { session: sessionA } = await store.issue("profile-a", "did:privy:a", randomUUID());
  const { session: sessionB } = await store.issue("profile-b", "did:privy:b", randomUUID());
  const analysisId = randomUUID();
  const input = normalizeShareAnalyzeInput({
    source_url: "https://www.instagram.com/reel/empty-caption/",
    caption: "",
    analysis_id: analysisId,
  });
  const hash = shareAnalysisInputHash(input);
  await store.claimAnalysis(sessionA.id, analysisId, hash);
  const payload = { owner_subject: "did:privy:a", candidates: [{ name: "Kissa" }], receipt: { output: "review_candidate" } };
  await store.completeAnalysis(sessionA.id, analysisId, hash, payload);

  const found = await store.findOwnerAnalysis("profile-a", analysisId);
  assert.ok(found);
  assert.equal(found.status, "completed");
  assert.deepEqual(found.response, payload);
  assert.equal(await store.findOwnerAnalysis("profile-b", analysisId), null, "other owner must not read analysis");
  assert.equal(await store.findOwnerAnalysis(sessionB.ownerId, analysisId), null);

  assert.equal(
    shareAnalysisMatchesAsyncInput(found.requestHash, { sourceUrl: "https://instagram.com/reel/empty-caption/" }),
    true,
    "omitted async caption must match empty foreground caption",
  );
  assert.equal(
    shareAnalysisMatchesAsyncInput(found.requestHash, {
      sourceUrl: "https://instagram.com/reel/empty-caption/",
      caption: "Different caption",
    }),
    false,
  );
});
