import assert from "node:assert/strict";
import test from "node:test";
import {
  buildCandidateQuickFacts,
  buildDeliveryLinks,
  buildSuggestedActions,
  classifyVenueUrl,
  extractBookingUrlFromText,
  extractTextPriceHint,
  formatPlacesPriceRange,
  sanitizeHttpsUrl,
  sanitizePhoneNumber,
} from "./shareQuickFacts.js";
import { semanticRecoveryCandidates, runSourceSearchRecovery } from "./sourceSearchWorker.js";
import { applyAlreadySavedToCandidates, shareExtensionAnalysisResponse } from "./shareExtensionSessions.js";
import type { SemanticAnalysisResult, SemanticMapPlace } from "./socialSemanticExtraction.js";

test("URL and phone sanitization reject unsafe schemes, credentials, IPs, social hosts, and malformed phones", () => {
  assert.equal(sanitizeHttpsUrl("https://simplekaffa.com/menu"), "https://simplekaffa.com/menu");
  for (const bad of [
    "http://simplekaffa.com/menu",
    "javascript:alert(1)",
    "file:///etc/passwd",
    "https://user:pass@simplekaffa.com",
    "https://127.0.0.1/admin",
    "https://localhost/test",
    "not a url",
  ]) {
    assert.equal(sanitizeHttpsUrl(bad), undefined, bad);
  }

  assert.deepEqual(classifyVenueUrl("https://inline.app/booking/abc"), {
    kind: "booking",
    url: "https://inline.app/booking/abc",
    provider: "inline",
  });
  assert.deepEqual(classifyVenueUrl("https://www.tablecheck.com/en/shops/demo/reserve"), {
    kind: "booking",
    url: "https://www.tablecheck.com/en/shops/demo/reserve",
    provider: "tablecheck",
  });
  assert.deepEqual(classifyVenueUrl("https://www.opentable.co.uk/r/demo"), {
    kind: "booking",
    url: "https://www.opentable.co.uk/r/demo",
    provider: "opentable",
  });
  for (const social of [
    "https://www.instagram.com/demo/",
    "https://www.facebook.com/demo",
    "https://www.threads.net/@demo",
    "https://www.tiktok.com/@demo",
    "https://x.com/demo",
  ]) {
    assert.equal(classifyVenueUrl(social), undefined, `social host excluded: ${social}`);
  }
  assert.deepEqual(classifyVenueUrl("https://www.dintaifung.com.tw/"), {
    kind: "website",
    url: "https://www.dintaifung.com.tw/",
  });

  assert.equal(sanitizePhoneNumber("02 5550 0199"), "02 5550 0199");
  assert.equal(sanitizePhoneNumber("+1 555-010-2345"), "+1 555-010-2345");
  for (const badPhone of ["123", "tel:555-0199", "02-5550-0199;ext=1", ""]) {
    assert.equal(sanitizePhoneNumber(badPhone), undefined, badPhone);
  }
});

test("text price extraction handles screenshot OCR min-spend, currency symbols, and caption fallback", () => {
  assert.deepEqual(
    extractTextPriceHint({
      ocrText: "拿鐵 NT$180\n低消一杯飲品",
      caption: "超好喝咖啡",
    }),
    {
      priceSummary: "NT$180 · 低消 一杯飲品",
      priceSource: "screenshot",
      minSpend: "低消 一杯飲品",
    },
  );
  assert.deepEqual(
    extractTextPriceHint({
      caption: "東京燒肉套餐 ¥24000 起",
    }),
    {
      priceSummary: "¥24000",
      priceSource: "caption",
    },
  );
  assert.deepEqual(
    extractTextPriceHint({
      caption: "拉麵 $290",
    }),
    {
      priceSummary: "$290",
      priceSource: "caption",
    },
  );
  assert.equal(
    formatPlacesPriceRange({ startPrice: { currencyCode: "TWD", units: "200" }, endPrice: { currencyCode: "TWD", units: "400" } }),
    "TWD 200–400",
  );
  assert.equal(
    formatPlacesPriceRange({ startPrice: { currencyCode: "JPY", units: "10000" } }),
    "JPY 10000+",
  );
  assert.deepEqual(
    extractBookingUrlFromText("訂位連結 https://inline.app/booking/janji 記得提早"),
    { url: "https://inline.app/booking/janji", provider: "inline" },
  );
});

test("delivery links apply only to food/cafe/bar venues with delivery !== false and vary by Taiwan/Asia market", () => {
  const taipeiHotpot: SemanticMapPlace = {
    id: "ChIJ_janji",
    name: "詹記麻辣火鍋 敦南店",
    address: "106台灣臺北市大安區臥龍里敦化南路二段206號",
    latitude: 25.026,
    longitude: 121.549,
    types: ["restaurant", "hot_pot_restaurant"],
    details: { delivery: true },
  };
  const twLinks = buildDeliveryLinks(taipeiHotpot.name, taipeiHotpot);
  assert.equal(twLinks?.length, 2);
  assert.deepEqual(twLinks?.map(link => link.provider), ["ubereats", "foodpanda"]);
  assert.ok(twLinks?.every(link => link.url.startsWith("https://")));

  const nycCafe: SemanticMapPlace = {
    id: "ChIJ_nyc",
    name: "Blue Bottle",
    address: "1 Main St, New York, NY, USA",
    latitude: 40.7128,
    longitude: -74.006,
    types: ["cafe"],
  };
  const usLinks = buildDeliveryLinks(nycCafe.name, nycCafe);
  assert.deepEqual(usLinks?.map(link => link.provider), ["ubereats"]);

  assert.equal(buildDeliveryLinks("No Delivery", { ...taipeiHotpot, details: { delivery: false } }), undefined);
  assert.equal(buildDeliveryLinks("National Museum", { ...taipeiHotpot, types: ["museum", "tourist_attraction"] }), undefined);
});

test("suggestedActions enforces max 3, priority order, and NEVER emits draft_day_plan", () => {
  assert.deepEqual(buildSuggestedActions({ hasCandidates: false }), ["save_source"]);
  assert.deepEqual(buildSuggestedActions({ hasCandidates: true }), ["save_review"]);

  const allThree = buildSuggestedActions({
    hasCandidates: true,
    quickFacts: {
      bookingUrl: "https://inline.app/booking/demo",
      bookingProvider: "inline",
      phoneNumber: "02 5550 0199",
      deliveryLinks: [{ provider: "ubereats", url: "https://www.ubereats.com/search?q=demo" }],
    },
  });
  assert.deepEqual(allThree, ["save_review", "open_booking", "call_place"]);
  assert.equal(allThree.length, 3);

  const reservableWithMaps = buildSuggestedActions({
    hasCandidates: true,
    quickFacts: {
      reservable: true,
      mapsUrl: "https://maps.google.com/?cid=123",
      deliveryLinks: [{ provider: "ubereats", url: "https://www.ubereats.com/search?q=demo" }],
    },
  });
  assert.deepEqual(reservableWithMaps, ["save_review", "open_booking", "open_delivery"]);

  const nonReservableWithWebsite = buildSuggestedActions({
    hasCandidates: true,
    quickFacts: {
      reservable: false,
      websiteUrl: "https://example.com",
      phoneNumber: "02 5550 0199",
    },
  });
  assert.deepEqual(nonReservableWithWebsite, ["save_review", "call_place"]);
  assert.ok(!JSON.stringify([allThree, reservableWithMaps, nonReservableWithWebsite]).includes("draft_day_plan"));
});

test("no-address single congruent venue surfaces Quick Facts with needsBranchConfirmation=true without verified placeId/coordinates", async () => {
  const result: SemanticAnalysisResult = {
    status: "ready",
    venues: [{
      name: { value: "橘色涮涮屋", quote: "晚上吃橘色涮涮屋 一館", source: "ocr" },
      branch: { value: "一館", quote: "晚上吃橘色涮涮屋 一館", source: "ocr" },
      address: null,
      transport: null,
      mapStatus: "unverified",
      matches: [{
        id: "ChIJ_orange_shabu",
        name: "橘色涮涮屋 一館",
        address: "106台灣臺北市大安區大安路一段135號B1",
        latitude: 25.041,
        longitude: 121.546,
        types: ["restaurant"],
        details: {
          priceRange: { startPrice: { currencyCode: "TWD", units: "2000" } },
          openNow: false,
          reservable: true,
          nationalPhoneNumber: "02 5550 0188",
          googleMapsUri: "https://maps.google.com/?cid=999",
        },
      }],
    }],
  };

  let mapsToolsCalled = false;
  const recovery = await runSourceSearchRecovery(
    { sourceUrl: "https://www.instagram.com/p/orange-fixture/", ocrText: "晚上吃橘色涮涮屋 一館" },
    async () => "",
    async () => [],
    {
      includeMediaEvidence: false,
      sourceDocumentResolver: async url => ({ html: "", resolution: { originalURL: url, resolvedURL: url, redirectChain: [url], status: "resolved" } }),
      semanticAnalyzer: async () => result,
      mapsNameResolver: async () => {
        mapsToolsCalled = true;
        return [{ input: "橘色涮涮屋 一館", placeId: "ChIJ_orange_shabu" }];
      },
    },
  );

  assert.equal(mapsToolsCalled, false, "no-address social candidate must never be promoted via Maps Tools");
  assert.equal(recovery.candidates.length, 1);
  const candidate = recovery.candidates[0]!;
  assert.equal(candidate.placeId, undefined);
  assert.equal(candidate.googlePlaceId, undefined);
  assert.equal(candidate.latitude, undefined);
  assert.equal(candidate.longitude, undefined);
  assert.equal(candidate.quickFacts?.needsBranchConfirmation, true);
  assert.equal(candidate.quickFacts?.priceSummary, "TWD 2000+");
  assert.equal(candidate.quickFacts?.priceSource, "places");
  assert.equal(candidate.quickFacts?.reservable, true);
  assert.equal(candidate.quickFacts?.phoneNumber, "02 5550 0188");

  // Even when savedPlaceIds contains the underlying place ID, unverified/no-address candidate omits alreadySaved.
  const enriched = applyAlreadySavedToCandidates(recovery.candidates, new Set(["ChIJ_orange_shabu"]));
  assert.equal(enriched[0]?.quickFacts?.alreadySaved, undefined);

  const response = shareExtensionAnalysisResponse("did:privy:owner", recovery, {
    savedPlaceIds: new Set(["ChIJ_orange_shabu"]),
  }) as any;
  assert.equal(response.quickFacts.needsBranchConfirmation, true);
  assert.equal(response.quickFacts.alreadySaved, undefined);
  assert.deepEqual(response.suggestedActions, ["save_review", "open_booking", "call_place"]);
});

test("multi-venue posts never borrow global caption price or booking URL across venues", () => {
  const result: SemanticAnalysisResult = {
    status: "ready",
    venues: [
      {
        name: { value: "鼎泰豐", quote: "鼎泰豐 復興店", source: "caption" },
        branch: { value: "復興店", quote: "鼎泰豐 復興店", source: "caption" },
        address: { value: "台北市大安區忠孝東路三段300號B2", quote: "台北市大安區忠孝東路三段300號B2", source: "caption" },
        transport: null,
        mapStatus: "matched",
        matches: [{
          id: "ChIJ_dtf",
          name: "鼎泰豐 復興店",
          address: "106台灣臺北市大安區義村里忠孝東路三段300號B2",
          latitude: 25.041,
          longitude: 121.543,
          types: ["restaurant"],
          details: { priceRange: { startPrice: { currencyCode: "TWD", units: "400" }, endPrice: { currencyCode: "TWD", units: "800" } } },
        }],
      },
      {
        name: { value: "拉麵公子", quote: "拉麵公子", source: "caption" },
        branch: null,
        address: { value: "台北市中山區八德路二段279號", quote: "台北市中山區八德路二段279號", source: "caption" },
        transport: null,
        mapStatus: "unverified",
        matches: [],
      },
    ],
  };

  const candidates = semanticRecoveryCandidates(result, "https://www.threads.com/@foodie/post/1", {
    caption: "鼎泰豐 復興店 台北市大安區忠孝東路三段300號B2 $999 https://inline.app/booking/only-one\n拉麵公子 台北市中山區八德路二段279號",
  });
  assert.equal(candidates[0]?.quickFacts?.priceSummary, "TWD 400–800");
  assert.equal(candidates[0]?.quickFacts?.bookingUrl, undefined);
  assert.equal(candidates[1]?.quickFacts, undefined);

  const response = shareExtensionAnalysisResponse("did:privy:owner", {
    queries: [],
    searchResults: [],
    candidates,
    mediaEvidence: [],
    errors: [],
    receipt: {
      input: "social_url",
      capabilityLevel: "metadata_enrichment",
      found: ["source_text"],
      tried: ["grounded_semantic_extraction"],
      missing: [],
      output: "review_candidate",
      nextBestClue: "Confirm the exact place before saving.",
    },
    semanticStatus: "ready",
  }) as any;
  assert.equal(response.quickFacts, undefined, "top-level quickFacts is omitted for multi-candidate responses");
  assert.deepEqual(response.suggestedActions, ["save_review"]);
});

test("buildCandidateQuickFacts returns undefined when no grounded facts exist", () => {
  assert.equal(buildCandidateQuickFacts({ venueName: "Unknown Cafe", needsBranchConfirmation: true }), undefined);
});

test("buildCandidateQuickFacts preserves full weekdayHours and openingPeriods from already-paid Google Places details", () => {
  const facts = buildCandidateQuickFacts({
    venueName: "深夜拉麵",
    matchedPlace: {
      id: "ChIJ_late_ramen",
      name: "深夜拉麵",
      address: "台北市大安區仁愛路四段10號",
      latitude: 25.037,
      longitude: 121.55,
      types: ["ramen_restaurant"],
      details: {
        openNow: true,
        reservable: true,
        websiteUri: "https://inline.app/booking/late-ramen",
        weekdayDescriptions: [
          "Monday: 5:00 PM – 2:00 AM",
          "Tuesday: 5:00 PM – 2:00 AM",
        ],
        openingPeriods: [
          { day: 1, openMinutes: 17 * 60, closeMinutes: 26 * 60 },
          { day: 2, openMinutes: 17 * 60, closeMinutes: 26 * 60 },
        ],
      },
    },
  });
  assert.deepEqual(facts?.weekdayHours, [
    "Monday: 5:00 PM – 2:00 AM",
    "Tuesday: 5:00 PM – 2:00 AM",
  ]);
  assert.deepEqual(facts?.openingPeriods, [
    { day: 1, openMinutes: 1020, closeMinutes: 1560 },
    { day: 2, openMinutes: 1020, closeMinutes: 1560 },
  ]);
  assert.equal(facts?.reservable, true);
  assert.equal(facts?.bookingUrl, "https://inline.app/booking/late-ramen");
  assert.equal(facts?.bookingProvider, "inline");
});
