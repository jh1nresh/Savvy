import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const checkerModuleUrl = new URL("../scripts/check-ios-backend-contracts.mjs", import.meta.url);
const checkerScriptPath = fileURLToPath(checkerModuleUrl);
const checker = await import(checkerModuleUrl.href);

test("live repo passes default ratchet mode with zero errors", () => {
  const report = checker.runAllContractChecks({ failOnDrift: false });
  assert.equal(report.ok, true, JSON.stringify(report.results.filter((r: { errors: string[] }) => r.errors.length > 0), null, 2));
  assert.equal(report.totalErrors, 0);
  assert.equal(report.results.length, 9);

  // Verify every parser extracted non-empty real symbols from live repo.
  const byId = Object.fromEntries(report.results.map((r: { id: string }) => [r.id, r]));
  assert.ok(byId.share_quick_facts_parity.summary.tsQuickFactsCount >= 10);
  assert.equal(
    byId.share_quick_facts_parity.summary.tsQuickFactsCount,
    byId.share_quick_facts_parity.summary.swiftQuickFactsCount,
  );
  assert.ok(byId.place_persistence_schema_parity.summary.backendPlaceFieldsCount >= 20);
  assert.equal(byId.share_extension_social_domain_parity.errors.length, 0);
  assert.equal(byId.share_extension_social_domain_parity.warnings.length, 0);
  assert.equal(
    byId.share_extension_social_domain_parity.summary.iosCount,
    byId.share_extension_social_domain_parity.summary.backendCount,
  );
  assert.ok(byId.no_lifecycle_pasteboard_read.summary.scannedFiles >= 50);
  assert.ok(byId.no_hardcoded_secret_literals.summary.scannedFiles >= 100);
  assert.equal(byId.bounded_google_places_enrichment.errors.length, 0);
  assert.equal(byId.assistant_query_wire_parity.errors.length, 0);
  assert.equal(
    byId.assistant_query_wire_parity.summary.tsRequestCount,
    byId.assistant_query_wire_parity.summary.swiftRequestCount,
  );
  assert.equal(byId.bounded_google_places_enrichment.summary.hasMemoryMetaEnrichedAt, true);
  assert.equal(byId.bounded_google_places_enrichment.summary.hasNeedsEnrichmentCooldown, true);
  assert.equal(byId.bounded_google_places_enrichment.summary.hasActorSessionCache, true);
});

test("checkShareQuickFactsParity catches missing TS/Swift fields and action enum drift", () => {
  const baseTs = `
    export type ShareQuickFacts = {
      priceSummary?: string;
      hoursSummary?: string;
      bookingUrl?: string;
    };
    export type ShareSuggestedAction = "save_review" | "open_booking";
  `;
  const baseSwift = `
    nonisolated struct ShareQuickFacts: Codable, Equatable {
      var priceSummary: String? = nil
      var hoursSummary: String? = nil
      var bookingUrl: String? = nil
      var isBookable: Bool { bookingUrl != nil }
    }
    nonisolated enum ShareSuggestedAction: String, Codable {
      case saveReview = "save_review"
      case openBooking = "open_booking"
    }
  `;
  assert.deepEqual(checker.checkShareQuickFactsParity({ tsSource: baseTs, swiftSource: baseSwift }).errors, []);

  // Drift in TS quickFacts + Swift enum case
  const driftedTs = baseTs.replace("bookingUrl?: string;", "bookingUrl?: string;\n      newServerField?: boolean;");
  const driftedSwift = baseSwift.replace('case openBooking = "open_booking"', 'case openBooking = "open_booking"\n      case legacyAction = "legacy_action"');
  const res = checker.checkShareQuickFactsParity({ tsSource: driftedTs, swiftSource: driftedSwift });
  assert.equal(res.errors.length, 2);
  assert.match(res.errors[0], /newServerField/);
  assert.match(res.errors[1], /legacy_action/);
});

test("checkPlacePersistenceSchemaParity catches silently dropped columns and missing memory_meta", () => {
  const serverTs = `
    const placeFields = ["id", "name", "opening_hours", "memory_meta", "booking_url"] as const;
    const jsonbFields = new Set(["payload"]);
  `;
  const supabaseSwift = `
    private struct PlaceRow: Codable {
      let id: UUID
      let name: String
      let opening_hours: String?
      let memory_meta: PlaceMemoryMeta?
    }
  `;
  const placeSwift = `
    struct PlaceMemoryMeta: Codable {
      var v: Int = 1
      var evidence: [String]?
      var highlights: [String]?
      var recommended: [RecommendedItem]?
      var vibe: [String]?
    }
  `;
  const res = checker.checkPlacePersistenceSchemaParity({ serverTs, supabaseSwift, placeSwift });
  assert.equal(res.errors.length, 3);
  assert.ok(res.errors.some((e: string) => e.includes("booking_url")));
  assert.ok(res.errors.some((e: string) => e.includes("jsonbFields missing `memory_meta`")));
  assert.ok(res.errors.some((e: string) => e.includes("access")));
});

test("checkSocialDomainParity ratchets new drift, allows shrinkage, and fails all drift in strict mode", () => {
  const alignedTs = `const socialDomains = ["instagram.com", "threads.net", "x.com"];`;
  const alignedSwift = `
    private func isSocialURL(_ url: URL) -> Bool {
      let domains = ["instagram.com", "threads.net", "x.com"]
      return domains.contains { url.host == $0 }
    }
  `;
  const cleanStrict = checker.checkSocialDomainParity({
    backendSessionsTs: alignedTs,
    shareViewControllerSwift: alignedSwift,
    failOnDrift: true,
  });
  assert.deepEqual(cleanStrict.errors, []);
  assert.deepEqual(cleanStrict.warnings, []);

  // Known drift warns in default mode, fails in strict mode
  const knownDriftedSwift = `
    private func isSocialURL(_ url: URL) -> Bool {
      let domains = ["instagram.com", "threads.net", "dianping.com"]
      return domains.contains { url.host == $0 }
    }
  `;
  const defaultRes = checker.checkSocialDomainParity({
    backendSessionsTs: alignedTs,
    shareViewControllerSwift: knownDriftedSwift,
    failOnDrift: false,
    knownIosOnly: ["dianping.com"],
    knownBackendOnly: ["x.com"],
  });
  assert.deepEqual(defaultRes.errors, []);
  assert.equal(defaultRes.warnings.length, 1);

  const strictRes = checker.checkSocialDomainParity({
    backendSessionsTs: alignedTs,
    shareViewControllerSwift: knownDriftedSwift,
    failOnDrift: true,
    knownIosOnly: ["dianping.com"],
    knownBackendOnly: ["x.com"],
  });
  assert.equal(strictRes.errors.length, 1);
  assert.match(strictRes.errors[0], /dianping\.com/);
  assert.match(strictRes.errors[0], /x\.com/);

  // NEW unbudgeted domain fails even in default mode!
  const newDriftSwift = `
    private func isSocialURL(_ url: URL) -> Bool {
      let domains = ["instagram.com", "threads.net", "x.com", "weibo.com"]
      return domains.contains { url.host == $0 }
    }
  `;
  const unbudgeted = checker.checkSocialDomainParity({
    backendSessionsTs: alignedTs,
    shareViewControllerSwift: newDriftSwift,
    failOnDrift: false,
  });
  assert.equal(unbudgeted.errors.length, 1);
  assert.match(unbudgeted.errors[0], /weibo\.com/);
});

test("checkShareCandidateContractParity catches new unbudgeted fields and hardcoded dishes: []", () => {
  const ts = `
    export type SourceSearchCandidate = {
      name: string;
      address: string;
      semanticSource?: { name: string; branch?: string | null; address: string };
      recommendedDishes?: string[];
    };
  `;
  const swift = `
    struct ShareAnalysisCandidate: Decodable {
      var name: String
      var address: String
      var isVerified: Bool { !name.isEmpty }
    }
  `;
  const shareVC = `
    private func saveSocialSelection() {
      let place = PendingSharedPlace(name: candidate.name, dishes: [], sourceURL: url)
    }
  `;

  // recommendedDishes is NOT in KNOWN_DRIFT -> fails even in default mode!
  // dishes: [] also fails by default now that KNOWN_DRIFT.shareExtensionHardcodedEmptyDishes === false.
  const defaultFail = checker.checkShareCandidateContractParity({
    sourceSearchWorkerTs: ts,
    shareAnalysisClientSwift: swift,
    shareViewControllerSwift: shareVC,
    failOnDrift: false,
  });
  assert.equal(defaultFail.errors.length, 2);
  assert.ok(defaultFail.errors.some((e: string) => /recommendedDishes/.test(e)));
  assert.ok(defaultFail.errors.some((e: string) => e.includes("dishes: []")));

  const res = checker.checkShareCandidateContractParity({
    sourceSearchWorkerTs: ts,
    shareAnalysisClientSwift: swift,
    shareViewControllerSwift: shareVC,
    failOnDrift: false,
    allowKnownEmptyDishes: true,
  });
  assert.equal(res.errors.length, 1);
  assert.match(res.errors[0], /recommendedDishes/);
  // Nested `branch` inside `semanticSource` must NOT leak as a top-level field!
  assert.ok(!res.summary.backendOnly.includes("branch"));
  // dishes: [] appears as warning when budgeted and error in strict mode
  assert.ok(res.warnings.some((w: string) => w.includes("dishes: []")));

  const strict = checker.checkShareCandidateContractParity({
    sourceSearchWorkerTs: ts,
    shareAnalysisClientSwift: swift.replace("var address: String", "var address: String\n      var recommendedDishes: [String]? = nil"),
    shareViewControllerSwift: shareVC,
    failOnDrift: true,
    allowKnownEmptyDishes: true,
  });
  assert.ok(strict.errors.some((e: string) => e.includes("dishes: []")));

  // Once dishes are passed through instead of [], the dishes check passes strictly!
  const fixedShareVC = shareVC.replace("dishes: []", "dishes: candidate.recommendedDishes ?? []");
  const cleanStrict = checker.checkShareCandidateContractParity({
    sourceSearchWorkerTs: ts.replace("semanticSource?: { name: string; branch?: string | null; address: string };\n", ""),
    shareAnalysisClientSwift: swift.replace("var address: String", "var address: String\n      var recommendedDishes: [String]? = nil"),
    shareViewControllerSwift: fixedShareVC,
    failOnDrift: true,
  });
  assert.deepEqual(cleanStrict.errors, []);
});

test("checkNoPasteboardReadInLifecycle catches direct & 1-hop reads while allowing writes, detectPatterns, and button taps", () => {
  const violationCases = [
    {
      name: "onAppear direct string read",
      code: `struct V: View { var body: some View { Text("a").onAppear { let s = UIPasteboard.general.string } } }`,
    },
    {
      name: "onAppear equality check on string (still triggers iOS alert)",
      code: `struct V: View { var body: some View { Text("a").onAppear { if UIPasteboard.general.string == nil {} } } }`,
    },
    {
      name: "task url read",
      code: `struct V: View { var body: some View { Text("a").task { _ = UIPasteboard.general.url } } }`,
    },
    {
      name: "onChange scenePhase nested read",
      code: `struct V: View { var body: some View { Text("a").onChange(of: scenePhase) { _, phase in if phase == .active { _ = UIPasteboard.general.strings } } } }`,
    },
    {
      name: "1-hop onAppear(perform:) helper read",
      code: `struct V: View { var body: some View { Text("a").onAppear(perform: checkClipboard) } private func checkClipboard() { _ = UIPasteboard.general.string } }`,
    },
  ];

  for (const tc of violationCases) {
    const res = checker.checkNoPasteboardReadInLifecycle({ "SAV-E/Test.swift": tc.code });
    assert.equal(res.errors.length, 1, `Expected violation for case: ${tc.name}`);
  }

  const allowedCases = [
    {
      name: "user copy write inside onAppear",
      code: `struct V: View { var body: some View { Text("a").onAppear { UIPasteboard.general.string = "copied" } } }`,
    },
    {
      name: "non-prompting detectPatterns and hasStrings in scenePhase",
      code: `struct V: View { var body: some View { Text("a").onChange(of: scenePhase) { _, _ in if UIPasteboard.general.hasStrings { UIPasteboard.general.detectPatterns(for: [.probableWebURL]) { _ in } } } } }`,
    },
    {
      name: "explicit button tap read",
      code: `struct V: View { var body: some View { Button("Paste") { _ = UIPasteboard.general.string } } }`,
    },
    {
      name: "commented out and #Preview pasteboard read",
      code: `
        struct V: View {
          var body: some View {
            Text("ok").onAppear {
              // UIPasteboard.general.string
              /* nested /* UIPasteboard.general.url */ */
            }
          }
        }
        #Preview {
          Text("p").onAppear { _ = UIPasteboard.general.string }
        }
      `,
    },
  ];

  for (const tc of allowedCases) {
    const res = checker.checkNoPasteboardReadInLifecycle({ "SAV-E/Test.swift": tc.code });
    assert.deepEqual(res.errors, [], `Expected ZERO violations for allowed case: ${tc.name}`);
  }
});

test("checkShareExtensionExplicitConfirmationBoundary catches direct /places writes and silent auto-confirm", () => {
  const safe = `
    struct ShareExtensionView: View {
      var body: some View {
        SharePicker(onConfirm: saveSocialSelection)
          .onAppear { loadSharedContent() }
      }
      private func analyzeSharedSocialURL(_ sourceURL: String) async {
        let endpoint = base + "/v0/share-extension/analyze"
        socialSelection = nil
        selectionError = nil
        _ = endpoint
      }
      private func saveSocialSelection() {}
    }
  `;
  assert.deepEqual(
    checker.checkShareExtensionExplicitConfirmationBoundary({ "SAV-EShareExtension/ShareViewController.swift": safe }).errors,
    [],
  );

  const directWrite = safe.replace("/v0/share-extension/analyze", "/v0/places");
  const writeRes = checker.checkShareExtensionExplicitConfirmationBoundary({
    "SAV-EShareExtension/ShareViewController.swift": directWrite,
  });
  assert.equal(writeRes.errors.length, 1);
  assert.match(writeRes.errors[0], /\/v0\/places/);

  const silentAutoConfirm = safe.replace("_ = endpoint", "saveSocialSelection()");
  const autoRes = checker.checkShareExtensionExplicitConfirmationBoundary({
    "SAV-EShareExtension/ShareViewController.swift": silentAutoConfirm,
  });
  assert.equal(autoRes.errors.length, 1);
  assert.match(autoRes.errors[0], /silent auto-confirm/);
  assert.match(autoRes.errors[0], /analysis\/extraction handler/);
});

test("checkNoHardcodedSecretLiterals catches credential prefixes in Swift/TS and ignores comments", () => {
  const clean = {
    "SAV-E/App.swift": `// example phc_12345678901234567890\nlet key = ProcessInfo.processInfo.environment["POSTHOG_API_KEY"]`,
    "backend/src/app.ts": `/* AIzaSyDummyCommentKey1234567890123 */\nconst k = process.env.GOOGLE_MAPS_API_KEY;`,
  };
  assert.deepEqual(checker.checkNoHardcodedSecretLiterals(clean).errors, []);

  const leaked = {
    "SAV-E/App.swift": `let key = "phc_AbCdEfGhIjKlMnOpQrStUvWx"`,
    "backend/src/app.ts": `const k = "AIzaSyAbCdEfGhIjKlMnOpQrStUvWxYz123";`,
  };
  const res = checker.checkNoHardcodedSecretLiterals(leaked);
  assert.equal(res.errors.length, 2);
});

test("checkBoundedGooglePlacesEnrichment enforces enrichedAt cooldown and blocks unbounded repeat-enrichment regressions", () => {
  const cleanPlace = `
    struct PlaceMemoryMeta: Codable {
      var v: Int = 1
      var enrichedAt: String? = nil
    }
  `;
  const cleanEnricher = `
    actor PlaceEnrichmentSessionCache {}
    enum PlaceBusinessEnricher {
      static let enrichmentCooldown: TimeInterval = 30 * 86_400
      static func isWithinEnrichmentCooldown(_ timestamp: Date, now: Date) -> Bool { true }
      static func needsEnrichment(_ place: Place, now: Date = Date()) -> Bool {
        if let enrichedAt = place.enrichedAt, isWithinEnrichmentCooldown(enrichedAt, now: now) {
          return false
        }
        return !hasZeroCostPhoto(place) || place.openingHours == nil
      }
    }
  `;
  assert.deepEqual(
    checker.checkBoundedGooglePlacesEnrichment({ enricherSwift: cleanEnricher, placeSwift: cleanPlace }).errors,
    [],
  );

  // Regression 1: missing enrichedAt in PlaceMemoryMeta
  const missingMeta = checker.checkBoundedGooglePlacesEnrichment({
    enricherSwift: cleanEnricher,
    placeSwift: `struct PlaceMemoryMeta: Codable { var v: Int = 1 }`,
  });
  assert.equal(missingMeta.errors.length, 1);
  assert.match(missingMeta.errors[0], /enrichedAt/);

  // Regression 2: reverting needsEnrichment to unbounded priceRange == nil / googleRating == nil / desiredPhotoDepth
  const unboundedEnricher = `
    enum PlaceBusinessEnricher {
      static let desiredPhotoDepth = 5
      static func needsEnrichment(_ place: Place, now: Date = Date()) -> Bool {
        return place.businessPhotoURLStrings.count < desiredPhotoDepth ||
          place.googleRating == nil ||
          place.priceRange == nil ||
          place.openingHours == nil
      }
    }
  `;
  const regressed = checker.checkBoundedGooglePlacesEnrichment({
    enricherSwift: unboundedEnricher,
    placeSwift: cleanPlace,
  });
  assert.equal(regressed.errors.length, 6);
  assert.ok(regressed.errors.some((e: string) => /enrichedAt/.test(e)));
  assert.ok(regressed.errors.some((e: string) => /enrichmentCooldown/.test(e)));
  assert.ok(regressed.errors.some((e: string) => /priceRange == nil/.test(e)));
  assert.ok(regressed.errors.some((e: string) => /googleRating == nil/.test(e)));
  assert.ok(regressed.errors.some((e: string) => /desiredPhotoDepth/.test(e)));
  assert.ok(regressed.errors.some((e: string) => /PlaceEnrichmentSessionCache/.test(e)));
});

test("checkAssistantQueryContractParity catches AssistantQueryRequest and Nearby field drift", () => {
  const tsOk = `
    export type AssistantLatLng = {
      latitude: number;
      longitude: number;
    };
    export type AssistantQueryRequest = {
      query: string;
      locale: string;
      places: unknown[];
      nearby?: AssistantLatLng;
    };
  `;
  const swiftOk = `
    struct SaveAssistantQueryRequest: Codable {
      struct Nearby: Codable {
        let latitude: Double
        let longitude: Double
      }
      var nearby: Nearby?
      let query: String
      let locale: String
      let places: [String]
    }
  `;
  assert.deepEqual(
    checker.checkAssistantQueryContractParity({ assistantQueryTs: tsOk, supabaseSwift: swiftOk }).errors,
    [],
  );

  const missingNearby = checker.checkAssistantQueryContractParity({
    assistantQueryTs: tsOk,
    supabaseSwift: swiftOk.replace("var nearby: Nearby?", ""),
  });
  assert.equal(missingNearby.errors.length, 1);
  assert.match(missingNearby.errors[0], /nearby/);
});

test("CLI supports --json, exits 0 on clean fixture, and exits 1 on --root fixture violation", () => {
  const fixtureRoot = mkdtempSync(join(tmpdir(), "savvy-contract-gate-"));
  try {
    mkdirSync(join(fixtureRoot, "backend/src"), { recursive: true });
    mkdirSync(join(fixtureRoot, "SAV-EShared"), { recursive: true });
    mkdirSync(join(fixtureRoot, "SAV-E/Services"), { recursive: true });
    mkdirSync(join(fixtureRoot, "SAV-E/Models"), { recursive: true });
    mkdirSync(join(fixtureRoot, "SAV-EShareExtension"), { recursive: true });

    writeFileSync(
      join(fixtureRoot, "backend/src/shareQuickFacts.ts"),
      `export type ShareQuickFacts = { priceSummary?: string; };\nexport type ShareSuggestedAction = "save_review";\n`,
    );
    writeFileSync(
      join(fixtureRoot, "SAV-EShared/ShareAnalysisClient.swift"),
      `struct ShareQuickFacts: Codable { var priceSummary: String? = nil }\nenum ShareSuggestedAction: String { case saveReview = "save_review" }\nstruct ShareAnalysisCandidate: Decodable { var name: String }\n`,
    );
    writeFileSync(
      join(fixtureRoot, "backend/src/server.ts"),
      `const placeFields = ["id", "memory_meta"] as const;\nconst jsonbFields = new Set(["memory_meta"]);\n`,
    );
    writeFileSync(
      join(fixtureRoot, "SAV-E/Services/SupabaseService.swift"),
      `private struct PlaceRow: Codable { let id: UUID\n let memory_meta: PlaceMemoryMeta? }\nstruct SaveAssistantQueryRequest: Codable {\n struct Nearby: Codable {\n  let latitude: Double\n  let longitude: Double\n }\n var nearby: Nearby?\n let query: String\n}\n`,
    );
    writeFileSync(
      join(fixtureRoot, "SAV-E/Models/Place.swift"),
      `struct PlaceMemoryMeta: Codable { var v: Int = 1\n var evidence: [String]?\n var highlights: [String]?\n var recommended: [String]?\n var vibe: [String]?\n var access: [String]?\n var enrichedAt: String? = nil }\n`,
    );
    writeFileSync(
      join(fixtureRoot, "SAV-E/Services/PlaceBusinessEnricher.swift"),
      `actor PlaceEnrichmentSessionCache {}\nenum PlaceBusinessEnricher {\n static let enrichmentCooldown: TimeInterval = 30 * 86_400\n static func needsEnrichment(_ place: Place, now: Date = Date()) -> Bool {\n  if let enrichedAt = place.enrichedAt, isWithinEnrichmentCooldown(enrichedAt, now: now) { return false }\n  return place.openingHours == nil\n }\n}\n`,
    );
    writeFileSync(
      join(fixtureRoot, "backend/src/shareExtensionSessions.ts"),
      `const socialDomains = ["instagram.com", "threads.net"];\n`,
    );
    writeFileSync(
      join(fixtureRoot, "SAV-EShareExtension/ShareViewController.swift"),
      `private func isSocialURL(_ url: URL) -> Bool { let domains = ["instagram.com", "threads.net"]; return !domains.isEmpty }\nprivate func saveSocialSelection() { let p = PendingSharedPlace(name: "a", dishes: candidate.dishes) }\n`,
    );
    writeFileSync(
      join(fixtureRoot, "backend/src/sourceSearchWorker.ts"),
      `export type SourceSearchCandidate = { name: string; };\n`,
    );
    writeFileSync(
      join(fixtureRoot, "backend/src/assistantQuery.ts"),
      `export type AssistantLatLng = {\n  latitude: number;\n  longitude: number;\n};\nexport type AssistantQueryRequest = {\n  query: string;\n  nearby?: AssistantLatLng;\n};\n`,
    );

    const okOut = execFileSync(
      process.execPath,
      [checkerScriptPath, "--root", fixtureRoot, "--fail-on-drift", "--json"],
      { encoding: "utf8" },
    );
    const parsed = JSON.parse(okOut);
    assert.equal(parsed.ok, true);
    assert.equal(parsed.totalErrors, 0);
    assert.equal(parsed.totalWarnings, 0);

    // Tracked drift probe: known baseline drift passes default mode with warnings, fails --fail-on-drift
    writeFileSync(
      join(fixtureRoot, "backend/src/sourceSearchWorker.ts"),
      `export type SourceSearchCandidate = {\n  name: string;\n  googlePlaceId?: string;\n};\n`,
    );
    const trackedDriftOut = execFileSync(
      process.execPath,
      [checkerScriptPath, "--root", fixtureRoot, "--json"],
      { encoding: "utf8" },
    );
    const trackedDriftParsed = JSON.parse(trackedDriftOut);
    assert.equal(trackedDriftParsed.ok, true);
    assert.equal(trackedDriftParsed.totalErrors, 0);
    assert.ok(trackedDriftParsed.totalWarnings >= 1);

    assert.throws(
      () =>
        execFileSync(
          process.execPath,
          [checkerScriptPath, "--root", fixtureRoot, "--fail-on-drift", "--json"],
          { encoding: "utf8", stdio: "pipe" },
        ),
      (err: unknown) => {
        const e = err as { status?: number; stdout?: string };
        assert.equal(e.status, 1);
        const body = JSON.parse(String(e.stdout ?? "{}"));
        assert.equal(body.ok, false);
        assert.equal(body.totalErrors, trackedDriftParsed.totalWarnings);
        return true;
      },
    );

    // Reset fixture sourceSearchWorker.ts before unbudgeted domain drift probe
    writeFileSync(
      join(fixtureRoot, "backend/src/sourceSearchWorker.ts"),
      `export type SourceSearchCandidate = { name: string; };\n`,
    );
    writeFileSync(
      join(fixtureRoot, "backend/src/assistantQuery.ts"),
      `export type AssistantLatLng = {\n  latitude: number;\n  longitude: number;\n};\nexport type AssistantQueryRequest = {\n  query: string;\n  nearby?: AssistantLatLng;\n};\n`,
    );

    // Negative probe: inject an unbudgeted domain drift into fixture ShareViewController.swift
    writeFileSync(
      join(fixtureRoot, "SAV-EShareExtension/ShareViewController.swift"),
      `private func isSocialURL(_ url: URL) -> Bool { let domains = ["instagram.com", "threads.net", "drifted.example"]; return !domains.isEmpty }\nprivate func saveSocialSelection() { let p = PendingSharedPlace(name: "a", dishes: candidate.dishes) }\n`,
    );
    assert.throws(
      () =>
        execFileSync(
          process.execPath,
          [checkerScriptPath, "--root", fixtureRoot, "--json"],
          { encoding: "utf8", stdio: "pipe" },
        ),
      (err: unknown) => {
        const e = err as { status?: number; stdout?: string };
        assert.equal(e.status, 1);
        const body = JSON.parse(String(e.stdout ?? "{}"));
        assert.equal(body.ok, false);
        assert.match(JSON.stringify(body.results), /drifted\.example/);
        return true;
      },
    );
  } finally {
    rmSync(fixtureRoot, { recursive: true, force: true });
  }
});

test("CLI exits 0 on live repo default mode and matches remaining drift under --fail-on-drift", () => {
  const repoRoot = resolve(checkerScriptPath, "../../..");
  const okOut = execFileSync(process.execPath, [checkerScriptPath, "--root", repoRoot, "--json"], {
    encoding: "utf8",
  });
  const defaultBody = JSON.parse(okOut);
  assert.equal(defaultBody.ok, true);
  assert.equal(defaultBody.totalErrors, 0);

  if (defaultBody.totalWarnings > 0) {
    assert.throws(
      () =>
        execFileSync(process.execPath, [checkerScriptPath, "--root", repoRoot, "--fail-on-drift", "--json"], {
          encoding: "utf8",
          stdio: "pipe",
        }),
      (err: unknown) => {
        const e = err as { status?: number; stdout?: string };
        assert.equal(e.status, 1);
        const body = JSON.parse(String(e.stdout ?? "{}"));
        assert.equal(body.ok, false);
        assert.equal(body.totalErrors, defaultBody.totalWarnings);
        return true;
      },
    );
  } else {
    const strictOut = execFileSync(
      process.execPath,
      [checkerScriptPath, "--root", repoRoot, "--fail-on-drift", "--json"],
      { encoding: "utf8" },
    );
    const strictBody = JSON.parse(strictOut);
    assert.equal(strictBody.ok, true);
    assert.equal(strictBody.totalErrors, 0);
  }
});
