import assert from "node:assert/strict";
import test from "node:test";
import { boundedHeadResponseText, effectiveMetadataMaxBytes, runSourceSearchRecovery, semanticRecoveryCandidates, sourceMetadataFromHTML, defaultFetchMetadataHTML } from "./sourceSearchWorker.js";
import { AnalysisControlError } from "./analysisUsage.js";
import { analyzeSocialCaption, type SemanticAnalysisResult } from "./socialSemanticExtraction.js";
const caption = "商業午餐\n火山排骨\n📍初泰Pikul  信義象山門市\n📍臺北市信義區信義路五段122號\n (近捷運象山站2號出口)";
const field = (value: string) => ({ value, quote: value, source: "caption" as const });
const extracted: SemanticAnalysisResult = { status: "ready", venues: [{ name: field("初泰Pikul"), branch: field("信義象山門市"), address: field("臺北市信義區信義路五段122號"), transport: field("近捷運象山站2號出口"), mapStatus: "unverified", matches: [] }] };
const input = { sourceUrl: "https://www.instagram.com/p/fixture/", rawText: caption };
const noPublicSearch = async (url: string) => { assert.ok(url.includes("instagram.com"), "must not use regex/public search as venue fallback"); return ""; };
test("complete social caption reaches semantic analysis before any media or regex recovery", async () => {
  const result = await runSourceSearchRecovery(input, noPublicSearch, async () => { throw new Error("unexpected OCR"); }, {
    semanticAnalyzer: async value => { assert.equal(value.caption, caption); assert.equal(value.ocrText, undefined); return structuredClone(extracted); },
    videoVenueRecovery: async () => { throw new Error("unexpected video"); },
  });
  assert.equal(result.candidates.length, 1);
  assert.equal(result.candidates[0].evidence[0], `Source URL: ${input.sourceUrl}`);
  assert.equal(result.candidates[0].name, "初泰Pikul 信義象山門市");
  assert.equal(result.candidates[0].latitude, undefined);
  assert.deepEqual(result.queries, []);
  assert.ok(result.candidates[0].evidence.some(line => line.includes("近捷運象山站2號出口")));
});
test("AI outage preserves source, never regex guesses or unnecessary media", async () => {
  let calls = 0;
  const result = await runSourceSearchRecovery(input, noPublicSearch, async () => { calls++; return []; }, {
    semanticAnalyzer: async () => ({ status: "analysis_pending", venues: [] }),
  });
  assert.equal(calls, 0); assert.deepEqual(result.candidates, []); assert.deepEqual(result.searchResults, []);
  assert.equal(result.receipt.output, "source_only_clue"); assert.match(result.receipt.nextBestClue, /pending/);
  assert.ok(result.errors.length > 0, "failed analysis cannot be cached as successful");
});
test("OCR supplements insufficient text through same analyzer; failures preserve earlier extraction", async () => {
  let calls = 0; const partial = structuredClone(extracted); partial.venues[0].address = null;
  const result = await runSourceSearchRecovery(input,
    async () => '<meta property="og:image" content="https://example.com/cover.jpg">',
    async metadata => { assert.equal(metadata.videoURL, undefined); return [{ kind: "thumbnail", url: metadata.imageURL!, text: "visible address", textSource: "ocr" }]; }, {
      semanticAnalyzer: async value => { if (++calls === 1) return partial; assert.equal(value.ocrText, "visible address"); return { status: "analysis_pending", venues: [] }; },
    });
  assert.equal(calls, 2); assert.equal(result.candidates[0].name, "初泰Pikul 信義象山門市"); assert.equal(result.candidates[0].latitude, undefined);
});
test("ambiguous Maps alternatives stay separate and conflicts retain source identity", () => {
  const result = structuredClone(extracted); result.venues[0].mapStatus = "ambiguous";
  result.venues[0].matches = ["A", "B"].map(id => ({ id, name: `初泰Pikul ${id}`, address: `地址${id}`, latitude: 25, longitude: 121 }));
  const candidates = semanticRecoveryCandidates(result, input.sourceUrl);
  assert.deepEqual(candidates.map(row => row.placeId), ["A", "B"]);
  assert.ok(candidates.every(row => row.evidence[0] === `Source URL: ${input.sourceUrl}`));
  assert.ok(candidates.every(row => row.missingInfo.includes("Choose the correct map candidate")));
  result.venues[0].mapStatus = "conflict";
  const conflict = semanticRecoveryCandidates(result, input.sourceUrl)[0]; assert.equal(conflict.name, "初泰Pikul 信義象山門市"); assert.equal(conflict.latitude, undefined);
  assert.ok(conflict.evidence.some(line => line.includes("地址B")));
  assert.equal(conflict.evidence[0], `Source URL: ${input.sourceUrl}`);
});
test("budget controls cannot fall through to heuristics", async () => {
  await assert.rejects(runSourceSearchRecovery(input, noPublicSearch, async () => [], {
    semanticAnalyzer: async () => { throw new AnalysisControlError(429, "analysis_budget", "budget exhausted"); },
  }), AnalysisControlError);
});
test("full embedded caption wins over teaser with paragraph boundaries intact", () => {
  const full = "開始\n" + "上下文。".repeat(650) + "\n" + caption + "\n結尾";
  assert.equal(sourceMetadataFromHTML(`<meta property="og:description" content="teaser"><script>{"shortcode":"fixture","caption":{"text":${JSON.stringify(full)}}}</script>`, input.sourceUrl).description, full);
});

test("oversized social documents preserve only a complete bounded metadata head", async () => {
  const head = '<head><meta property="og:description" content="Fixture Cafe&#10;1 Main Street"></head>';
  const html = await defaultFetchMetadataHTML("https://www.instagram.com/p/oversize-semantic-head/", 1000,
    async () => new Response(head + '<script>{"caption":"incomplete' + "x".repeat(2000), { headers: { "content-length": "5000" } }));
  assert.equal(html, head, "partial body caption must never become evidence");
  assert.equal(sourceMetadataFromHTML(html, input.sourceUrl).description, "Fixture Cafe\n1 Main Street");
  await assert.rejects(defaultFetchMetadataHTML("https://www.instagram.com/p/oversize-semantic-no-head/", 1000,
    async () => new Response('<head><meta property="og:description" content="' + "x".repeat(2000))), /Response too large/);
});

test("queued Threads sources use semantic recovery and cannot fall back to venue guesses", async () => {
  for (const host of ["www.threads.net", "www.threads.com"]) {
    let calls = 0;
    const result = await runSourceSearchRecovery({ ...input, sourceUrl: `https://${host}/@savvy/post/fixture` },
      async () => "", async () => { throw new Error("no OCR during outage"); }, {
        semanticAnalyzer: async value => { calls++; assert.equal(value.caption, caption); return { status: "analysis_pending", venues: [] }; },
      });
    assert.equal(calls, 1); assert.deepEqual(result.candidates, []); assert.deepEqual(result.queries, []);
  }
});

test("generated capture titles and legacy unscoped captions are not original evidence", async () => {
  let fetched = 0;
  await runSourceSearchRecovery({ ...input, title: "Earlier guessed restaurant" }, async () => { fetched++; return ""; }, async () => [], {
    persistedSourceResolution: { original_url: input.sourceUrl, resolved_url: input.sourceUrl, redirect_chain: [input.sourceUrl], status: "resolved", caption: "Earlier unrelated embedded caption" },
    semanticAnalyzer: async value => { assert.equal(value.caption, caption); return structuredClone(extracted); },
  });
  assert.equal(fetched, 1);
});

test("embedded captions must belong to the requested social post", () => {
  const item = (id: string, text: string) => ({ shortcode: id, caption: { text } });
  const html = `<meta property="og:description" content="page description"><script>${JSON.stringify({ recommendations: [item("other", "Unrelated venue")], target: item("fixture", caption) })}</script>`;
  assert.equal(sourceMetadataFromHTML(html, input.sourceUrl).description, caption);
  assert.equal(sourceMetadataFromHTML(html, "https://example.com/post/fixture").description, "page description");
  assert.equal(sourceMetadataFromHTML(html, "https://instagram.com/p/missing/").description, "page description");
  const conflicting = `<meta property="og:description" content="page description"><script>${JSON.stringify([item("fixture", caption), item("fixture", "Conflicting caption")])}</script>`;
  assert.equal(sourceMetadataFromHTML(conflicting, input.sourceUrl).description, "page description");
  const unknown = '<meta property="og:description" content="page description"><script>{"caption":{"text":"Unbound venue"}}</script>';
  assert.equal(sourceMetadataFromHTML(unknown, input.sourceUrl).description, "page description");
});


test("OCR empty or omitted venues cannot erase a grounded caption candidate", async () => {
  const partial = structuredClone(extracted); partial.venues[0].address = null;
  for (const next of [{ status: "no_place_evidence" as const, venues: [] }, { status: "ready" as const, venues: [] }, extracted]) {
    let calls = 0;
    const result = await runSourceSearchRecovery(input,
      async () => '<meta property="og:image" content="https://example.com/cover.jpg">',
      async metadata => [{ kind: "thumbnail", url: metadata.imageURL!, text: "visible address", textSource: "ocr" }], {
        semanticAnalyzer: async () => ++calls === 1 ? partial : structuredClone(next),
        videoVenueRecovery: async () => { throw new Error("existing caption venue must prevent video recovery"); },
      });
    assert.equal(calls, 2); assert.equal(result.candidates[0].name, "初泰Pikul 信義象山門市");
    assert.equal(result.candidates[0].latitude, undefined);
    if (next === extracted) assert.equal(result.candidates[0].address, "臺北市信義區信義路五段122號");
  }
});

test("a unique specific name-and-branch match without a source address becomes a confirmable coordinate candidate", async () => {
  const original = structuredClone(extracted); original.venues[0].address = null;
  const { mapStatus, matches, ...fields } = original.venues[0];
  const result = await analyzeSocialCaption({ caption }, {
    extract: async () => ({ venues: [fields] }),
    search: async () => ["初泰Pikul 信義象山門市", "Unrelated venue"].map((name, i) => ({ id: String(i), name, address: "Provider address", latitude: 25, longitude: 121 })),
  });
  const candidate = semanticRecoveryCandidates(result, input.sourceUrl)[0];
  assert.equal(candidate.latitude, 25); assert.equal(candidate.longitude, 121);
  assert.equal(candidate.placeId, "0");
  assert.equal(candidate.name, "初泰Pikul 信義象山門市");
  assert.deepEqual(candidate.missingInfo, ["User confirmation before saving as Map Stamp"]);
});


test("legacy merged raw text is excluded when persisted source provenance is absent", async () => {
  const result = await runSourceSearchRecovery({ ...input, rawText: "Generated guess", semanticSourceText: null },
    async () => '<meta property="og:description" content="Actual original caption">', async () => [], {
      semanticAnalyzer: async value => { assert.equal(value.caption, "Actual original caption"); return { status: "no_place_evidence", venues: [] }; },
      videoVenueRecovery: async () => [],
    });
  assert.equal(result.semanticStatus, "no_place_evidence"); assert.deepEqual(result.errors, []);
  assert.deepEqual(result.candidates, []); assert.ok(!result.receipt.missing.includes("Analysis pending"));
});


test("Google identity and types propagate only from matched or ambiguous provider alternatives", () => {
  for (const status of ["matched", "ambiguous", "unverified", "conflict"] as const) {
    const result = structuredClone(extracted); result.venues[0].mapStatus = status;
    result.venues[0].matches = [{ id: "real-google-id", name: "初泰Pikul 信義象山門市", address: "臺北市信義區信義路五段122號",
      latitude: 25, longitude: 121, types: ["restaurant", "food"] }];
    const candidate = semanticRecoveryCandidates(result, input.sourceUrl)[0];
    assert.equal(candidate.evidence[0], `Source URL: ${input.sourceUrl}`);
    if (status === "matched" || status === "ambiguous") {
      assert.equal(candidate.placeId, "real-google-id"); assert.deepEqual(candidate.types, ["restaurant", "food"]);
      assert.equal(candidate.latitude, 25); assert.equal(candidate.longitude, 121);
    } else {
      assert.equal(candidate.placeId, undefined); assert.equal(candidate.types, undefined);
      assert.equal(candidate.latitude, undefined); assert.equal(candidate.longitude, undefined);
    }
  }
});

test("HTML metadata entities are decoded before grounding without changing JSON caption text", async () => {
  const html = '<meta property="og:title" content="A&amp;W"><meta property="og:description" content="Joe&#39;s&#10;1 Main Street&#10;A&amp;W">';
  const metadata = sourceMetadataFromHTML(html, input.sourceUrl);
  assert.equal(metadata.title, "A&W"); assert.equal(metadata.description, "Joe's\n1 Main Street\nA&W");
  await runSourceSearchRecovery({ sourceUrl: input.sourceUrl }, async () => html, async () => [], {
    semanticAnalyzer: async value => {
      assert.ok(value.caption.includes("Joe's\n1 Main Street\nA&W"));
      return { status: "no_place_evidence", venues: [] };
    }, includeMediaEvidence: false,
  });
  const literal = 'Literal &amp;W';
  assert.equal(sourceMetadataFromHTML(html + `<script>{"shortcode":"fixture","caption":{"text":${JSON.stringify(literal)}}}</script>`, input.sourceUrl).description, literal);
  assert.equal(sourceMetadataFromHTML('<meta property="og:description" content="Joe&#99999999;s">').description, "Joe\uFFFDs");
});

test("unavailable URL-only sources stay pending with their source failure and no empty semantic calls", async () => {
  for (const [status, reason] of [["blocked_login", "login_required"], ["expired", "expired"], ["opaque_unresolved", "unresolved_source"], ["resolved", "caption_missing"]] as const) {
    const result = await runSourceSearchRecovery({ sourceUrl: input.sourceUrl, rawText: input.sourceUrl }, noPublicSearch, async () => [], {
      sourceDocumentResolver: async () => ({ html: "", resolution: { originalURL: input.sourceUrl, resolvedURL: input.sourceUrl, redirectChain: [input.sourceUrl], status } }),
      semanticAnalyzer: async () => { throw new Error("Empty unavailable text must not be reported as analyzed"); },
      videoVenueRecovery: async () => [],
    });
    assert.equal(result.semanticStatus, "analysis_pending"); assert.ok(result.errors.length);
    assert.deepEqual(result.receipt.failureReason, { kind: "insufficient_source", reason });
    assert.deepEqual(result.receipt.tried, []); assert.deepEqual(result.candidates, []);
  }
  const captured = await runSourceSearchRecovery(input, noPublicSearch, async () => [], {
    sourceDocumentResolver: async () => ({ html: "", resolution: { originalURL: input.sourceUrl, resolvedURL: input.sourceUrl, redirectChain: [input.sourceUrl], status: "blocked_login" } }),
    semanticAnalyzer: async value => { assert.equal(value.caption, caption); return structuredClone(extracted); },
  });
  assert.equal(captured.semanticStatus, "ready", "actual captured text remains usable behind a login wall");
});

test("semantic identity survives canonical Maps names and requires explicit source address", () => {
  const result = structuredClone(extracted);
  const source = { name: "初泰Pikul", branch: "信義象山門市", address: "臺北市信義區信義路五段122號" };
  assert.deepEqual(semanticRecoveryCandidates(result, input.sourceUrl)[0].semanticSource, source);
  result.venues[0].mapStatus = "matched";
  result.venues[0].matches = [{ id: "pikul", name: "初泰 信義店", address: "110台灣台北市信義區信義路五段122號", latitude: 25, longitude: 121 }];
  const verified = semanticRecoveryCandidates(result, input.sourceUrl)[0];
  assert.equal(verified.name, "初泰 信義店"); assert.deepEqual(verified.semanticSource, source);
  result.venues[0].address = null;
  assert.equal(semanticRecoveryCandidates(result, input.sourceUrl)[0].semanticSource, undefined);
});

test("source transport outage stays a source provider failure while captured text remains usable", async () => {
  const resolver = async () => { throw new Error("DNS or HTTP outage"); };
  const empty = await runSourceSearchRecovery({ sourceUrl: input.sourceUrl }, noPublicSearch, async () => [], {
    sourceDocumentResolver: resolver,
    semanticAnalyzer: async () => { throw new Error("Empty source must not invoke semantic analysis"); },
  });
  assert.equal(empty.semanticStatus, "analysis_pending"); assert.deepEqual(empty.candidates, []);
  assert.deepEqual(empty.receipt.failureReason, { kind: "provider_failure", stage: "source" });
  const captured = await runSourceSearchRecovery(input, noPublicSearch, async () => [], {
    sourceDocumentResolver: resolver,
    semanticAnalyzer: async value => { assert.equal(value.caption, caption); return structuredClone(extracted); },
  });
  assert.equal(captured.semanticStatus, "ready"); assert.equal(captured.candidates.length, 1);
  assert.equal(captured.receipt.failureReason, undefined);
  assert.deepEqual(captured.errors, [], "nonfatal metadata outage cannot block successful successor persistence");
  const emptyAnalysis = await runSourceSearchRecovery(input, noPublicSearch, async () => [], {
    sourceDocumentResolver: resolver, includeMediaEvidence: false,
    semanticAnalyzer: async () => ({ status: "no_place_evidence", venues: [] }),
  });
  assert.equal(emptyAnalysis.semanticStatus, "no_place_evidence");
  assert.deepEqual(emptyAnalysis.errors, [], "completed empty analysis also clears its own pending marker");
});

test("oversized source recovery retains input failure instead of claiming provider outage", async () => {
  const result = await runSourceSearchRecovery({ ...input, rawText: "x".repeat(20_001) }, async () => "", async () => [], { includeMediaEvidence: false });
  assert.equal(result.semanticStatus, "analysis_pending");
  assert.deepEqual(result.receipt.failureReason, { kind: "insufficient_source", reason: "source_out_of_bounds" });
  assert.deepEqual(result.candidates, []);
  assert.match(result.receipt.nextBestClue!, /shorter/);
});

test("optional OCR outage does not block a grounded caption successor", async () => {
  const partial = structuredClone(extracted); partial.venues[0].address = null;
  const result = await runSourceSearchRecovery(input,
    async () => '<meta property="og:image" content="https://example.com/cover.jpg">',
    async () => { throw new Error("Synthetic optional OCR outage"); },
    { semanticAnalyzer: async () => partial });
  assert.equal(result.semanticStatus, "ready"); assert.equal(result.candidates.length, 1);
  assert.equal(result.candidates[0].name, "初泰Pikul 信義象山門市");
  assert.equal(result.candidates[0].latitude, undefined);
  assert.deepEqual(result.errors, [], "successful caption result may supersede its pending source");
});

 test("name-only provider ambiguity remains an unresolved source identity", () => {
  const result = structuredClone(extracted); result.venues[0].address = null;
  result.venues[0].mapStatus = "ambiguous";
  result.venues[0].matches = ["a", "b"].map(id => ({ id, name: "初泰Pikul", address: `${id} Road`, latitude: 25, longitude: 121 }));
  const candidates = semanticRecoveryCandidates(result, input.sourceUrl);
  assert.equal(candidates.length, 1); assert.equal(candidates[0].address, "");
  assert.equal(candidates[0].latitude, undefined); assert.equal(candidates[0].placeId, undefined);
  assert.equal(candidates[0].evidence.filter(line => line.startsWith("Conflicting map alternative:")).length, 2);
});
test("empty caption analysis with failed media recovery remains actionable pending", async () => {
  for (const failedStage of ["ocr", "video"]) {
    const result = await runSourceSearchRecovery(input,
      async () => '<meta property="og:image" content="https://example.com/cover.jpg">',
      async () => { if (failedStage === "ocr") throw new Error("Synthetic OCR failure"); return []; }, {
        semanticAnalyzer: async () => ({ status: "no_place_evidence", venues: [] }),
        videoVenueRecovery: async () => { if (failedStage === "video") throw new Error("Synthetic video failure"); return []; },
      });
    assert.equal(result.semanticStatus, "analysis_pending");
    assert.deepEqual(result.receipt.failureReason, { kind: "provider_failure", stage: "media" });
    assert.ok(result.receipt.missing.includes("Analysis pending"));
    assert.match(result.receipt.nextBestClue, /pending/); assert.deepEqual(result.candidates, []);
  }
});

test("generic platform shells are not caption evidence; real source text still works", async () => {
  for (const title of [
    "Instagram",
    "TikTok",
    "TikTok - Make Your Day",
    "TikTok – Make Your Day",
    "TikTok — Make Your Day",
    "TikTok | Make Your Day",
    "  tiktok - make your day  ",
    "Threads",
    "小紅書",
    "\n Instagram \n",
  ]) {
    let calls = 0;
    const options = { semanticAnalyzer: async (value: { caption: string }) => {
      calls++; assert.equal(value.caption, "A quiet walk");
      return { status: "no_place_evidence" as const, venues: [] };
    }, videoVenueRecovery: async () => [] };
    const shell = await runSourceSearchRecovery({ sourceUrl: input.sourceUrl }, async () => `<title>${title}</title>`, async () => [], options);
    assert.equal(shell.semanticStatus, "analysis_pending", `expected shell title "${title}" to stay analysis_pending`);
    assert.equal(calls, 0, `expected shell title "${title}" not to invoke Gemini`);
    const described = await runSourceSearchRecovery({ sourceUrl: input.sourceUrl }, async () => `<title>${title}</title><meta property="og:description" content="A quiet walk">`, async () => [], options);
    assert.equal(described.semanticStatus, "no_place_evidence"); assert.equal(calls, 1);
  }

  // Real TikTok title containing venue info must still pass through to Gemini
  let realTitleCalls = 0;
  const realTitle = await runSourceSearchRecovery(
    { sourceUrl: "https://www.tiktok.com/@koji/photo/7650052642089225493" },
    async () => "<title>TikTok - Best Ramen in Shibuya</title>",
    async () => [],
    {
      semanticAnalyzer: async (value) => {
        realTitleCalls += 1;
        assert.equal(value.caption, "TikTok - Best Ramen in Shibuya");
        return { status: "no_place_evidence" as const, venues: [] };
      },
      videoVenueRecovery: async () => [],
    },
  );
  assert.equal(realTitle.semanticStatus, "no_place_evidence");
  assert.equal(realTitleCalls, 1);
});

// User report 2026-09-20: no venue for this public Reel. Only the minimum
// public venue fields are retained; creator identity/tracking token are omitted.
test("reported Instagram Reel preserves D.A ONE and its address across tracking URL forms", async () => {
  const source = "🏠：D.A ONE\n📬：臺北市信義區西村里松壽路20號二樓";
  for (const suffix of ["", "?stkn=redacted", "?igsh=redacted"]) {
    const result = await runSourceSearchRecovery({ sourceUrl: `https://www.instagram.com/reel/DYrOEFQRyZP/${suffix}` },
      async () => `<meta property="og:description" content="${source}">`, async () => [], {
        includeMediaEvidence: false,
        semanticAnalyzer: value => analyzeSocialCaption(value, {
          extract: async () => ({ venues: [{ name: field("D.A ONE"), branch: null, address: field("臺北市信義區西村里松壽路20號二樓"), transport: null }] }),
          search: async () => [],
        }),
      });
    assert.equal(result.candidates[0]?.name, "D.A ONE");
    assert.equal(result.candidates[0]?.address, "臺北市信義區西村里松壽路20號二樓");
    assert.equal(result.candidates[0]?.latitude, undefined, "extraction is not map verification");
    assert.ok(result.candidates[0]?.missingInfo.includes("User confirmation before saving as Map Stamp"));
  }
});

test("readable non-place Reel reports no place evidence instead of telling user to confirm nothing", async () => {
  const result = await runSourceSearchRecovery({ sourceUrl: input.sourceUrl },
    async () => '<meta property="og:description" content="今天分享三款甜點">', async () => [], {
      includeMediaEvidence: false, semanticAnalyzer: async () => ({ status: "no_place_evidence", venues: [] }),
    });
  assert.deepEqual(result.receipt.failureReason, { kind: "insufficient_source", reason: "no_place_evidence" });
  assert.match(result.receipt.nextBestClue, /caption|screenshot|map link/i);
});

test("social link families preserve captured evidence when public pages require login", async () => {
  const urls = ["https://www.instagram.com/p/fixture/", "https://www.instagram.com/reel/fixture/", "https://www.instagram.com/share/reel/fixture/",
    "https://www.threads.com/@fixture/post/fixture", "https://www.tiktok.com/@fixture/video/123456789", "https://vm.tiktok.com/fixture/",
    "https://www.xiaohongshu.com/explore/fixture", "https://xhslink.com/fixture", "https://v.douyin.com/fixture/", "https://www.dianping.com/shop/fixture"];
  for (const sourceUrl of urls) {
    const resolver = async () => ({ html: "", resolution: { originalURL: sourceUrl, resolvedURL: sourceUrl, redirectChain: [sourceUrl], status: "blocked_login" as const } });
    const options = { includeMediaEvidence: false, sourceDocumentResolver: resolver, semanticAnalyzer: async () => structuredClone(extracted) };
    const unavailable = await runSourceSearchRecovery({ sourceUrl }, async () => "", async () => [], options);
    assert.deepEqual(unavailable.receipt.failureReason, { kind: "insufficient_source", reason: "login_required" }, sourceUrl);
    assert.equal(unavailable.candidates.length, 0);
    const captured = await runSourceSearchRecovery({ sourceUrl, semanticSourceText: caption }, async () => "", async () => [], options);
    assert.equal(captured.candidates[0]?.name, "初泰Pikul 信義象山門市", sourceUrl);
  }
});


test("retained caption candidates retain their own fingerprint when OCR is discarded", async () => {
  let calls = 0;
  const original = structuredClone(extracted);
  original.extractionKey = "a".repeat(64);
  original.venues.push({ ...structuredClone(original.venues[0]), name: field("Bakery"), address: null });
  const output = await runSourceSearchRecovery(input,
    async () => '<meta property="og:image" content="https://example.invalid/thumb.jpg">',
    async metadata => [{ kind: "thumbnail", url: metadata.imageURL!, text: "visible address", textSource: "ocr" }], {
      semanticAnalyzer: async source => {
        calls++;
        return source.ocrText ? { status: "no_place_evidence", venues: [], extractionKey: "b".repeat(64) } : original;
      },
    });
  assert.equal(calls,2);
  assert.equal(output.candidates.length,2);
  assert.equal(output.semanticInputKey,original.extractionKey);
});

test("large Threads SSR pages (>512 KB) retain script caption past >20k unrelated JSON nodes", async () => {
  const threadsURL = "https://www.threads.com/@savvysave_/post/DgxAOFEj1e1";
  const threadsCaption = "《圓山站｜大龍峒在地吃這 6 家》\n01 重慶豆漿程｜重慶北路三段335巷32號\n02 大龍峒肉羹｜重慶北路三段297號";
  const head = '<head><meta property="og:title" content="Savvy (@savvysave_) on Threads"></head>';
  // Simulate >20,000 unrelated JSON nodes & >550 KB before the post script.
  const noiseItems = Array.from({ length: 22_000 }, (_, i) => ({ k: i }));
  const noiseScript = `<script type="application/json">${JSON.stringify({ relay: noiseItems })}</script>`;
  const postScript = `<script type="application/json">${JSON.stringify({ code: "DgxAOFEj1e1", caption: { text: threadsCaption } })}</script>`;
  const padding = "<!--" + "p".repeat(350_000) + "-->";
  const fullHtml = `${head}<body>${noiseScript}${padding}${postScript}</body>`;
  assert.ok(Buffer.byteLength(fullHtml, "utf8") > 550_000, "fixture must exceed legacy 512 KB limit");

  const defaultCap = effectiveMetadataMaxBytes(new URL(threadsURL));
  assert.equal(defaultCap, 2_000_000, "social pages must use the 2 MB default cap");
  assert.equal(effectiveMetadataMaxBytes(new URL(threadsURL), 1000), 1000, "explicit caller cap must be preserved");
  assert.equal(effectiveMetadataMaxBytes(new URL("https://example.com/article")), 512_000, "non-social pages retain 512 KB cap");

  const fetched = await boundedHeadResponseText(
    new Response(fullHtml, { status: 200, headers: { "content-type": "text/html; charset=utf-8" } }),
    defaultCap,
    true,
  );
  assert.ok(fetched.includes("DgxAOFEj1e1"), "default social cap must preserve body scripts past 512 KB");
  const metadata = sourceMetadataFromHTML(fetched, threadsURL);
  assert.equal(metadata.description, threadsCaption);

  // Adversarial unclosed `<script>` and `<meta ` ReDoS check (30k unclosed tags = 420 KB must complete in <100 ms).
  const unclosedHTML = "<meta ".repeat(30_000) + "<script>".repeat(30_000);
  const t0 = performance.now();
  const adversarialMeta = sourceMetadataFromHTML(unclosedHTML, threadsURL);
  const elapsedMs = performance.now() - t0;
  assert.equal(adversarialMeta.description, undefined);
  assert.ok(elapsedMs < 100, `unclosed script/meta scan took ${elapsedMs.toFixed(1)}ms`);
});

test("URL-less OCR/rawText captures route through semantic extraction instead of DuckDuckGo", async () => {
  const ocrCaption = "huhgry — Circum- — 這家是Circum-，分享給你。\n午間套餐 NT$2,880 / 套";
  let semanticCalls = 0;
  const output = await runSourceSearchRecovery(
    { rawText: ocrCaption },
    noPublicSearch,
    async () => [],
    {
      includeMediaEvidence: false,
      semanticAnalyzer: async source => {
        semanticCalls += 1;
        assert.equal(source.caption, ocrCaption);
        return {
          status: "ready",
          venues: [{
            name: field("Circum-"),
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
  assert.equal(semanticCalls, 1);
  assert.equal(output.receipt.input, "text");
  assert.equal(output.candidates.length, 1);
  assert.equal(output.candidates[0]?.name, "Circum-");
  assert.ok(!output.candidates[0]?.evidence.some(line => line.startsWith("Source URL:")), "URL-less capture must not emit empty Source URL line");
});

test("HTML script and meta scanners preserve UTF-16 offsets across length-expanding Unicode like Turkish İ", () => {
  const threadsURL = "https://www.threads.com/@food/post/DTestUnicodeOffset1";
  const caption = "İstanbul Karaköy Güllüoğlu baklava stop";
  const html = [
    "<html><head>",
    "<title>İstanbul &amp; İzmir Café Guide</title>",
    `<meta property="og:title" content="İstanbul Guide">`,
    `<meta property="og:description" content="Fallback meta summary">`,
    "</head><body>",
    `<SCRIPT type="application/json">{"post":{"code":"DTestUnicodeOffset1","caption":{"text":${JSON.stringify(caption)}}}}</SCRIPT>`,
    "</body></html>",
  ].join("");
  const meta = sourceMetadataFromHTML(html, threadsURL);
  assert.equal(meta.title, "İstanbul Guide");
  assert.equal(meta.description, caption);
});

test("HTML script scanner stays O(N) across 1.5 MB of unrelated closed script tags", () => {
  const threadsURL = "https://www.threads.com/@food/post/DLinearScanID99";
  const manyScripts = "<script>{}</script>".repeat(80_000); // ~1.52 MB

  const tAbsent = performance.now();
  const absentMeta = sourceMetadataFromHTML(manyScripts, threadsURL);
  const absentMs = performance.now() - tAbsent;
  assert.equal(absentMeta.description, undefined);
  assert.ok(absentMs < 150, `absent-ID script scan took ${absentMs.toFixed(1)}ms`);

  const trailingScript = `<script type="application/json">{"code":"DLinearScanID99","caption":{"text":"Trailing Match Cafe"}}</script>`;
  const tTrailing = performance.now();
  const trailingMeta = sourceMetadataFromHTML(manyScripts + trailingScript, threadsURL);
  const trailingMs = performance.now() - tTrailing;
  assert.equal(trailingMeta.description, "Trailing Match Cafe");
  assert.ok(trailingMs < 150, `trailing-ID script scan took ${trailingMs.toFixed(1)}ms`);
});
