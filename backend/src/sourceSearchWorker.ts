import {
  analyzeSocialCaption,
  preserveGroundedSemanticResult,
  resolveGooglePlaceId,
  type SemanticAnalysisResult,
  type SemanticMapPlaceProvider,
  type SocialSemanticAnalysisInput,
} from "./socialSemanticExtraction.js";
import { canonicalSourceURL as canonicalPublicSourceURL } from "./linkPlaceIntelligence.js";
import type { ExtractionCacheProvenance } from "./publicUrlExtractionCache.js";
import {
  buildCandidateQuickFacts,
  buildSuggestedActions,
  extractBookingUrlFromText,
  extractTextPriceHint,
  type ShareQuickFacts,
  type ShareSuggestedAction,
} from "./shareQuickFacts.js";
import { recoverInstagramVideoVenues, type VideoVenueEvidence } from "./videoVenueAnalysis.js";
import { AnalysisControlError, trackAnalysisOperation, type AnalysisOperation } from "./analysisUsage.js";
import {
  classifyMonidSourceURL,
  resolveMonidSocialPost,
  type MonidResolvedSocialPost,
} from "./monidSocialSource.js";
import {
  isGoogleMapsShareUrl,
  isValidGooglePlaceId,
  MAPS_TOOLS_MAX_BATCH_SIZE,
  resolveMapsUrlsWithMapsTools,
  resolveNamesWithMapsTools,
  type MapsToolsResolvedPlace,
} from "./mapsExperienceTools.js";
import { createHash } from "node:crypto";
import { lookup } from "node:dns/promises";
import { isIP } from "node:net";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

async function analysisFetch<T>(
  operation: AnalysisOperation,
  input: Parameters<typeof fetch>[0],
  init: Parameters<typeof fetch>[1],
  read: (response: Response) => Promise<T>,
  fetchImpl: typeof fetch = fetch,
): Promise<T> {
  return trackAnalysisOperation({ operation }, async () => {
    const response = await fetchImpl(input, init);
    try {
      if (response.status === 429 || response.status >= 500) throw new Error(`Provider HTTP ${response.status}`);
      return await read(response);
    } finally {
      // Redirects and rejected headers may leave the body entirely unread.
      if (!response.bodyUsed) await response.body?.cancel().catch(() => {});
    }
  });
}

class RejectedMediaResponse extends Error {}

const execFileAsync = promisify(execFile);

export type SourceSearchInput = {
  sourceUrl?: string | null;
  rawText?: string | null;
  // Null explicitly excludes legacy stored text with unknown provenance.
  semanticSourceText?: string | null;
  ocrText?: string | null;
  title?: string | null;
  suggestedSearchQueries?: string[];
  maxQueries?: number;
};

export type SourceSearchResult = {
  query: string;
  title: string;
  url?: string;
  snippet?: string;
};

export type SourceSearchCandidate = {
  name: string;
  address: string;
  latitude?: number;
  longitude?: number;
  placeId?: string;
  googlePlaceId?: string;
  placeProvider?: SemanticMapPlaceProvider;
  providerPlaceId?: string;
  mapUrl?: string;
  types?: string[];
  dishes?: string[];
  semanticSource?: { name: string; branch?: string | null; address: string };
  evidence: string[];
  confidence: number;
  missingInfo: string[];
  quickFacts?: ShareQuickFacts;
  suggestedActions?: ShareSuggestedAction[];
};

export type SourceRecoveryFailureReason =
  | { kind: "insufficient_source"; reason: "login_required" | "expired" | "unresolved_source" | "caption_missing" | "no_place_evidence" | "source_out_of_bounds" }
  | { kind: "provider_failure"; stage: "source" | "media" | "public_search" };

export type SourceRecoveryReceipt = {
  input: "social_url" | "web_url" | "text";
  capabilityLevel: "metadata_enrichment" | "public_search_recovery" | "media_evidence_recovery";
  found: string[];
  tried: string[];
  missing: string[];
  output: "review_candidate" | "source_only_clue" | "diagnostic_only";
  nextBestClue: string;
  failureReason?: SourceRecoveryFailureReason;
};

export type SourceMediaEvidence = {
  kind: "thumbnail" | "video" | "video_keyframe";
  url: string;
  contentType?: string;
  byteLength?: number;
  sha256?: string;
  frameSecond?: number;
  text?: string;
  textSource?: "ocr" | "asr" | "vision";
};

export type SourceResolutionStatus = "resolved" | "blocked_login" | "expired" | "opaque_unresolved";

export type SourceResolution = {
  originalURL: string;
  resolvedURL: string;
  redirectChain: string[];
  canonicalContentID?: string;
  status: SourceResolutionStatus;
  title?: string;
  caption?: string;
  thumbnailURL?: string;
};

export type ResolvedSourceDocument = {
  html: string;
  resolution: SourceResolution;
};

export type SourceSearchOutput = {
  semanticInputKey?: string;
  queries: string[];
  searchResults: SourceSearchResult[];
  candidates: SourceSearchCandidate[];
  mediaEvidence: SourceMediaEvidence[];
  sourceResolution?: SourceResolution;
  errors: string[];
  receipt: SourceRecoveryReceipt;
  semanticStatus?: SemanticAnalysisResult["status"];
};

export type SourceMetadata = {
  resolvedURL?: string;
  title?: string;
  description?: string;
  imageURL?: string;
  videoURL?: string;
};

type FetchText = (url: string, signal?: AbortSignal) => Promise<string>;
type FetchMediaEvidence = (metadata: SourceMetadata) => Promise<SourceMediaEvidence[]>;
type SourceDocumentResolver = (url: string) => Promise<ResolvedSourceDocument>;
type SourceDocumentFetchResult = {
  metadata?: SourceMetadata;
  resolution: SourceResolution;
};
type PlacesCorroborator = (candidate: SourceSearchCandidate) => Promise<PlacesCorroboration | undefined>;
type EvidenceRubricEvaluator = (input: EvidenceRubricInput) => EvidenceRubricVerdict | Promise<EvidenceRubricVerdict>;

export type SemanticAnalyzerContext = {
  readonly provenance: ExtractionCacheProvenance;
};

export type SourceSearchWorkerOptions = {
  placesCorroborator?: PlacesCorroborator;
  rubricEvaluator?: EvidenceRubricEvaluator;
  sourceDocumentResolver?: SourceDocumentResolver;
  persistedSourceResolution?: unknown;
  includeMediaEvidence?: boolean;
  /**
   * When true (used by Share Extension), analyze the verified server-fetched
   * public document first using strict `verified_public_fetch` provenance so
   * boilerplate share-sheet titles/captions never bypass the cross-user L0
   * cache. Falls back to client-supplied caption under `owner_private`
   * provenance when the public fetch is unavailable or yields zero venues.
   */
  preferPublicFetchBeforeClientCaption?: boolean;
  /**
   * When "zero_verified_venues", media/thumbnail OCR fallback runs only when
   * text extraction yields zero map-matched venues (skipping extra latency
   * when text already resolved a verified venue).
   */
  mediaRecoveryPolicy?: "default" | "zero_verified_venues";
  /** Optional wall-clock timeout bound (ms) for media/video OCR fallback. */
  mediaRecoveryTimeoutMs?: number;
  semanticAnalyzer?: (
    input: SocialSemanticAnalysisInput,
    context?: SemanticAnalyzerContext,
  ) => Promise<SemanticAnalysisResult>;
  videoVenueRecovery?: (sourceURL: string) => Promise<VideoVenueEvidence[]>;
  monidSocialResolver?: (sourceURL: string) => Promise<MonidResolvedSocialPost | undefined>;
  mapsUrlResolver?: (urls: readonly string[]) => Promise<MapsToolsResolvedPlace[] | null>;
  mapsNameResolver?: (names: readonly string[]) => Promise<MapsToolsResolvedPlace[] | null>;
  googlePlaceDetailsResolver?: (placeId: string) => Promise<PlacesCorroboration | undefined>;
};

type PlacesCorroboration = {
  name?: string;
  address?: string;
  latitude?: number;
  longitude?: number;
  placeId?: string;
  confidenceBoost?: number;
  evidence?: string[];
};

type EvidenceRubricInput = {
  sourceMetadata?: SourceMetadata;
  mediaEvidence: SourceMediaEvidence[];
  searchResults: SourceSearchResult[];
  candidate: SourceSearchCandidate;
};

type EvidenceRubricVerdict = {
  confidenceReason: string;
  evidenceTier: "source_only" | "weak" | "likely" | "corroborated";
  missingInfo: string[];
};

const defaultMaxQueries = 4;
const maxResultsPerQuery = 5;
const maxTextFetchBytes = 1_000_000;
const maxMetadataRedirects = 3;
const sourceResolutionCacheTTL = 24 * 60 * 60 * 1_000;
const sourceResolutionCacheLimit = 100;
const sourceResolutionCache = new Map<string, { expiresAt: number; document: ResolvedSourceDocument }>();

// Social captions never enter the heuristic venue/public-search fallback. The
// legacy parser remains available for non-social web and structured evidence.
export async function runSourceSearchRecovery(
  input: SourceSearchInput,
  fetchText: FetchText = defaultFetchText,
  fetchMediaEvidence: FetchMediaEvidence = defaultFetchMediaEvidence,
  options: SourceSearchWorkerOptions = {},
): Promise<SourceSearchOutput> {
  const url = safeURL(input.sourceUrl ?? "");
  const captured = input.semanticSourceText !== undefined ? input.semanticSourceText : input.rawText;
  const isUrlLessText = !input.sourceUrl?.trim() && typeof captured === "string" && captured.trim().length > 0;
  if ((!url || !isPlacePlatformURL(url)) && !isUrlLessText) {
    return runLegacySourceSearchRecovery(input, fetchText, fetchMediaEvidence, options);
  }
  const errors: string[] = [];
  const document = url
    ? await fetchSourceDocument(input.sourceUrl, fetchText, errors,
      options.sourceDocumentResolver, undefined, options.monidSocialResolver)
    : undefined;
  const sourceFetchErrorCount = errors.length;
  const metadata = document?.metadata;
  // Legacy persisted resolutions have no caption-to-post provenance. Fetch the
  // requested post again rather than trusting an older unscoped JSON caption.
  // Keep source paragraph boundaries and every available character, not a
  // head/tail sample or a list of regex-selected venue lines.
  const capturedCaption = typeof captured === "string" && (!url || safeURL(captured.trim())?.href !== url.href) ? captured : undefined;
  const publicCaption = unique([metadata?.description, hasUsableSourceTitle(metadata?.title?.trim()) ? metadata?.title : undefined]
    .filter((value): value is string => typeof value === "string" && value.trim().length > 0)).join("\n\n");
  const combinedCaption = unique([capturedCaption, publicCaption]
    .filter((value): value is string => typeof value === "string" && value.trim().length > 0)).join("\n\n");
  const initialOcrText = typeof input.ocrText === "string" && input.ocrText.trim().length > 0 ? input.ocrText : undefined;
  const hasClientSuppliedCaption = typeof capturedCaption === "string" && capturedCaption.trim().length > 0;
  const hasClientSuppliedOcr = initialOcrText !== undefined;
  const publicFetchCanonicalUrl = Boolean(url) && document?.resolution.status === "resolved"
    ? canonicalPublicSourceURL(document.resolution.resolvedURL)
    : undefined;
  const publicProvenance: ExtractionCacheProvenance | undefined = publicFetchCanonicalUrl
    ? { kind: "verified_public_fetch", verifiedSourceUrl: publicFetchCanonicalUrl }
    : undefined;
  const ownerPrivateProvenance: ExtractionCacheProvenance = { kind: "owner_private" };
  const analyzeWithProvenance = (
    source: SocialSemanticAnalysisInput,
    provenance: ExtractionCacheProvenance,
  ): Promise<SemanticAnalysisResult> =>
    options.semanticAnalyzer
      ? options.semanticAnalyzer(source, { provenance })
      : analyzeSocialCaption(source);

  let effectiveCaption = combinedCaption;
  let activeProvenance: ExtractionCacheProvenance =
    !hasClientSuppliedCaption && !hasClientSuppliedOcr && publicProvenance
      ? publicProvenance
      : ownerPrivateProvenance;
  let effectiveOcrText = initialOcrText;
  const sourceUnavailable = !combinedCaption.trim() && !effectiveOcrText && Boolean(url) && document?.resolution.status !== "resolved";
  let result: SemanticAnalysisResult;

  if (options.preferPublicFetchBeforeClientCaption && !hasClientSuppliedOcr && publicProvenance && publicCaption.trim().length > 0) {
    // Stage 1: Analyze only server-fetched public text under verified_public_fetch
    // so repeated shares of the same canonical URL with varying share-sheet boilerplate
    // hit the 30-day L0 cross-user cache without leaking client text.
    const publicResult = await analyzeWithProvenance({ caption: publicCaption }, publicProvenance);
    if (publicResult.status === "no_place_evidence" && hasClientSuppliedCaption) {
      // Stage 2: Genuine client-supplied text fallback stays strictly owner_private.
      effectiveCaption = combinedCaption;
      activeProvenance = ownerPrivateProvenance;
      result = await analyzeWithProvenance({ caption: effectiveCaption }, activeProvenance);
    } else {
      effectiveCaption = publicCaption;
      activeProvenance = publicProvenance;
      result = publicResult;
    }
  } else {
    result = effectiveCaption.trim() || effectiveOcrText
      ? await analyzeWithProvenance(effectiveOcrText ? { caption: effectiveCaption, ocrText: effectiveOcrText } : { caption: effectiveCaption }, activeProvenance)
      : { status: "no_place_evidence", venues: [] };
  }

  let mediaEvidence: SourceMediaEvidence[] = [];
  const hasVerifiedVenue = result.status === "ready" && result.venues.some(venue => venue.mapStatus === "matched");
  const needsText = options.mediaRecoveryPolicy === "zero_verified_venues"
    ? (result.status === "no_place_evidence" || (result.status === "ready" && !hasVerifiedVenue))
    : (result.status === "no_place_evidence" || (result.status === "ready" && result.venues.some(venue => !venue.address)));
  const mediaTimeoutMs =
    typeof options.mediaRecoveryTimeoutMs === "number"
    && Number.isFinite(options.mediaRecoveryTimeoutMs)
    && options.mediaRecoveryTimeoutMs > 0
      ? options.mediaRecoveryTimeoutMs
      : undefined;
  const mediaDeadlineMs = mediaTimeoutMs !== undefined ? Date.now() + mediaTimeoutMs : undefined;
  const remainingMediaTimeoutMs = (): number | undefined =>
    mediaDeadlineMs === undefined ? undefined : Math.max(0, mediaDeadlineMs - Date.now());

  if (needsText && options.includeMediaEvidence !== false && metadata) {
    // OCR supplements insufficient text only; a model outage is not a reason
    // to guess from the thumbnail or download/analyze a video.
    const budgetMs = remainingMediaTimeoutMs();
    if (budgetMs === undefined || budgetMs > 0) {
      mediaEvidence = await recoverSourceMediaEvidence(
        { ...metadata, videoURL: undefined },
        fetchMediaEvidence,
        errors,
        budgetMs,
      );
      const mediaOcrText = mediaEvidence.filter(item => item.textSource === "ocr").map(item => item.text ?? "").join("\n");
      if (mediaOcrText.trim()) {
        const analysisBudgetMs = remainingMediaTimeoutMs();
        if (analysisBudgetMs === undefined || analysisBudgetMs > 0) {
          const combinedOcr = [effectiveOcrText, mediaOcrText].filter(Boolean).join("\n");
          try {
            const supplemented = await runWithOptionalTimeout(
              () => analyzeWithProvenance({ caption: effectiveCaption, ocrText: combinedOcr }, activeProvenance),
              analysisBudgetMs,
              "Media OCR semantic analysis timed out",
            );
            const preserved = preserveGroundedSemanticResult(result, supplemented);
            if (preserved === supplemented) effectiveOcrText = combinedOcr;
            result = preserved;
          } catch (error) {
            if (error instanceof AnalysisControlError) throw error;
            errors.push("Media OCR analysis timed out; source preserved");
          }
        } else {
          errors.push("Media OCR analysis timed out; source preserved");
        }
      }
    }
  }
  if (!sourceUnavailable && result.status === "no_place_evidence" && options.includeMediaEvidence !== false && input.sourceUrl) {
    const budgetMs = remainingMediaTimeoutMs();
    if (budgetMs === undefined || budgetMs > 0) {
      try {
        const recoverVideo = options.videoVenueRecovery ?? (sourceURL => recoverInstagramVideoVenues(sourceURL, fetchBoundedMedia));
        const frames = await runWithOptionalTimeout(() => recoverVideo(input.sourceUrl!), budgetMs, "Video evidence timed out");
        if (frames.length) {
          const analysisBudgetMs = remainingMediaTimeoutMs();
          if (analysisBudgetMs !== undefined && analysisBudgetMs <= 0) {
            throw new Error("Video evidence analysis timed out");
          }
          const ocrText = [effectiveOcrText, ...mediaEvidence.map(item => item.text ?? ""), ...frames.map(frame => frame.quote)].filter(Boolean).join("\n");
          const supplemented = await runWithOptionalTimeout(
            () => analyzeWithProvenance({ caption: effectiveCaption, ocrText }, activeProvenance),
            analysisBudgetMs,
            "Video evidence analysis timed out",
          );
          const preserved = preserveGroundedSemanticResult(result, supplemented);
          if (preserved === supplemented) effectiveOcrText = ocrText;
          result = preserved;
          mediaEvidence.push(...frames.map(frame => ({ kind: "video_keyframe" as const, url: input.sourceUrl!, frameSecond: frame.timestampSeconds, text: frame.quote, textSource: "vision" as const })));
        }
      } catch (error) {
        if (error instanceof AnalysisControlError) throw error;
        errors.push("Video evidence unavailable; source preserved");
      }
    }
  }
  let sourceFailure: SourceRecoveryFailureReason | undefined;
  if (!effectiveCaption.trim() && !effectiveOcrText && !mediaEvidence.some(item => item.text?.trim())) {
    const status = document?.resolution.status;
    sourceFailure = !document && errors.length > 0 ? { kind: "provider_failure", stage: "source" } : { kind: "insufficient_source", reason: status === "blocked_login" ? "login_required"
      : status === "expired" ? "expired" : status === "opaque_unresolved" ? "unresolved_source" : "caption_missing" };
    result = { status: "analysis_pending", venues: [] };
    errors.push("Source content unavailable; analysis remains pending");
  }
  if (result.reason === "source_out_of_bounds") {
    sourceFailure = { kind: "insufficient_source", reason: "source_out_of_bounds" };
    errors.push("Source exceeds analysis length limit; source preserved");
  }
  if (result.status === "analysis_pending" && !sourceFailure) errors.push("Semantic analysis unavailable; source preserved for retry");
  // Grounded caption candidates survive failed optional source/media enrichment.
  // Provider usage retains those failures without blocking successor persistence.
  if (result.status === "ready" && result.venues.length) errors.splice(0);
  else if (result.status !== "analysis_pending") errors.splice(0, sourceFetchErrorCount);
  if (result.status === "no_place_evidence" && errors.length) {
    result = { status: "analysis_pending", venues: [] };
    sourceFailure = { kind: "provider_failure", stage: "media" };
  }
  if (result.status === "no_place_evidence") {
    sourceFailure = { kind: "insufficient_source", reason: "no_place_evidence" };
  }
  const candidates = await enrichCandidatesWithMapsToolsNames(
    semanticRecoveryCandidates(result, url?.href ?? "", { caption: effectiveCaption, ocrText: effectiveOcrText }),
    options,
  );
  return {
    queries: [], searchResults: [], candidates, mediaEvidence, semanticStatus: result.status, semanticInputKey: result.extractionKey,
    sourceResolution: document?.resolution, errors,
    receipt: {
      input: url ? "social_url" : "text", capabilityLevel: mediaEvidence.length ? "media_evidence_recovery" : "metadata_enrichment",
      found: [...(effectiveCaption ? ["source_text"] : []), ...(initialOcrText ? ["ocr_text"] : [])],
      tried: [...(effectiveCaption.trim() || effectiveOcrText || mediaEvidence.some(item => item.text?.trim()) ? ["grounded_semantic_extraction"] : []), ...(result.venues.length ? ["map_identity_verification"] : [])],
      missing: result.status === "analysis_pending" ? ["Analysis pending"] : candidates.flatMap(candidate => candidate.missingInfo),
      output: candidates.length ? "review_candidate" : "source_only_clue",
      nextBestClue: result.reason === "source_out_of_bounds" ? "Source saved. Provide a shorter source or screenshot for analysis." : result.status === "analysis_pending" ? "Source saved; analysis pending. Retry when analysis is available." : candidates.length ? "Confirm the exact place before saving." : "Share a caption, screenshot, or map link that shows the venue name or address.",
      ...(sourceFailure ? { failureReason: sourceFailure } : result.status === "analysis_pending" ? { failureReason: { kind: "provider_failure" as const, stage: "public_search" as const } } : {}),
    },
  };
}

function normalizeDishKey(value: string): string {
  return value.normalize("NFKC").toLowerCase().replace(/臺/g, "台").replace(/\s+/g, "");
}

function resolveVenueDishes(
  venue: SemanticAnalysisResult["venues"][number],
  allVenues: SemanticAnalysisResult["venues"],
  dishMentions: SemanticAnalysisResult["dishMentions"],
  matchName?: string,
): string[] {
  const rawValues: string[] = [];
  if (Array.isArray(venue.dishes)) {
    for (const dish of venue.dishes) {
      if (dish?.value) rawValues.push(dish.value);
    }
  }
  const singleVenue = allVenues.length === 1;
  if (Array.isArray(dishMentions) && dishMentions.length > 0) {
    if (singleVenue) {
      for (const dish of dishMentions) {
        if (dish?.value) rawValues.push(dish.value);
      }
    } else if (rawValues.length === 0) {
      // Multi-venue safety: only attribute a nonPlaceMention dish when its verbatim
      // quote overlaps uniquely with this venue's own quotes (never borrow across venues).
      const venueQuotes = [venue.name, venue.branch, venue.address, venue.transport]
        .filter((f): f is NonNullable<typeof f> => f != null)
        .map(f => f.quote);
      const otherVenuesQuotes = allVenues
        .filter(other => other !== venue)
        .map(other => [other.name, other.branch, other.address, other.transport]
          .filter((f): f is NonNullable<typeof f> => f != null)
          .map(f => f.quote));
      for (const dish of dishMentions) {
        if (!dish?.quote) continue;
        const matchesThis = venueQuotes.some(q => q.includes(dish.quote) || dish.quote.includes(q));
        if (!matchesThis) continue;
        const matchesOther = otherVenuesQuotes.some(quotes =>
          quotes.some(q => q.includes(dish.quote) || dish.quote.includes(q)));
        if (!matchesOther) rawValues.push(dish.value);
      }
    }
  }

  const excludedNames: Array<string | undefined> = [venue.name.value, venue.branch?.value, matchName];
  if (venue.branch?.value) {
    excludedNames.push(`${venue.name.value} ${venue.branch.value}`);
  }
  for (const other of allVenues) {
    excludedNames.push(other.name.value, other.branch?.value);
    if (other.branch?.value) {
      excludedNames.push(`${other.name.value} ${other.branch.value}`);
    }
  }
  const excluded = new Set(
    excludedNames
      .filter((v): v is string => typeof v === "string" && v.trim().length > 0)
      .map(normalizeDishKey),
  );
  const seen = new Set<string>();
  const resolved: string[] = [];
  for (const raw of rawValues) {
    const cleaned = raw.trim().replace(/\s+/g, " ");
    if (
      !cleaned
      || cleaned.length > 80
      || /[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069]|[<>]|(?:https?|javascript|data):/i.test(cleaned)
    ) continue;
    const key = normalizeDishKey(cleaned);
    if (!key || excluded.has(key) || seen.has(key)) continue;
    seen.add(key);
    resolved.push(cleaned);
    if (resolved.length >= 8) break;
  }
  return resolved;
}

export function semanticRecoveryCandidates(
  result: SemanticAnalysisResult,
  sourceURL: string,
  sourceContext?: { caption?: string; ocrText?: string },
): SourceSearchCandidate[] {
  const singleVenue = result.venues.length === 1;
  const textPrice = singleVenue
    ? extractTextPriceHint({
        caption: sourceContext?.caption,
        ocrText: sourceContext?.ocrText,
        priceMentions: result.priceMentions,
      })
    : undefined;
  const captionBookingUrl = singleVenue
    ? extractBookingUrlFromText(sourceContext?.ocrText) ?? extractBookingUrlFromText(sourceContext?.caption)
    : undefined;

  return result.venues.flatMap(venue => {
    const name = [venue.name.value, venue.branch?.value].filter(Boolean).join(" ");
    const semanticSource = venue.address?.value.trim() ? { name: venue.name.value, branch: venue.branch?.value ?? null, address: venue.address.value } : undefined;
    const quotes = [...(sourceURL ? [`Source URL: ${sourceURL}`] : []), ...[venue.name, venue.branch, venue.address, venue.transport]
      .filter(field => field != null).map(field => `Source ${field.source} quote: ${field.quote}`)];
    const options = (venue.mapStatus === "matched" || (semanticSource && venue.mapStatus === "ambiguous")) ? venue.matches : [];
    if (options.length) return options.map(match => {
      const dishes = resolveVenueDishes(venue, result.venues, result.dishMentions, match.name);
      const googlePlaceId = resolveGooglePlaceId(match);
      const quickFacts = buildCandidateQuickFacts({
        venueName: match.name,
        matchedPlace: match,
        verifiedPlaceId: googlePlaceId,
        textPrice,
        captionBookingUrl,
      });
      const suggestedActions = quickFacts
        ? buildSuggestedActions({ hasCandidates: true, quickFacts })
        : undefined;
      const providerEvidence = googlePlaceId
        ? `Google Place ID: ${googlePlaceId}`
        : match.provider === "amap"
          ? `Amap Place ID: ${match.id}`
          : `Catalog Place ID: ${match.id}`;
      return {
        name: match.name, address: match.address, semanticSource,
        latitude: match.latitude, longitude: match.longitude,
        ...(googlePlaceId ? { placeId: googlePlaceId } : {}),
        ...(match.provider ? { placeProvider: match.provider } : {}),
        ...(!googlePlaceId && match.id.trim() ? { providerPlaceId: match.id.trim() } : {}),
        ...(match.types === undefined ? {} : { types: match.types }),
        ...(dishes.length > 0 ? { dishes } : {}),
        evidence: [...quotes, `Extracted venue: ${name}`, `Map identity: ${venue.mapStatus}`, providerEvidence],
        confidence: venue.mapStatus === "matched" ? 0.85 : 0.6,
        missingInfo: ["User confirmation before saving as Map Stamp", ...(venue.mapStatus === "ambiguous" ? ["Choose the correct map candidate"] : [])],
        ...(quickFacts ? { quickFacts } : {}),
        ...(suggestedActions ? { suggestedActions } : {}),
      };
    });
    // For a no-address venue where Places returned a single congruent name/branch
    // candidate, surface Quick Facts with needsBranchConfirmation=true while
    // keeping verified placeId/latitude/longitude strictly absent.
    const noAddressCongruentMatch = !venue.address && venue.mapStatus === "unverified" && venue.matches.length === 1
      ? venue.matches[0]
      : undefined;
    const dishes = resolveVenueDishes(venue, result.venues, result.dishMentions);
    const quickFacts = noAddressCongruentMatch
      ? buildCandidateQuickFacts({
          venueName: name,
          matchedPlace: noAddressCongruentMatch,
          needsBranchConfirmation: true,
          textPrice,
          captionBookingUrl,
        })
      : buildCandidateQuickFacts({
          venueName: name,
          textPrice,
          captionBookingUrl,
        });
    const suggestedActions = quickFacts
      ? buildSuggestedActions({ hasCandidates: true, quickFacts })
      : undefined;
    return [{ name, address: venue.address?.value ?? "", semanticSource,
      ...(dishes.length > 0 ? { dishes } : {}),
      evidence: [...quotes,
      `Map identity: ${venue.mapStatus}`,
      ...venue.matches.map(match => `Conflicting map alternative: ${match.name} — ${match.address}`)],
      confidence: 0.45, missingInfo: ["Map identity not verified", "Verified coordinates", "User confirmation before saving as Map Stamp"],
      ...(quickFacts ? { quickFacts } : {}),
      ...(suggestedActions ? { suggestedActions } : {}),
    }];
  });
}

function buildMapsToolsNameQuery(candidate: SourceSearchCandidate): string {
  const joined = [candidate.name.trim(), candidate.address.trim()].filter(Boolean).join(" ").replace(/\s+/g, " ").trim();
  const chars = Array.from(joined);
  return chars.length <= 200 ? joined : chars.slice(0, 200).join("").trim();
}

async function enrichCandidatesWithMapsToolsNames(
  candidates: SourceSearchCandidate[],
  options: SourceSearchWorkerOptions,
): Promise<SourceSearchCandidate[]> {
  if (candidates.length === 0) return candidates;
  const queries: string[] = [];
  const seenQueries = new Set<string>();
  const queryByIndex = new Map<number, string>();

  for (let idx = 0; idx < candidates.length; idx += 1) {
    const candidate = candidates[idx]!;
    if (candidate.placeProvider === "amap") continue;
    const existingId = candidate.placeId?.trim() || candidate.googlePlaceId?.trim();
    if (existingId && isValidGooglePlaceId(existingId)) continue;
    // Never promote a no-address social candidate to verified placeId/coordinates.
    if (!candidate.address.trim()) continue;
    const query = buildMapsToolsNameQuery(candidate);
    if (!query) continue;
    queryByIndex.set(idx, query);
    if (!seenQueries.has(query) && queries.length < MAPS_TOOLS_MAX_BATCH_SIZE) {
      seenQueries.add(query);
      queries.push(query);
    }
  }
  if (queries.length === 0) return candidates;

  let resolved: MapsToolsResolvedPlace[] | null = null;
  try {
    resolved = await (options.mapsNameResolver ?? resolveNamesWithMapsTools)(queries);
  } catch (error) {
    if (error instanceof AnalysisControlError) throw error;
    resolved = null;
  }
  if (!resolved || resolved.length === 0) return candidates;

  const placeIdByQuery = new Map<string, string>();
  for (const entry of resolved) {
    const queryKey = entry.input.trim();
    if (!queryKey || !isValidGooglePlaceId(entry.placeId)) continue;
    if (!placeIdByQuery.has(queryKey)) {
      placeIdByQuery.set(queryKey, entry.placeId);
    }
  }
  if (placeIdByQuery.size === 0) return candidates;

  const detailsResolver = options.googlePlaceDetailsResolver
    ?? (!options.mapsNameResolver && Boolean(process.env.GOOGLE_PLACES_API_KEY?.trim())
      ? defaultGooglePlaceDetailsResolver
      : undefined);

  const hydratedByPlaceId = new Map<string, PlacesCorroboration>();
  if (detailsResolver) {
    const idsToHydrate = new Set<string>();
    for (let idx = 0; idx < candidates.length; idx += 1) {
      const candidate = candidates[idx]!;
      const existingId = candidate.placeId?.trim() || candidate.googlePlaceId?.trim();
      if (existingId && isValidGooglePlaceId(existingId)) continue;
      if (
        typeof candidate.latitude === "number"
        && Number.isFinite(candidate.latitude)
        && typeof candidate.longitude === "number"
        && Number.isFinite(candidate.longitude)
        && !(candidate.latitude === 0 && candidate.longitude === 0)
      ) {
        continue;
      }
      const query = queryByIndex.get(idx);
      const placeId = query ? placeIdByQuery.get(query) : undefined;
      if (placeId) idsToHydrate.add(placeId);
    }
    for (const placeId of idsToHydrate) {
      try {
        const details = await detailsResolver(placeId);
        if (details) hydratedByPlaceId.set(placeId, details);
      } catch (error) {
        if (error instanceof AnalysisControlError) throw error;
      }
    }
  }

  return candidates.map((candidate, idx) => {
    const existingId = candidate.placeId?.trim() || candidate.googlePlaceId?.trim();
    if (existingId && isValidGooglePlaceId(existingId)) return candidate;
    const query = queryByIndex.get(idx);
    if (!query) return candidate;
    const placeId = placeIdByQuery.get(query);
    if (!placeId) return candidate;
    const details = hydratedByPlaceId.get(placeId);
    const hasHydratedCoords =
      typeof details?.latitude === "number"
      && Number.isFinite(details.latitude)
      && Math.abs(details.latitude) <= 90
      && typeof details?.longitude === "number"
      && Number.isFinite(details.longitude)
      && Math.abs(details.longitude) <= 180
      && !(details.latitude === 0 && details.longitude === 0);
    const missingInfo = hasHydratedCoords
      ? candidate.missingInfo.filter(
          (item) => item !== "Map identity not verified" && item !== "Verified coordinates",
        )
      : candidate.missingInfo;
    return {
      ...candidate,
      ...(hasHydratedCoords
        ? {
            latitude: details!.latitude,
            longitude: details!.longitude,
            ...(details?.address && !candidate.address.trim() ? { address: details.address } : {}),
          }
        : {}),
      placeId,
      googlePlaceId: placeId,
      mapUrl: `https://www.google.com/maps/place/?q=place_id:${encodeURIComponent(placeId)}`,
      evidence: unique([
        ...candidate.evidence,
        ...(details?.evidence ?? []),
        `Google Place ID: ${placeId}`,
        "Resolved place identity via Maps Experience Agent Tools",
      ]),
      missingInfo,
    };
  });
}

export function buildSourceSearchCandidatePersistenceBody(
  candidate: SourceSearchCandidate,
  captureId: string,
  workflowRunId?: string,
): Record<string, unknown> {
  const resolvedPlaceId = candidate.placeId ?? candidate.googlePlaceId;
  const hasValidPlaceId =
    typeof resolvedPlaceId === "string"
    && resolvedPlaceId.trim() === resolvedPlaceId
    && resolvedPlaceId.length > 0
    && resolvedPlaceId.length <= 300
    && !/[\u0000-\u001f\u007f]/.test(resolvedPlaceId);
  const safeMapUrl =
    typeof candidate.mapUrl === "string"
    && candidate.mapUrl.startsWith("https://www.google.com/maps/place/?q=place_id:")
    && candidate.mapUrl.length <= 500
    && !/[\u0000-\u001f\u007f]/.test(candidate.mapUrl)
      ? candidate.mapUrl
      : undefined;
  return {
    capture_id: captureId,
    workflow_run_id: workflowRunId,
    name: candidate.name,
    address: candidate.address,
    city: "",
    latitude: candidate.latitude ?? null,
    longitude: candidate.longitude ?? null,
    evidence: [
      ...candidate.evidence.map((text) => ({ text })),
      ...(candidate.semanticSource ? [{ semantic_source: candidate.semanticSource }] : []),
      ...(hasValidPlaceId
        ? [
            {
              google_place_id: resolvedPlaceId,
              google_types: candidate.types ?? [],
              ...(safeMapUrl ? { map_url: safeMapUrl } : {}),
            },
          ]
        : []),
    ],
    confidence: candidate.confidence,
    missing_info: candidate.missingInfo,
    status: "review",
  };
}

export async function runLegacySourceSearchRecovery(
  input: SourceSearchInput,
  fetchText: FetchText = defaultFetchText,
  fetchMediaEvidence: FetchMediaEvidence = defaultFetchMediaEvidence,
  options: SourceSearchWorkerOptions = {},
): Promise<SourceSearchOutput> {
  const errors: string[] = [];

  // Fast $0 pre-resolver for public Google Maps share links via Maps Experience Agent Tools.
  // Falls back transparently to the standard resolver if unconfigured or unavailable (e.g. 403).
  const rawSourceUrl = input.sourceUrl?.trim();
  if (rawSourceUrl && isGoogleMapsShareUrl(rawSourceUrl)) {
    let resolvedMaps: MapsToolsResolvedPlace[] | null = null;
    try {
      resolvedMaps = await (options.mapsUrlResolver ?? resolveMapsUrlsWithMapsTools)([rawSourceUrl]);
    } catch (error) {
      if (error instanceof AnalysisControlError) throw error;
      resolvedMaps = null;
    }
    const resolvedPlaceId = resolvedMaps?.[0]?.placeId;
    if (resolvedPlaceId && isValidGooglePlaceId(resolvedPlaceId)) {
      let details: PlacesCorroboration | undefined;
      try {
        details = await (options.googlePlaceDetailsResolver ?? defaultGooglePlaceDetailsResolver)(resolvedPlaceId);
      } catch (error) {
        if (error instanceof AnalysisControlError) throw error;
        details = undefined;
      }
      if (
        details?.name
        && details.address
        && typeof details.latitude === "number"
        && typeof details.longitude === "number"
        && Number.isFinite(details.latitude)
        && Number.isFinite(details.longitude)
        && !(details.latitude === 0 && details.longitude === 0)
      ) {
        const candidate: SourceSearchCandidate = {
          name: details.name,
          address: details.address,
          latitude: details.latitude,
          longitude: details.longitude,
          placeId: details.placeId ?? resolvedPlaceId,
          evidence: unique([
            ...(details.evidence ?? []),
            "Resolved Google Maps link via Maps Experience Agent Tools",
          ]),
          confidence: 0.92,
          missingInfo: ["User confirmation before saving as Map Stamp"],
        };
        const sourceResolution: SourceResolution = {
          originalURL: rawSourceUrl,
          resolvedURL: rawSourceUrl,
          redirectChain: [rawSourceUrl],
          canonicalContentID: candidate.placeId,
          status: "resolved",
          title: candidate.name,
        };
        return {
          queries: [],
          searchResults: [],
          candidates: [candidate],
          mediaEvidence: [],
          sourceResolution,
          errors,
          receipt: buildSourceRecoveryReceipt(
            input,
            { resolvedURL: rawSourceUrl, title: candidate.name },
            sourceResolution,
            [],
            [],
            [candidate],
            [],
            errors,
            options.includeMediaEvidence !== false,
            undefined,
          ),
        };
      }
    }
  }

  const sourceDocument = await fetchSourceDocument(
    input.sourceUrl,
    fetchText,
    errors,
    options.sourceDocumentResolver,
    options.persistedSourceResolution,
  );
  const sourceMetadata = sourceDocument?.metadata;
  const sourceResolution = sourceDocument?.resolution;
  let providerFailure: SourceRecoveryFailureReason | undefined = errors.length > 0
    ? { kind: "provider_failure", stage: "source" }
    : undefined;
  const includeMediaEvidence = options.includeMediaEvidence !== false;
  const errorsBeforeMedia = errors.length;
  const mediaEvidence = includeMediaEvidence
    ? await recoverSourceMediaEvidence(sourceMetadata, fetchMediaEvidence, errors)
    : [];
  if (errors.length > errorsBeforeMedia) providerFailure ??= { kind: "provider_failure", stage: "media" };
  const enrichedInput = inputWithSourceMetadata(input, sourceMetadata, sourceResolution);
  const queries = buildSourceRecoveryQueries(enrichedInput).slice(0, input.maxQueries ?? defaultMaxQueries);
  const searchResults: SourceSearchResult[] = [];

  for (const query of queries) {
    try {
      searchResults.push(...await searchPublicWebResults(query, fetchText, maxResultsPerQuery));
    } catch (error) {
      if(error instanceof AnalysisControlError) throw error;
      const message = error instanceof Error ? error.message : "Unknown search error";
      errors.push(`${query}: ${message}`);
      providerFailure ??= { kind: "provider_failure", stage: "public_search" };
    }
  }

  let candidateDrafts = dedupeCandidates([
    ...candidatesFromSourceMetadata(sourceMetadata),
    ...candidatesFromMediaEvidence(mediaEvidence, sourceMetadata),
    ...candidatesFromSearchResults(searchResults),
  ]);
  // Expensive fallback only after the existing evidence routes found no venue.
  // Public captures enter through the authenticated, metered recovery handler.
  if (includeMediaEvidence && candidateDrafts.length === 0 && input.sourceUrl) {
    try {
      const recoverVideo = options.videoVenueRecovery
        ?? (sourceURL => recoverInstagramVideoVenues(sourceURL, fetchBoundedMedia));
      const videoSourceUrl = enrichedInput.sourceUrl ?? input.sourceUrl;
      const venues = await recoverVideo(videoSourceUrl);
      candidateDrafts = venues.filter(venue => isUsableCandidateName(venue.name)).map(venue => ({
        name: venue.name,
        address: "",
        evidence: [
          `Video frame at ${venue.timestampSeconds}s: ${venue.quote}`,
          `Source video: ${videoSourceUrl}`,
          "AI visual extraction; verify the named venue before saving",
        ],
        confidence: 0.44,
        missingInfo: ["Verified address", "Verified coordinates", "User confirmation before saving as Map Stamp"],
      }));
      for (const venue of venues) {
        mediaEvidence.push({ kind: "video_keyframe", url: videoSourceUrl,
          frameSecond: venue.timestampSeconds, text: venue.quote, textSource: "vision" });
      }
    } catch (error) {
      if (error instanceof AnalysisControlError) throw error;
      errors.push("Video venue analysis unavailable; source preserved");
      providerFailure ??= { kind: "provider_failure", stage: "media" };
    }
  }
  const finalizedCandidates = await finalizeCandidates(
    candidateDrafts,
    {
      sourceMetadata,
      mediaEvidence,
      searchResults,
      placesCorroborator: options.placesCorroborator ?? defaultPlacesCorroborator,
      rubricEvaluator: options.rubricEvaluator ?? defaultEvidenceRubricEvaluator,
    },
    errors,
  );
  const candidates = await enrichCandidatesWithMapsToolsNames(finalizedCandidates, options);

  return {
    queries,
    searchResults,
    candidates,
    mediaEvidence,
    sourceResolution,
    errors,
    receipt: buildSourceRecoveryReceipt(
      input,
      sourceMetadata,
      sourceResolution,
      queries,
      searchResults,
      candidates,
      mediaEvidence,
      errors,
      includeMediaEvidence,
      providerFailure,
    ),
  };
}

export function buildSourceRecoveryQueries(input: SourceSearchInput): string[] {
  const queries: string[] = [];
  queries.push(...(input.suggestedSearchQueries ?? []));

  const sourceUrl = input.sourceUrl?.trim();
  const url = sourceUrl ? safeURL(sourceUrl) : undefined;
  const reelId = instagramReelID(url);
  const rawText = cleanText([input.title, input.rawText].filter(Boolean).join(" "));
  const handle = firstSocialHandle(rawText);
  const cityVenue = cityQualifiedVenueClue(rawText);

  if (cityVenue) {
    queries.push(`${cityVenue.name} ${cityVenue.city} 地址`);
    if (handle) queries.push(`${handle} ${cityVenue.name}`);
    queries.push(`${cityVenue.name} 官方 餐廳 訂位`);
  }

  if (reelId) {
    queries.push(`instagram reel ${reelId} place`);
    queries.push(`${reelId} restaurant venue`);
  } else if (url?.host) {
    queries.push(`${url.host} ${url.pathname.split("/").filter(Boolean).at(-1) ?? ""} place`.trim());
  }

  if (handle) queries.push(`@${handle} address`);

  if (rawText) queries.push(`"${rawText.slice(0, 80)}" place`);

  const canonicalURL = canonicalSearchURL(url);
  if (canonicalURL) queries.push(`"${canonicalURL}"`);

  return unique(queries).filter(Boolean).slice(0, defaultMaxQueries);
}

function inputWithSourceMetadata(
  input: SourceSearchInput,
  metadata: SourceMetadata | undefined,
  resolution: SourceResolution | undefined,
): SourceSearchInput {
  if (!metadata && !resolution) return input;
  const metadataText = [metadata?.title, metadata?.description].filter(Boolean).join("\n");
  // Exact caption text can recover an unindexed Reel through a public mirror.
  // Keep caller queries first and share the existing four-query budget.
  const sourceURL = safeURL(resolution?.resolvedURL ?? metadata?.resolvedURL ?? input.sourceUrl ?? "");
  const quotedCaption = decodeHTML(metadata?.title ?? "").match(/\bon\s+Instagram:\s*["“]([^"”]+)/i)?.[1]
    // Persisted captures may still have the old creator-only Twitter title.
    ?? decodeHTML(metadata?.description ?? "").match(/\bon\s+[^:\n]{1,80}:\s*["“]([^"”]+)/i)?.[1];
  const caption = sourceURL && hostMatchesDomain(normalizedHostname(sourceURL), "instagram.com")
    ? quotedCaption?.split(/[#\n\r]/, 1)[0]?.trim()
    : undefined;
  const captionQuery = caption && caption.length >= 12 && caption.length <= 160
    && !cityQualifiedVenueClue(cleanText([input.title, input.rawText, metadataText].filter(Boolean).join(" ")))
    ? `"${caption}" place`
    : undefined;
  return {
    ...input,
    suggestedSearchQueries: unique([...(input.suggestedSearchQueries ?? []), ...(captionQuery ? [captionQuery] : [])]),
    sourceUrl: resolution?.resolvedURL ?? metadata?.resolvedURL ?? input.sourceUrl,
    title: [input.title, metadata?.title].filter(Boolean).join(" "),
    rawText: [input.rawText, metadataText].filter(Boolean).join("\n"),
  };
}

export function parseDuckDuckGoResults(html: string, query: string): SourceSearchResult[] {
  const results: SourceSearchResult[] = [];
  const blocks = html.match(/<div[^>]+class="[^"]*result[^"]*"[\s\S]*?(?=<div[^>]+class="[^"]*result[^"]*"|$)/gi) ?? [];

  for (const block of blocks) {
    const linkMatch = block.match(/<a[^>]+class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/i);
    if (!linkMatch) continue;

    const snippetMatch = block.match(/<a[^>]+class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)<\/a>/i) ??
      block.match(/<div[^>]+class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)<\/div>/i);

    const title = cleanText(stripTags(linkMatch[2]));
    if (!title) continue;

    results.push({
      query,
      title,
      url: normalizeDuckDuckGoURL(decodeHTML(linkMatch[1])),
      snippet: snippetMatch ? cleanText(stripTags(snippetMatch[1])) : undefined,
    });
  }

  return results;
}

function candidatesFromSourceMetadata(metadata: SourceMetadata | undefined): SourceSearchCandidate[] {
  if (!metadata) return [];
  const evidenceText = decodedMetadataText(metadata);
  const address = addressFromText(evidenceText);
  const venueClue = sourceMetadataVenueClue(evidenceText);
  const pinnedNames = address ? [] : pinnedStoreNames(evidenceText);
  const name = address
    ? sourceMetadataPlaceName(evidenceText, address)
    : venueClue?.name;
  const names = pinnedNames.length > 0 ? pinnedNames : name && isUsableCandidateName(name) ? [name] : [];
  if (names.length === 0) return [];

  const hasStreetAddress = Boolean(address);
  const area = hasStreetAddress ? undefined : venueClue?.area ?? taiwanAreaClue(evidenceText);

  return names.map(name => ({
    name,
    address: address ?? area ?? "",
    evidence: [
      hasStreetAddress
        ? "Source metadata contains explicit place/address evidence"
        : "Source metadata contains a venue name without a street address",
      metadata.title ? `Source metadata title: ${cleanText(metadata.title)}` : "",
      metadata.description ? `Source metadata description: ${cleanText(metadata.description)}` : "",
      metadata.resolvedURL ? `Source metadata URL: ${metadata.resolvedURL}` : "",
      !hasStreetAddress && area ? `Area clue from source metadata: ${area}` : "",
    ].filter(Boolean),
    confidence: hasStreetAddress ? 0.62 : 0.46,
    missingInfo: hasStreetAddress
      ? [
        "Confirm exact address",
        "Verified coordinates",
        "Source metadata-derived candidate; verify before saving",
      ]
      : [
        "Confirm exact street address",
        "Verified coordinates",
        "Places corroboration or Maps refine before saving",
        "User confirmation before saving as Map Stamp",
      ],
  }));
}

// A pin explicitly naming a store can carry several branches in one flattened
// caption. Stop at the store suffix, retaining branch identity and excluding
// the narrative that follows. City/category pins alone are not venue evidence.
function pinnedStoreNames(text: string): string[] {
  const names: string[] = [];
  for (const segment of instagramCaptionBody(text).split(/[📍📌]/u).slice(1)) {
    const name = segment.trim().match(/^([A-Za-z\u4e00-\u9fff][A-Za-z0-9_\u4e00-\u9fff &'().-]{1,59}?店(?:\s+[A-Za-z0-9_\u4e00-\u9fff.-]{1,15}店)?)(?=$|[\s，。！？!?；;#])/u)?.[1];
    if (!name || !isUsableCandidateName(name) || looksLikeAreaOnlyName(name)
      || looksLikeCreatorDiaryTitle(name)
      || isGenericPinnedStore(name)
      || /推薦|推荐|這間|这间|那間|那间|必吃|必訪|必访|打卡|好吃/.test(name)) continue;
    names.push(name);
  }
  return unique(names).slice(0, 5);
}

function isGenericPinnedStore(name: string): boolean {
  const normalized = name.replace(/臺/g, "台");
  const area = taiwanAreaClue(normalized);
  const withoutArea = area && normalized.startsWith(area)
    ? normalized.slice(area.length).replace(/^市/, "").trim()
    : normalized;
  return /^(?:(?:附近|路邊|路边|當地|当地|本地)(?:的)?)?(?:咖啡|拉麵|拉面|餐|飯|饭|書|书|甜點|甜点|茶|酒|小吃|飲料|饮料|早餐|便當|便当|火鍋|火锅)店$/.test(withoutArea);
}

function candidatesFromMediaEvidence(
  mediaEvidence: SourceMediaEvidence[],
  metadata: SourceMetadata | undefined,
): SourceSearchCandidate[] {
  const candidates: SourceSearchCandidate[] = [];
  const evidenceText = mediaEvidence
    .map((item) => item.text)
    .filter(Boolean)
    .join("\n");
  if (!evidenceText) return candidates;

  const address = addressFromText(evidenceText);
  const name = mediaEvidencePlaceName(evidenceText, address);
  if (!name || !isUsableCandidateName(name)) return candidates;

  candidates.push({
    name,
    address: address ?? "",
    evidence: [
      "Server media analysis produced place-bearing text",
      ...mediaEvidenceTextEvidence(mediaEvidence),
      metadata?.imageURL ? `Source thumbnail URL: ${metadata.imageURL}` : "",
      metadata?.videoURL ? `Source video URL: ${metadata.videoURL}` : "",
    ].filter(Boolean),
    confidence: address ? 0.58 : 0.44,
    missingInfo: [
      address ? "Confirm exact address" : "Verified address",
      "Verified coordinates",
      "Media-derived candidate; corroborate with Places before saving",
    ],
  });

  return candidates;
}

function buildSourceRecoveryReceipt(
  input: SourceSearchInput,
  metadata: SourceMetadata | undefined,
  sourceResolution: SourceResolution | undefined,
  queries: string[],
  searchResults: SourceSearchResult[],
  candidates: SourceSearchCandidate[],
  mediaEvidence: SourceMediaEvidence[],
  errors: string[],
  includeMediaEvidence: boolean,
  providerFailure: SourceRecoveryFailureReason | undefined,
): SourceRecoveryReceipt {
  const found: string[] = [];
  const tried: string[] = [];
  const missing = new Set<string>();

  const sourceURL = input.sourceUrl?.trim();
  const parsedURL = sourceURL ? safeURL(sourceURL) : undefined;
  const inputKind = parsedURL && isPlacePlatformURL(parsedURL)
    ? "social_url"
    : parsedURL
      ? "web_url"
      : "text";

  if (sourceURL) found.push("source_url");
  if (sourceResolution?.status === "resolved") found.push("source_resolution");
  if (input.rawText?.trim()) found.push("user_shared_text");
  if (metadata?.title || metadata?.description) found.push("public_metadata");
  if (metadata?.imageURL) found.push("public_thumbnail_url");
  if (metadata?.videoURL) found.push("public_video_url");
  if (mediaEvidence.some((item) => item.kind === "thumbnail")) found.push("public_thumbnail_fetch");
  if (mediaEvidence.some((item) => item.kind === "video_keyframe")) found.push("server_keyframe_extraction");
  if (searchResults.length > 0) found.push("search_results");
  if (candidates.some((candidate) => candidate.address)) found.push("explicit_address");
  if (candidates.length > 0) found.push("review_candidate");

  if (sourceURL) {
    tried.push("source_resolution");
    tried.push("public_source_metadata");
  }
  if (includeMediaEvidence && (metadata?.imageURL || metadata?.videoURL)) tried.push("public_media_fetch");
  if (includeMediaEvidence && metadata?.videoURL) tried.push("server_keyframe_extraction");
  if (queries.length > 0) tried.push("public_search");
  if (candidates.length > 0) tried.push("candidate_quality_gate");
  if (errors.length > 0) tried.push("error_capture");

  for (const candidate of candidates) {
    for (const item of candidate.missingInfo) missing.add(item);
  }

  if (candidates.length === 0) {
    missing.add("Verified venue name");
    missing.add("Verified address");
    missing.add("Verified coordinates");
  } else if (candidates.every((candidate) => !candidate.address)) {
    missing.add("Verified address");
    missing.add("Verified coordinates");
  }

  if (sourceResolution?.status === "blocked_login") missing.add("Public page without a login wall");
  if (sourceResolution?.status === "expired") missing.add("Unexpired source link");
  if (sourceResolution?.status === "opaque_unresolved") missing.add("Canonical source URL or readable share evidence");

  let failureReason: SourceRecoveryFailureReason | undefined;
  if (candidates.length === 0) {
    // Confirmed source dispositions are evidence gaps, even if fallback search
    // also fails. Provider failures are tracked by stage, never by raw messages.
    if (sourceResolution?.status === "blocked_login") {
      failureReason = { kind: "insufficient_source", reason: "login_required" };
    } else if (sourceResolution?.status === "expired") {
      failureReason = { kind: "insufficient_source", reason: "expired" };
    } else if (sourceResolution?.status === "opaque_unresolved") {
      failureReason = { kind: "insufficient_source", reason: "unresolved_source" };
    } else if (providerFailure) {
      failureReason = providerFailure;
    } else if (sourceURL && !input.rawText?.trim() && !metadata?.description?.trim()
      && !mediaEvidence.some(item => item.text?.trim())) {
      failureReason = { kind: "insufficient_source", reason: "caption_missing" };
    } else {
      failureReason = { kind: "insufficient_source", reason: "no_place_evidence" };
    }
  }

  return {
    input: inputKind,
    capabilityLevel: mediaEvidence.some((item) => item.kind === "video_keyframe")
      ? "media_evidence_recovery"
      : candidates.some((candidate) =>
        candidate.evidence.some((item) => item.startsWith("Source metadata contains")),
      )
        ? "metadata_enrichment"
        : "public_search_recovery",
    found: unique(found),
    tried: unique(tried),
    missing: unique([...missing]),
    output: candidates.length > 0
      ? "review_candidate"
      : sourceURL || searchResults.length > 0 || errors.length > 0
        ? "source_only_clue"
        : "diagnostic_only",
    nextBestClue: nextBestClue(candidates),
    ...(failureReason ? { failureReason } : {}),
  };
}

function isPlacePlatformURL(url: URL): boolean {
  const host = url.hostname.toLowerCase();
  return [
    "instagram.com",
    "threads.net",
    "threads.com",
    "x.com",
    "twitter.com",
    "tiktok.com",
    "youtube.com",
    "youtu.be",
    "reddit.com",
    "redd.it",
    "xiaohongshu.com",
    "xhslink.com",
    "douyin.com",
    "iesdouyin.com",
    "dianping.com",
    "dpurl.cn",
    "meituan.com",
    "ele.me",
  ].some((domain) => host === domain || host.endsWith(`.${domain}`));
}

function nextBestClue(candidates: SourceSearchCandidate[]): string {
  if (candidates.length === 0) {
    return "Share a screenshot, caption text, or map link that shows the venue name or address.";
  }
  if (candidates.every((candidate) => !candidate.address)) {
    return "Confirm with a Google Maps or Apple Maps link before saving this place.";
  }
  if (candidates.some((candidate) => candidate.missingInfo.includes("Verified coordinates"))) {
    return "Review the candidate and run Places refine before turning it into a saved map memory.";
  }
  return "Review the evidence before saving.";
}

export function candidatesFromSearchResults(results: SourceSearchResult[]): SourceSearchCandidate[] {
  const candidates: SourceSearchCandidate[] = [];
  const seen = new Set<string>();

  for (const result of results) {
    if (!isReviewableSearchResult(result)) continue;

    const name = candidateNameFromResult(result);
    if (!name) continue;

    const address = addressFromText(`${result.title}\n${result.snippet ?? ""}`) ?? "";
    const key = `${canonicalName(name)}|${canonicalName(address)}`;
    if (seen.has(key)) continue;
    seen.add(key);

    const evidence = [
      `Search query: ${result.query}`,
      `Search result title: ${result.title}`,
      result.snippet ? `Search result snippet: ${result.snippet}` : "",
      result.url ? `Search result URL: ${result.url}` : "",
    ].filter(Boolean);

    candidates.push({
      name,
      address,
      evidence,
      confidence: address ? 0.52 : 0.38,
      missingInfo: [
        address ? "Confirm exact address" : "Verified address",
        "Verified coordinates",
        "Search-derived candidate; verify source before saving",
      ],
    });
  }

  return candidates.slice(0, 5);
}

function dedupeCandidates(candidates: SourceSearchCandidate[]): SourceSearchCandidate[] {
  const seen = new Set<string>();
  const result: SourceSearchCandidate[] = [];
  for (const candidate of candidates) {
    const key = `${canonicalName(candidate.name)}|${canonicalName(candidate.address)}`;
    if (seen.has(key)) continue;
    seen.add(key);
    result.push(candidate);
  }
  return result.slice(0, 5);
}

async function finalizeCandidates(
  candidates: SourceSearchCandidate[],
  context: {
    sourceMetadata?: SourceMetadata;
    mediaEvidence: SourceMediaEvidence[];
    searchResults: SourceSearchResult[];
    placesCorroborator: PlacesCorroborator;
    rubricEvaluator: EvidenceRubricEvaluator;
  },
  errors: string[],
): Promise<SourceSearchCandidate[]> {
  const finalized: SourceSearchCandidate[] = [];

  for (const candidate of candidates) {
    let next = { ...candidate, evidence: [...candidate.evidence], missingInfo: [...candidate.missingInfo] };
    try {
      const places = await context.placesCorroborator(next);
      if (places) next = applyPlacesCorroboration(next, places);
    } catch (error) {
      if(error instanceof AnalysisControlError) throw error;
      const message = error instanceof Error ? error.message : "Unknown Places corroboration error";
      errors.push(`places corroboration ${candidate.name}: ${message}`);
    }

    const verdict = await context.rubricEvaluator({
      sourceMetadata: context.sourceMetadata,
      mediaEvidence: context.mediaEvidence,
      searchResults: context.searchResults,
      candidate: next,
    });
    next = applyRubricVerdict(next, verdict);
    finalized.push(next);
  }

  return finalized.slice(0, 5);
}

function applyPlacesCorroboration(
  candidate: SourceSearchCandidate,
  places: PlacesCorroboration,
): SourceSearchCandidate {
  const evidence = [
    ...candidate.evidence,
    ...(places.evidence ?? []),
    places.placeId ? `Places corroboration place_id: ${places.placeId}` : "",
    places.address ? `Places corroboration address: ${places.address}` : "",
  ].filter(Boolean);
  const hasCoordinates = typeof places.latitude === "number" && typeof places.longitude === "number";
  return {
    ...candidate,
    name: places.name?.trim() || candidate.name,
    address: places.address?.trim() || candidate.address,
    latitude: hasCoordinates ? places.latitude : candidate.latitude,
    longitude: hasCoordinates ? places.longitude : candidate.longitude,
    placeId: places.placeId ?? candidate.placeId,
    evidence: unique(evidence),
    confidence: Math.min(0.95, candidate.confidence + (places.confidenceBoost ?? 0.18)),
    missingInfo: candidate.missingInfo.filter((item) => {
      if (places.address && item === "Verified address") return false;
      if (hasCoordinates && item === "Verified coordinates") return false;
      return true;
    }),
  };
}

function applyRubricVerdict(
  candidate: SourceSearchCandidate,
  verdict: EvidenceRubricVerdict,
): SourceSearchCandidate {
  const missing = unique([...candidate.missingInfo, ...verdict.missingInfo]);
  return {
    ...candidate,
    evidence: unique([
      ...candidate.evidence,
      `Rubric verdict: ${verdict.evidenceTier}`,
      `Confidence reason: ${verdict.confidenceReason}`,
    ]),
    missingInfo: missing,
  };
}

async function defaultEvidenceRubricEvaluator(input: EvidenceRubricInput): Promise<EvidenceRubricVerdict> {
  const externalVerdict = await externalEvidenceRubricEvaluator(input);
  return externalVerdict ?? deterministicEvidenceRubricEvaluator(input);
}

function deterministicEvidenceRubricEvaluator(input: EvidenceRubricInput): EvidenceRubricVerdict {
  const evidenceText = input.candidate.evidence.join("\n");
  const hasMetadata = input.candidate.evidence.some((item) => item.includes("Source metadata"));
  const hasMediaText = input.mediaEvidence.some((item) => item.text?.trim());
  const hasSearch = input.candidate.evidence.some((item) => item.includes("Search result"));
  const hasPlaces = input.candidate.evidence.some((item) => item.includes("Places corroboration"));
  const hasAddress = Boolean(input.candidate.address);
  const hasCoordinates = typeof input.candidate.latitude === "number" && typeof input.candidate.longitude === "number";

  if (hasPlaces && hasAddress && hasCoordinates) {
    return {
      evidenceTier: "corroborated",
      confidenceReason: "source evidence produced a candidate and Places corroborated address/coordinates",
      missingInfo: ["User confirmation before saving as Map Stamp"],
    };
  }

  if ((hasMetadata || hasMediaText || hasSearch) && hasAddress) {
    return {
      evidenceTier: "likely",
      confidenceReason: "place name and address are cited, but coordinates still need Places verification",
      missingInfo: ["Verified coordinates", "User confirmation before saving as Map Stamp"],
    };
  }

  if (hasMetadata || hasMediaText || hasSearch || evidenceText) {
    return {
      evidenceTier: "weak",
      confidenceReason: "Savvy found place-bearing clues, but not enough proof for a map-ready candidate",
      missingInfo: ["Verified address", "Verified coordinates", "User confirmation before saving as Map Stamp"],
    };
  }

  return {
    evidenceTier: "source_only",
    confidenceReason: "source was preserved, but no reliable place evidence was extracted",
    missingInfo: ["Verified venue name", "Verified address", "Verified coordinates"],
  };
}

async function externalEvidenceRubricEvaluator(input: EvidenceRubricInput): Promise<EvidenceRubricVerdict | undefined> {
  const rawURL = process.env.SAVE_EVIDENCE_RUBRIC_URL?.trim();
  if (!rawURL) return undefined;
  const url = safeURL(rawURL);
  if (!url || !(await isSafePublicHTTPURL(url))) return undefined;

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8_000);
  try {
    return await analysisFetch("rubric", url.toString(), {
      method: "POST",
      headers: {
        "User-Agent": "Savvy evidence rubric/1.0",
        "Accept": "application/json",
        "Content-Type": "application/json",
        ...(process.env.SAVE_EVIDENCE_RUBRIC_TOKEN
          ? { "Authorization": `Bearer ${process.env.SAVE_EVIDENCE_RUBRIC_TOKEN}` }
          : {}),
      },
      redirect: "manual",
      signal: controller.signal,
      body: JSON.stringify(evidenceRubricProjection(input)),
    }, async response => {
      if (isRedirectResponse(response) || !response.ok) throw new Error("Rubric provider unavailable");
      const body = JSON.parse(await boundedResponseText(response, 64_000)) as unknown;
      const verdict = normalizeRubricVerdict(body);
      if (!verdict) throw new Error("Invalid rubric verdict");
      return verdict;
    });
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return undefined;
  } finally {
    clearTimeout(timeout);
  }
}

function evidenceRubricProjection(input: EvidenceRubricInput): object {
  return {
    source: {
      title: input.sourceMetadata?.title?.slice(0, 500),
      description: input.sourceMetadata?.description?.slice(0, 1_000),
      resolved_url_host: input.sourceMetadata?.resolvedURL ? safeURL(input.sourceMetadata.resolvedURL)?.host : undefined,
      has_image: Boolean(input.sourceMetadata?.imageURL),
      has_video: Boolean(input.sourceMetadata?.videoURL),
    },
    candidate: {
      name: input.candidate.name,
      address: input.candidate.address,
      has_coordinates: typeof input.candidate.latitude === "number" && typeof input.candidate.longitude === "number",
      evidence: input.candidate.evidence.slice(0, 12).map((item) => redactURLs(item).slice(0, 500)),
      missing_info: input.candidate.missingInfo.slice(0, 12),
    },
    media_evidence: input.mediaEvidence
      .filter((item) => item.text?.trim())
      .slice(0, 6)
      .map((item) => ({
        kind: item.kind,
        text_source: item.textSource,
        frame_second: item.frameSecond,
        text: redactURLs(cleanText(item.text ?? "")).slice(0, 1_000),
      })),
    search_results: input.searchResults.slice(0, 6).map((item) => ({
      title: item.title.slice(0, 300),
      url_host: item.url ? safeURL(item.url)?.host : undefined,
      snippet: item.snippet ? redactURLs(item.snippet).slice(0, 500) : undefined,
    })),
  };
}

function redactURLs(value: string): string {
  return value.replace(/https?:\/\/[^\s)]+/gi, "[redacted_url]");
}

function normalizeRubricVerdict(value: unknown): EvidenceRubricVerdict | undefined {
  if (!value || typeof value !== "object") return undefined;
  const record = value as Record<string, unknown>;
  const tier = typeof record.evidence_tier === "string"
    ? record.evidence_tier
    : typeof record.evidenceTier === "string"
      ? record.evidenceTier
      : undefined;
  if (tier !== "source_only" && tier !== "weak" && tier !== "likely" && tier !== "corroborated") return undefined;
  const reason = typeof record.confidence_reason === "string"
    ? record.confidence_reason
    : typeof record.confidenceReason === "string"
      ? record.confidenceReason
      : undefined;
  if (!reason?.trim()) return undefined;
  const missing = Array.isArray(record.missing_info)
    ? record.missing_info
    : Array.isArray(record.missingInfo)
      ? record.missingInfo
      : [];
  return {
    evidenceTier: tier,
    confidenceReason: cleanText(reason).slice(0, 500),
    missingInfo: unique(missing.filter((item): item is string => typeof item === "string").map(cleanText).filter(Boolean)).slice(0, 12),
  };
}

export async function defaultGooglePlaceDetailsResolver(placeId: string): Promise<PlacesCorroboration | undefined> {
  const key = process.env.GOOGLE_PLACES_API_KEY?.trim();
  if (!key || !isValidGooglePlaceId(placeId)) return undefined;
  const params = new URLSearchParams({
    place_id: placeId,
    fields: "place_id,name,formatted_address,geometry",
    key,
  });
  const url = `https://maps.googleapis.com/maps/api/place/details/json?${params.toString()}`;
  return trackAnalysisOperation({ operation: "google_places" }, async () => {
    const response = await fetch(url, {
      headers: {
        "User-Agent": "Savvy Places corroborator/1.0",
        "Accept": "application/json",
      },
      redirect: "manual",
      signal: AbortSignal.timeout(8_000),
    });
    if (isRedirectResponse(response) || !response.ok) {
      await response.body?.cancel().catch(() => {});
      return undefined;
    }
    const body = JSON.parse(await boundedResponseText(response, 512_000)) as {
      status?: string;
      result?: {
        place_id?: string;
        name?: string;
        formatted_address?: string;
        geometry?: { location?: { lat?: number; lng?: number } };
      };
    };
    if (body.status !== "OK" || !body.result) return undefined;
    const latitude = body.result.geometry?.location?.lat;
    const longitude = body.result.geometry?.location?.lng;
    return {
      name: body.result.name,
      address: body.result.formatted_address,
      latitude: typeof latitude === "number" ? latitude : undefined,
      longitude: typeof longitude === "number" ? longitude : undefined,
      placeId: body.result.place_id ?? placeId,
      confidenceBoost: 0.35,
      evidence: ["Verified place details by canonical Google Place ID"],
    };
  });
}

export async function defaultPlacesCorroborator(candidate: SourceSearchCandidate): Promise<PlacesCorroboration | undefined> {
  const key = process.env.GOOGLE_PLACES_API_KEY;
  if (!key) return undefined;
  const query = [candidate.name, candidate.address].filter(Boolean).join(" ");
  if (!query.trim()) return undefined;
  const params = new URLSearchParams({
    query,
    key,
    fields: "place_id,name,formatted_address,geometry",
  });
  const url = `https://maps.googleapis.com/maps/api/place/textsearch/json?${params.toString()}`;
  return trackAnalysisOperation({operation:"google_places"}, async () => {
  const response = await fetch(url, {
    headers: {
      "User-Agent": "Savvy Places corroborator/1.0",
      "Accept": "application/json",
    },
    redirect: "manual",
    signal: AbortSignal.timeout(10_000),
  });
  if (isRedirectResponse(response) || !response.ok) {
    await response.body?.cancel().catch(() => {});
    throw new Error("Places provider unavailable");
  }
  const body = JSON.parse(await boundedResponseText(response, 512_000)) as {
    status?: string;
    results?: Array<{
      place_id?: string;
      name?: string;
      formatted_address?: string;
      geometry?: { location?: { lat?: number; lng?: number } };
    }>;
  };
  if (!["OK", "ZERO_RESULTS"].includes(body.status ?? "")) throw new Error("Places provider unavailable");
  const result = body.results?.[0];
  if (!result) return undefined;
  const latitude = result.geometry?.location?.lat;
  const longitude = result.geometry?.location?.lng;
  return {
    name: result.name,
    address: result.formatted_address,
    latitude: typeof latitude === "number" ? latitude : undefined,
    longitude: typeof longitude === "number" ? longitude : undefined,
    placeId: result.place_id,
    confidenceBoost: 0.22,
    evidence: ["Places resolver matched the candidate by name/address query"],
  };
  });
}

function mediaEvidencePlaceName(text: string, address?: string): string | undefined {
  const lines = text
    .split(/\n|\r|[。！？!?]/)
    .map(cleanMetadataPlaceLine)
    .filter((line) => line && !looksLikeHours(line));
  if (address) {
    const addressLineIndex = lines.findIndex((line) => line.includes(address) || address.includes(line));
    const beforeAddress = addressLineIndex >= 0 ? lines.slice(0, addressLineIndex) : lines;
    return beforeAddress.reverse().find((line) => isUsableCandidateName(line));
  }
  return lines.find((line) => isUsableCandidateName(line));
}

function mediaEvidenceTextEvidence(mediaEvidence: SourceMediaEvidence[]): string[] {
  return mediaEvidence.flatMap((item) => {
    if (!item.text?.trim()) return [];
    const label = item.textSource === "vision" ? "AI video frame" : item.textSource === "asr" ? "ASR transcript" : "Keyframe OCR";
    const frame = typeof item.frameSecond === "number" ? ` at ${item.frameSecond}s` : "";
    return [`${label}${frame}: ${cleanText(item.text).slice(0, 240)}`];
  });
}

function sourceMetadataPlaceName(text: string, address: string): string | undefined {
  const addressIndex = metadataAddressIndex(text, address);
  if (addressIndex < 0) return undefined;

  const beforeAddress = text.slice(0, addressIndex);
  const candidates = instagramCaptionBody(beforeAddress)
    .split(/\n/)
    .flatMap((line) => {
      const labeled = storeLabeledVenueName(line);
      if (labeled) return [labeled];
      return line.split(/["“”「」『』]/)
        .map(cleanMetadataPlaceLine)
        .filter((name) => isUsableCandidateName(name) && !looksLikeHours(name) && !looksLikeCreatorDiaryTitle(name));
    });

  const candidate = candidates.at(-1);
  const handleName = instagramCaptionVenueHandleName(beforeAddress);
  if (handleName && (!candidate || looksLikeContextCandidateLine(candidate))) return handleName;
  return candidate;
}

function sourceMetadataVenueClue(text: string): { name: string; area?: string } | undefined {
  const caption = instagramCaptionBody(text);
  const ownerTitle = instagramOwnerTitle(text);
  const area = taiwanAreaClue(caption) ?? taiwanAreaClue(text);
  const labeled = storeLabeledVenueName(caption);
  const quoted = quotedCJKVenueNames(caption)
    .filter((name) => !sameCanonicalName(name, ownerTitle) && looksLikeVenueQuotedName(name));
  const name = labeled ?? quoted[0];
  if (!name || !isUsableCandidateName(name)) return undefined;
  if (!labeled && (sameCanonicalName(name, ownerTitle) || looksLikeCreatorDiaryTitle(name) || looksLikeAreaOnlyName(name))) {
    return undefined;
  }
  return area ? { name, area } : { name };
}

function instagramCaptionBody(text: string): string {
  return text.match(/\bon\s+Instagram:\s*["“”']?([\s\S]*)/i)?.[1] ?? text;
}

function instagramOwnerTitle(text: string): string | undefined {
  const title = text.match(/^(.{2,80}?)\s+on\s+Instagram\s*:/i)?.[1]?.trim();
  return title ? cleanText(title) : undefined;
}

function storeLabeledVenueName(text: string): string | undefined {
  const quoted = text.match(/店名\s*[:：]?\s*[「『《"“]\s*([^」』》"”]{2,40})\s*[」』》"”]/);
  if (quoted) {
    const name = cleanQuotedVenueName(quoted[1]);
    if (name && isUsableCandidateName(name) && !looksLikeAreaOnlyName(name)) {
      return name;
    }
  }

  const plain = text.match(/店名\s*[:：]\s*([^\n\r#@📍]{2,40})/);
  if (!plain) return undefined;
  const name = cleanQuotedVenueName(plain[1]);
  if (!name || !isUsableCandidateName(name) || looksLikeAreaOnlyName(name)) {
    return undefined;
  }
  return name;
}

function quotedCJKVenueNames(text: string): string[] {
  const names: string[] = [];
  for (const match of text.matchAll(/[「『《]\s*([^」』》\n\r]{2,40})\s*[」』》]/g)) {
    const name = cleanQuotedVenueName(match[1]);
    if (name) names.push(name);
  }
  return unique(names);
}

function cleanQuotedVenueName(value: string): string {
  return cleanText(value)
    .replace(/^(?:店名|店家)\s*[:：]?\s*/, "")
    .replace(/[📍#].*$/, "")
    .replace(/\s+/g, " ")
    .trim();
}

function looksLikeVenueQuotedName(name: string): boolean {
  if (!isUsableCandidateName(name) || looksLikeCreatorDiaryTitle(name) || looksLikeAreaOnlyName(name)) {
    return false;
  }
  if (looksLikeQuotedMarketingOrDish(name)) return false;
  return /店|亭|屋|館|馆|樓|楼|苑|莊|庄|居|坊|室|堂|軒|轩|閣|阁|庵|邸|燒肉|烧肉|火鍋|火锅|壽司|寿司|拉麵|拉面|咖啡|餐廳|餐厅|食堂|酒場|酒吧|麵店|飯店|酒店/.test(name);
}

function looksLikeCreatorDiaryTitle(name: string): boolean {
  return /日記|食記|味蕾|foodie|blogger|探店筆記|的味蕾/i.test(name) ||
    /^@[A-Za-z0-9._]{3,30}$/.test(name) ||
    /^[A-Za-z0-9]+[._][A-Za-z0-9._]{1,29}$/.test(name);
}

function looksLikeAreaOnlyName(name: string): boolean {
  return /^(?:台北|臺北|台中|臺中|台南|臺南|高雄|新北|桃園|新竹)?(?:市)?[\u4e00-\u9fff]{0,4}(?:區|区|市)$/.test(name);
}

function looksLikeQuotedMarketingOrDish(name: string): boolean {
  return /分鐘|現烤|招牌|必點|吐司|沾醬|爆紅|打卡|幸福|入口|控不能/.test(name);
}

function taiwanAreaClue(text: string): string | undefined {
  const match = text.match(/(台北|臺北|台中|臺中|台南|臺南|高雄|新北|桃園|新竹)(?:市)?(\s*[\u4e00-\u9fff]{1,3}(?:區|区))?/);
  if (!match) return undefined;
  const city = normalizeTaiwanCity(match[1]);
  const district = (match[2] ?? "").replace(/\s+/g, "").replace(/区$/, "區");
  return `${city}${district}`;
}

function sameCanonicalName(left: string | undefined, right: string | undefined): boolean {
  if (!left || !right) return false;
  return canonicalName(left) === canonicalName(right);
}

function metadataAddressIndex(text: string, address: string): number {
  const exact = text.indexOf(address);
  if (exact >= 0) return exact;
  const firstAddressLine = address.split(/\n|\r|,/)[0]?.trim();
  return firstAddressLine ? text.indexOf(firstAddressLine) : -1;
}

function instagramCaptionVenueHandleName(beforeAddress: string): string | undefined {
  const caption = beforeAddress.match(/\bon\s+Instagram:\s*["“]?([\s\S]*)/i)?.[1];
  if (!caption) return undefined;

  const firstHandle = [...caption.matchAll(/@([A-Za-z0-9._]{3,30})/g)]
    .map((match) => match[1])
    .find((handle) => !isContextSocialHandle(handle));
  return firstHandle ? venueNameFromHandle(firstHandle) : undefined;
}

function isContextSocialHandle(handle: string): boolean {
  const lowered = handle.toLowerCase();
  if (["instagram", "reels", "reel", "explore", "threads", "tiktok"].includes(lowered)) return true;
  if (/\d{5,}/.test(lowered)) return true;
  return false;
}

function venueNameFromHandle(handle: string): string | undefined {
  const localitySuffixes = new Set(["la", "nyc", "oc", "sf", "sd", "usa", "us"]);
  const parts = handle
    .toLowerCase()
    .split(/[._-]+/)
    .filter(Boolean);
  if (parts.length > 1 && localitySuffixes.has(parts.at(-1) ?? "")) parts.pop();
  const name = parts.join(" ");
  if (!name || name.length < 3) return undefined;
  return name.replace(/\b[a-z]/g, (char) => char.toUpperCase());
}

function looksLikeContextCandidateLine(value: string): boolean {
  return /^(located|inside|on the|at the)\b/i.test(value) ||
    /\b(operated by|chef|hotel|koreatown|second floor|culinary haven)\b/i.test(value);
}

function cleanMetadataPlaceLine(value: string): string {
  let line = cleanText(value);
  const pinIndex = line.lastIndexOf("📍");
  if (pinIndex >= 0) line = line.slice(pinIndex + 2);
  line = line
    .replace(/^[^:]{1,80}\bon\s+Instagram:\s*/i, "")
    .replace(/^.*?:\s*(?=[^:]{2,90}$)/, "")
    .replace(/^[^\p{L}\p{N}]+/u, "")
    .replace(/\s+[@#][A-Za-z0-9._-]{3,30}\b/g, "")
    .replace(/\s+/g, " ")
    .trim();
  return line;
}

function isReviewableSearchResult(result: SourceSearchResult): boolean {
  const title = cleanText(result.title);
  const snippet = cleanText(result.snippet ?? "");
  const url = result.url ? safeURL(result.url) : undefined;
  const address = addressFromText(`${title}\n${snippet}`);
  const name = candidateNameFromResult(result);

  if (!name) return false;
  if (isGenericSearchResult(title, url)) return false;
  if (address && !looksLikeListPage(title, url)) return true;
  return hasOfficialVenueSignal(title, url);
}

function candidateNameFromResult(result: SourceSearchResult): string | undefined {
  let title = cleanText(result.title)
    .replace(/\s+[@#][A-Za-z0-9._-]{3,30}\b/g, "")
    .replace(/\s*[|｜]\s*.*$/g, "")
    .replace(/\s+[–-]\s+(?:Google Maps|Yelp|Tripadvisor|OpenTable|Instagram|Facebook|TikTok).*$/gi, "")
    .replace(/\s+[–-]\s+Official(?:\s+Site)?$/gi, "")
    .replace(/[–—-][^-–—|｜]{2,40}$/g, "")
    .replace(/\s*•\s*Instagram.*$/gi, "")
    .replace(/\s+on Instagram.*$/gi, "")
    .trim();

  title = title.split(/\s+(?:menu|reviews?|photos?|reservations?)\b/i)[0]?.trim() ?? title;
  title = title.replace(/^official\s+/i, "").trim();

  if (!isUsableCandidateName(title)) return undefined;
  return title;
}

function isUsableCandidateName(value: string): boolean {
  const lowered = value.toLowerCase();
  if (value.length < 2 || value.length > 90) return false;
  if (/\b(instagram|reel|reels|tiktok|facebook|login|explore|hashtag|comments?|likes?)\b/i.test(value)) return false;
  if (/^\d+$/.test(value)) return false;
  if (/^(?:店名|店家)\s*[:：]?$/.test(value)) return false;
  if (!/[A-Za-z\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]/.test(value)) return false;
  if (/^(home|help center|restaurant|restaurants?|venue|venues?|place|travel|food|coffee|hotel|google maps|directions)$/i.test(value)) return false;
  if (lowered.startsWith("the best ") || lowered.startsWith("best ")) return false;
  return !looksLikeAddress(value);
}

function isGenericSearchResult(title: string, url?: URL): boolean {
  const loweredTitle = title.toLowerCase();
  const host = url?.host.toLowerCase().replace(/^www\./, "") ?? "";
  const path = url?.pathname.toLowerCase() ?? "";

  if (/^(instagram|google maps|help center|directions, traffic & transit)$/i.test(title)) return true;
  if (/\b(instagram reel size|create & share short videos|popular place reels|reels search|from instagram reel to google maps)\b/i.test(title)) return true;
  if (looksLikeListPage(title, url)) return true;

  if (host === "instagram.com" && !path.match(/^\/[A-Za-z0-9._-]+\/?$/)) return true;
  if (host === "maps.google.com" || (host === "google.com" && path.startsWith("/maps"))) return true;

  return false;
}

function looksLikeListPage(title: string, url?: URL): boolean {
  const loweredTitle = title.toLowerCase();
  const host = url?.host.toLowerCase().replace(/^www\./, "") ?? "";
  const path = url?.pathname.toLowerCase() ?? "";

  if (/\b(the best|best\s+\d+|top\s+\d+|venues? for rent|party venues?|event spaces?|restaurants? in|places to eat)\b/i.test(title)) {
    return true;
  }
  if ((host === "yelp.com" || host.endsWith(".yelp.com")) && (path.startsWith("/search") || loweredTitle.includes("best 10"))) {
    return true;
  }
  if (host.includes("tagvenue") || host.includes("eventective")) return true;
  return false;
}

function hasOfficialVenueSignal(title: string, url?: URL): boolean {
  const host = url?.host.toLowerCase().replace(/^www\./, "") ?? "";
  if (!host || blockedOfficialHosts.has(host)) return false;
  if (title.match(/\bOfficial(?:\s+Site)?\b/i) && !looksLikeListPage(title, url)) return true;
  return false;
}

const blockedOfficialHosts = new Set([
  "instagram.com",
  "facebook.com",
  "tiktok.com",
  "maps.google.com",
  "google.com",
  "about.instagram.com",
  "help.instagram.com",
]);

function addressFromText(text: string): string | undefined {
  const lineAddress = usAddressFromLines(text);
  if (lineAddress) return lineAddress;

  const patterns = [
    /\b\d{1,6}\s+[A-Za-z0-9 .'-]{2,80}\b(?:Street|St\.?|Road|Rd\.?|Avenue|Ave\.?|Boulevard|Blvd\.?|Lane|Ln\.?|Drive|Dr\.?|Way|Highway|Hwy\.?|Coast Hwy)\b(?:,\s*[A-Za-z .'-]{2,40})?/i,
    /[\u4e00-\u9fff]{2,}(?:市|区|區|路|街|道)[\u4e00-\u9fffA-Za-z0-9\-－\s]{0,40}\d{1,6}\s*(?:号|號)?(?:B\d|[0-9一二三四五六七八九十]+樓)?/,
  ];
  return patterns.map((pattern) => text.match(pattern)?.[0]?.trim()).find(Boolean);
}

function usAddressFromLines(text: string): string | undefined {
  const lines = text.split(/\n|\r/).map(cleanText).filter(Boolean);
  const streetPattern = /\b\d{1,6}\s+[A-Za-z0-9 .'-]{2,80}\b(?:Street|St\.?|Road|Rd\.?|Avenue|Ave\.?|Boulevard|Blvd\.?|Lane|Ln\.?|Drive|Dr\.?|Way|Highway|Hwy\.?|Coast Hwy)\b/i;
  const cityStatePattern = /^[A-Za-z .'-]{2,40},?\s+[A-Z]{2}(?:\s+\d{5})?$/;
  for (let index = 0; index < lines.length; index += 1) {
    const street = lines[index].match(streetPattern)?.[0]?.trim();
    if (!street) continue;
    const cityState = lines[index + 1]?.match(cityStatePattern)?.[0]?.trim();
    if (cityState) return `${street}, ${cityState}`;
  }
  return undefined;
}

function looksLikeAddress(value: string): boolean {
  return addressFromText(value) !== undefined;
}

function looksLikeHours(value: string): boolean {
  return /\b\d{1,2}:\d{2}\s*[-–]\s*\d{1,2}:\d{2}\b/.test(value);
}

function instagramReelID(url?: URL): string | undefined {
  if (!url?.host.toLowerCase().includes("instagram")) return undefined;
  const parts = url.pathname.split("/").filter(Boolean);
  const markerIndex = parts.findIndex((part) => part.toLowerCase() === "reel" || part.toLowerCase() === "reels");
  return markerIndex >= 0 ? parts[markerIndex + 1] : undefined;
}

function firstSocialHandle(text: string): string | undefined {
  const ignored = new Set(["instagram", "reels", "reel", "explore", "threads", "tiktok", "save", "save"]);
  for (const match of text.matchAll(/@([A-Za-z0-9._]{3,30})/g)) {
    const handle = match[1].toLowerCase();
    if (!ignored.has(handle) && !handle.includes("instagram") && !/\d{5,}/.test(handle)) return handle;
  }
  return undefined;
}

function cityQualifiedVenueClue(text: string): { city: string; name: string } | undefined {
  const genericNames = new Set(["那間店", "那家店", "這間店", "这间店", "這家店", "这家店", "那個地方", "那个地方"]);
  const match = text.match(/(台南|臺南|台北|臺北|台中|臺中|高雄|新北|桃園)的([^\n\r，,。！!？?@#]{2,24})/);
  if (match) {
    const city = normalizeTaiwanCity(match[1]);
    const name = cleanText(match[2]).replace(/[「」『』"']/g, "").trim();
    if (name && !genericNames.has(name) && !looksLikeAddress(name) && isUsableCandidateName(name)) {
      return { city, name };
    }
  }

  const clue = sourceMetadataVenueClue(text);
  if (!clue?.name || !clue.area || genericNames.has(clue.name)) return undefined;
  const city = clue.area.match(/^(台北|台中|台南|高雄|新北|桃園|新竹)/)?.[1];
  if (!city || looksLikeAddress(clue.name) || !isUsableCandidateName(clue.name)) return undefined;
  return { city, name: clue.name };
}

function normalizeTaiwanCity(city: string): string {
  if (city === "臺南") return "台南";
  if (city === "臺北") return "台北";
  if (city === "臺中") return "台中";
  return city;
}

function duckDuckGoHTMLURL(query: string): string {
  const params = new URLSearchParams({ q: query });
  return `https://html.duckduckgo.com/html/?${params.toString()}`;
}

export async function searchPublicWebResults(
  query: string,
  fetchText: FetchText = defaultFetchText,
  limit = maxResultsPerQuery,
  signal?: AbortSignal,
): Promise<SourceSearchResult[]> {
  const boundedLimit = Math.max(1, Math.min(10, Math.trunc(limit)));
  const html = await fetchText(duckDuckGoHTMLURL(query), signal);
  if (/<form\b[^>]*\s+id\s*=\s*(["'])challenge-form\1/i.test(html)) {
    throw new Error("Public search requires verification");
  }
  return parseDuckDuckGoResults(html, query).slice(0, boundedLimit);
}

export async function defaultFetchText(url: string, signal?: AbortSignal): Promise<string> {
  const parsed = safeURL(url);
  if (!parsed || !(await isSafePublicHTTPURL(parsed))) throw new Error("Blocked non-public URL");

  const controller = new AbortController();
  const abortFromParent = () => controller.abort();
  if (signal?.aborted) controller.abort();
  else signal?.addEventListener("abort", abortFromParent, { once: true });
  const timeout = setTimeout(() => controller.abort(), 8_000);
  try {
    return await analysisFetch("public_search", parsed.toString(), {
      headers: {
        "User-Agent": "Savvy source recovery worker/1.0",
        "Accept": "text/html,application/xhtml+xml",
      },
      redirect: "manual",
      signal: controller.signal,
    }, async response => {
      if (isRedirectResponse(response)) throw new Error("Blocked redirect response");
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      return await boundedResponseText(response, maxTextFetchBytes);
    });
  } finally {
    clearTimeout(timeout);
    signal?.removeEventListener("abort", abortFromParent);
  }
}

export const defaultSocialMetadataMaxBytes = 2_000_000;

export function effectiveMetadataMaxBytes(url: URL, requestedMaxBytes?: number): number {
  return requestedMaxBytes ?? (isPlacePlatformURL(url) ? defaultSocialMetadataMaxBytes : 512_000);
}

export async function defaultFetchMetadataHTML(
  url: string,
  maxBytes?: number,
  fetchImpl: typeof fetch = fetch,
): Promise<string> {
  return (await resolveSourceDocument(url, maxBytes, fetchImpl)).html;
}

export async function resolveSourceDocument(
  url: string,
  maxBytes?: number,
  fetchImpl: typeof fetch = fetch,
): Promise<ResolvedSourceDocument> {
  let parsed = safeURL(url);
  if (!parsed || !(await isSafePublicHTTPURL(parsed))) throw new Error("Blocked non-public URL");

  const originalURL = parsed.toString();
  // Query and fragment can carry the only merchant/content identifier.
  const cacheKey = originalURL;
  const cached = sourceResolutionCache.get(cacheKey);
  if (cached && cached.expiresAt > Date.now()) return cached.document;
  if (cached) sourceResolutionCache.delete(cacheKey);

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 8_000);
  try {
    const redirectChain = [originalURL];
    for (let redirectCount = 0; redirectCount <= maxMetadataRedirects; redirectCount += 1) {
      const currentURL: URL = parsed;
      const result: { redirect: URL } | { document: ResolvedSourceDocument } = await analysisFetch("metadata", currentURL.toString(), {
        headers: {
          "User-Agent": "Savvy social metadata fetcher/1.0",
          "Accept": "text/html,application/xhtml+xml",
        },
        redirect: "manual",
        signal: controller.signal,
      }, async response => {
        if (isRedirectResponse(response)) {
          const location = response.headers.get("location");
          if (!location || redirectCount === maxMetadataRedirects) throw new Error("Blocked redirect response");
          const redirect = safeURL(new URL(location, currentURL).toString());
          if (!redirect || !(await isSafePublicHTTPURL(redirect))) throw new Error("Blocked non-public URL");
          return { redirect };
        }
        if (!response.ok && ![401, 403, 404, 410].includes(response.status)) throw new Error(`HTTP ${response.status}`);
        const isSocialDoc = isPlacePlatformURL(currentURL);
        const effectiveMaxBytes = effectiveMetadataMaxBytes(currentURL, maxBytes);
        const html = await boundedHeadResponseText(response, effectiveMaxBytes, isSocialDoc);
        const canonicalURL = canonicalSourceURL(html, currentURL) ?? recoveredOriginalURL(currentURL) ?? currentURL;
        const resolvedURL = canonicalURL.toString();
        const metadata = sourceMetadataFromHTML(html, resolvedURL);
        const resolution = buildSourceResolution({
          originalURL, resolvedURL, redirectChain, responseStatus: response.status,
          html, metadata, networkURL: currentURL.toString(),
        });
        return { document: { html, resolution } };
      }, fetchImpl);
      if ("redirect" in result) {
        parsed = result.redirect;
        redirectChain.push(parsed.toString());
      } else {
        // Social platforms can return a 200 shell without readable content.
        // Resolving a URL does not make an empty document a reusable analysis
        // source. Apply the retry rule to every supported social adapter.
        const socialSource = isPlacePlatformURL(new URL(originalURL)) || isPlacePlatformURL(currentURL);
        if (result.document.resolution.status === "resolved"
          && (!socialSource || hasUsableSourceCaption(result.document.resolution.caption))) {
          cacheResolvedSourceDocument(cacheKey, result.document);
        }
        return result.document;
      }
    }
    throw new Error("No response");
  } finally {
    clearTimeout(timeout);
  }
}

export function sourceResolutionResponseBody(resolution: SourceResolution): Record<string, unknown> {
  return {
    original_url: resolution.originalURL,
    resolved_url: resolution.resolvedURL,
    redirect_chain: resolution.redirectChain,
    ...(resolution.canonicalContentID ? { canonical_content_id: resolution.canonicalContentID } : {}),
    status: resolution.status,
    ...(resolution.title ? { title: resolution.title } : {}),
    ...(resolution.caption ? { caption: resolution.caption } : {}),
    ...(resolution.thumbnailURL ? { thumbnail_url: resolution.thumbnailURL } : {}),
  };
}

export function parsePersistedSourceResolution(
  value: unknown,
  expectedOriginalURL?: string,
): SourceResolution | undefined {
  if (!value || typeof value !== "object" || Array.isArray(value)) return undefined;
  const row = value as Record<string, unknown>;
  const originalURL = persistedPublicURL(row.original_url ?? row.originalURL);
  const resolvedURL = persistedPublicURL(row.resolved_url ?? row.resolvedURL);
  if (!originalURL || !resolvedURL) return undefined;

  if (expectedOriginalURL) {
    const expected = persistedPublicURL(expectedOriginalURL);
    if (!expected || expected !== originalURL) return undefined;
  }

  const rawStatus = row.status;
  if (
    rawStatus !== "resolved" &&
    rawStatus !== "blocked_login" &&
    rawStatus !== "expired" &&
    rawStatus !== "opaque_unresolved"
  ) return undefined;

  const rawChain = row.redirect_chain ?? row.redirectChain;
  if (!Array.isArray(rawChain) || rawChain.length < 1 || rawChain.length > maxMetadataRedirects + 1) {
    return undefined;
  }
  const redirectChain = rawChain.map(persistedPublicURL);
  if (redirectChain.some((item) => !item) || redirectChain[0] !== originalURL) return undefined;

  const rawCanonicalContentID = row.canonical_content_id ?? row.canonicalContentID;
  const canonicalContentID = typeof rawCanonicalContentID === "string" && isCanonicalContentToken(rawCanonicalContentID)
    ? rawCanonicalContentID
    : undefined;
  if (rawCanonicalContentID !== undefined && !canonicalContentID) return undefined;

  const title = persistedText(row.title, 300);
  const caption = typeof row.caption === "string" && row.caption.length <= 20_000 ? row.caption : undefined;
  if ((row.title !== undefined && !title) || (row.caption !== undefined && !caption)) return undefined;

  const rawThumbnailURL = row.thumbnail_url ?? row.thumbnailURL;
  const thumbnailURL = rawThumbnailURL === undefined ? undefined : persistedPublicURL(rawThumbnailURL);
  if (rawThumbnailURL !== undefined && !thumbnailURL) return undefined;

  return {
    originalURL,
    resolvedURL,
    redirectChain: redirectChain as string[],
    canonicalContentID,
    status: rawStatus,
    title,
    caption,
    thumbnailURL,
  };
}

async function tryMonidSourceDocument(
  targetURL: string,
  originalURL: string,
  errors: string[],
  monidSocialResolver?: (sourceURL: string) => Promise<MonidResolvedSocialPost | undefined>,
  existingRedirectChain?: string[],
): Promise<SourceDocumentFetchResult | undefined> {
  try {
    const post = monidSocialResolver
      ? await monidSocialResolver(targetURL)
      : await resolveMonidSocialPost(targetURL, { isSafePublicURL: isSafePublicHTTPURL });
    if (post && post.caption.trim()) {
      const baseChain = existingRedirectChain && existingRedirectChain.length > 0
        ? existingRedirectChain.slice(0, maxMetadataRedirects + 1)
        : [originalURL];
      const lastInChain = baseChain[baseChain.length - 1];
      const redirectChain =
        post.resolvedURL && post.resolvedURL !== lastInChain && baseChain.length < maxMetadataRedirects + 1
          ? [...baseChain, post.resolvedURL]
          : baseChain;
      const canonicalContentID = post.canonicalContentID && isCanonicalContentToken(post.canonicalContentID)
        ? post.canonicalContentID
        : undefined;
      const resolution: SourceResolution = {
        originalURL,
        resolvedURL: post.resolvedURL,
        redirectChain,
        ...(canonicalContentID ? { canonicalContentID } : {}),
        status: "resolved",
        ...(post.title ? { title: post.title.slice(0, 300) } : {}),
        caption: post.caption.slice(0, 20_000),
        ...(post.thumbnailURL && persistedPublicURL(post.thumbnailURL) ? { thumbnailURL: post.thumbnailURL } : {}),
      };
      return {
        metadata: {
          resolvedURL: post.resolvedURL,
          title: post.title,
          description: post.caption,
          imageURL: post.thumbnailURL,
        },
        resolution,
      };
    }
  } catch (error) {
    if (error instanceof AnalysisControlError) throw error;
    const message = error instanceof Error ? error.message : "Unknown Monid social resolution error";
    errors.push(`monid social ${targetURL}: ${message}`);
  }
  return undefined;
}

async function fetchSourceDocument(
  sourceUrl: string | null | undefined,
  fetchText: FetchText,
  errors: string[],
  resolver?: SourceDocumentResolver,
  persistedValue?: unknown,
  monidSocialResolver?: (sourceURL: string) => Promise<MonidResolvedSocialPost | undefined>,
): Promise<SourceDocumentFetchResult | undefined> {
  const source = sourceUrl?.trim();
  const url = source ? safeURL(source) : undefined;
  if (!url || !isSafePublicHTTPURLByHostname(url)) return undefined;

  const persisted = parsePersistedSourceResolution(persistedValue, url.toString());
  if (persisted?.status === "resolved") {
    return {
      metadata: sourceMetadataFromResolution(persisted),
      resolution: persisted,
    };
  }

  const canUseMonid = Boolean(monidSocialResolver)
    || (!resolver && fetchText === defaultFetchText && Boolean(process.env.MONID_API_KEY?.trim()));
  const initialClassified = classifyMonidSourceURL(url.toString());
  if (canUseMonid && initialClassified) {
    const monidResult = await tryMonidSourceDocument(
      url.toString(),
      url.toString(),
      errors,
      monidSocialResolver,
    );
    if (monidResult) return monidResult;
  }

  try {
    let document: ResolvedSourceDocument;
    if (resolver) {
      document = await resolver(url.toString());
    } else if (fetchText === defaultFetchText) {
      document = await resolveSourceDocument(url.toString());
    } else {
      const html = await fetchText(url.toString());
      const metadata = sourceMetadataFromHTML(html, url.toString());
      document = {
        html,
        resolution: buildSourceResolution({
          originalURL: url.toString(),
          resolvedURL: url.toString(),
          redirectChain: [url.toString()],
          responseStatus: 200,
          html,
          metadata,
          networkURL: url.toString(),
        }),
      };
    }

    const metadata = document.resolution.status === "resolved"
      ? sourceMetadataFromHTML(document.html, document.resolution.resolvedURL)
      : undefined;

    if (
      canUseMonid &&
      document.resolution.status !== "expired" &&
      !hasUsableSourceCaption(metadata?.description)
    ) {
      const resolvedClassified = classifyMonidSourceURL(document.resolution.resolvedURL);
      if (
        resolvedClassified?.platform === "tiktok" &&
        resolvedClassified.contentId &&
        document.resolution.resolvedURL !== url.toString() &&
        resolvedClassified.contentId !== initialClassified?.contentId
      ) {
        const retried = await tryMonidSourceDocument(
          document.resolution.resolvedURL,
          url.toString(),
          errors,
          monidSocialResolver,
          document.resolution.redirectChain,
        );
        if (retried) return retried;
      }
    }

    return { metadata, resolution: document.resolution };
  } catch (error) {
      if(error instanceof AnalysisControlError) throw error;
    const message = error instanceof Error ? error.message : "Unknown source metadata error";
    errors.push(`source metadata ${url.toString()}: ${message}`);
    return undefined;
  }
}

function sourceMetadataFromResolution(resolution: SourceResolution): SourceMetadata {
  return {
    resolvedURL: resolution.resolvedURL,
    title: resolution.title,
    description: resolution.caption,
    imageURL: resolution.thumbnailURL,
  };
}

function cacheResolvedSourceDocument(cacheKey: string, document: ResolvedSourceDocument): void {
  if (sourceResolutionCache.size >= sourceResolutionCacheLimit) {
    const oldestKey = sourceResolutionCache.keys().next().value;
    if (oldestKey) sourceResolutionCache.delete(oldestKey);
  }
  sourceResolutionCache.set(cacheKey, {
    expiresAt: Date.now() + sourceResolutionCacheTTL,
    document,
  });
}

function isHTMLTagBoundary(code: number | undefined): boolean {
  return code === 0x3e /* > */ || code === 0x20 || code === 0x09 || code === 0x0a || code === 0x0d || code === 0x2f /* / */;
}

/**
 * Lowercases ASCII A-Z only so UTF-16 code-unit indices stay 1:1 with `input`
 * (unlike `String.prototype.toLowerCase()`, which expands characters such as `İ` U+0130).
 */
function asciiLowerCase(input: string): string {
  return input.replace(/[A-Z]+/g, (chunk) => chunk.toLowerCase());
}

function socialCaptionFromHTML(html: string, sourceURL: URL | undefined): string | undefined {
  if (!sourceURL || !isPlacePlatformURL(sourceURL)) return undefined;
  const contentID = canonicalContentIDFromURL(sourceURL);
  if (!contentID) return undefined;
  const captions = new Set<string>();
  const identityKeys = ["shortcode", "code", "id", "noteId", "note_id", "aweme_id"];
  let visited = 0;
  // Strictly O(N) script scanner: avoids quadratic ReDoS backtracking on
  // unclosed `<script>` tags and quadratic `indexOf(contentID)` rescans across
  // 2 MB social HTML documents.
  let nextContentIDIndex = html.indexOf(contentID, 0);
  if (nextContentIDIndex < 0) return undefined;
  const lowered = asciiLowerCase(html);
  const len = html.length;
  let cursor = 0;
  while (cursor < len) {
    const openStart = lowered.indexOf("<script", cursor);
    if (openStart < 0) break;
    const afterTagName = openStart + 7;
    if (afterTagName < len && !isHTMLTagBoundary(lowered.charCodeAt(afterTagName))) {
      cursor = afterTagName;
      continue;
    }
    const openEnd = lowered.indexOf(">", afterTagName);
    if (openEnd < 0) break;
    const bodyStart = openEnd + 1;
    let closeSearch = bodyStart;
    let closeStart = -1;
    let closeEnd = -1;
    while (closeSearch < len) {
      const candidate = lowered.indexOf("</script", closeSearch);
      if (candidate < 0) break;
      const afterCloseName = candidate + 8;
      if (afterCloseName < len && !isHTMLTagBoundary(lowered.charCodeAt(afterCloseName))) {
        closeSearch = afterCloseName;
        continue;
      }
      const closeGt = lowered.indexOf(">", afterCloseName);
      if (closeGt < 0) break;
      closeStart = candidate;
      closeEnd = closeGt + 1;
      break;
    }
    if (closeStart < 0) break;
    cursor = closeEnd;
    // Pre-filter before JSON.parse + BFS so large SSR pages (e.g. Threads 1.5 MB
    // Relay payloads) do not exhaust the 20,000-node budget on unrelated scripts.
    // Advance monotonically so `indexOf` scans the document at most once overall.
    if (nextContentIDIndex < bodyStart) {
      nextContentIDIndex = html.indexOf(contentID, bodyStart);
      if (nextContentIDIndex < 0) break;
    }
    if (nextContentIDIndex >= closeStart) continue;
    const rawScript = html.slice(bodyStart, closeStart);
    let root: unknown;
    try { root = JSON.parse(rawScript); } catch { continue; }
    const pending: Array<{ value: unknown; depth: number }> = [{ value: root, depth: 0 }];
    while (pending.length && ++visited <= 20_000) {
      const { value, depth } = pending.pop()!;
      if (!value || typeof value !== "object" || depth > 64) continue;
      if (Array.isArray(value)) { for (const child of value) pending.push({ value: child, depth: depth + 1 }); continue; }
      const node = value as Record<string, any>;
      if (identityKeys.some(key => String(node[key] ?? "") === contentID)) {
        const texts = [node.caption?.text, typeof node.caption === "string" ? node.caption : undefined, node.desc,
          ...(Array.isArray(node.edge_media_to_caption?.edges) ? node.edge_media_to_caption.edges.map((edge: any) => edge?.node?.text) : [])];
        for (const text of texts) if (typeof text === "string" && text.trim()) captions.add(text);
      }
      for (const child of Object.values(node)) pending.push({ value: child, depth: depth + 1 });
    }
    if (visited > 20_000) return undefined;
  }
  // Conflicting captions for one post are not resolved by choosing the first.
  return captions.size === 1 ? [...captions][0] : undefined;
}

export function sourceMetadataFromHTML(html: string, resolvedURL?: string): SourceMetadata {
  const baseURL = resolvedURL ? safeURL(resolvedURL) : undefined;
  const metaMap = extractMetaTagMap(html);
  const title = firstMetaValue(metaMap, ["og:title", "twitter:title"]) ?? htmlTitle(html);
  const description = firstMetaValue(metaMap, ["og:description", "twitter:description", "description"]);
  return {
    resolvedURL,
    title: title === undefined ? undefined : decodeHTML(title),
    description: socialCaptionFromHTML(html, baseURL) ?? (description === undefined ? undefined : decodeHTML(description)),
    imageURL: safePublicMediaURL(firstMetaValue(metaMap, ["og:image:secure_url", "og:image", "twitter:image"]), baseURL),
    videoURL: safePublicMediaURL(firstMetaValue(metaMap, ["og:video:secure_url", "og:video", "og:video:url", "twitter:player:stream"]), baseURL),
  };
}

function buildSourceResolution(input: {
  originalURL: string;
  resolvedURL: string;
  redirectChain: string[];
  responseStatus: number;
  html: string;
  metadata: SourceMetadata;
  networkURL: string;
}): SourceResolution {
  const title = cleanOptionalText(input.metadata.title, 300);
  const caption = input.metadata.description;
  const thumbnailURL = persistedPublicURL(input.metadata.imageURL);
  const resolved = safeURL(input.resolvedURL);
  const canonicalContentID = canonicalContentIDFromURL(resolved);
  const diagnosticText = cleanText([title, caption, stripTags(input.html.slice(0, 4_000))].filter(Boolean).join(" "));

  let status: SourceResolutionStatus;
  if (isExpiredSource(input.responseStatus, diagnosticText)) {
    status = "expired";
  } else if (isBlockedLoginDocument(input.responseStatus, title, diagnosticText)) {
    status = "blocked_login";
  } else if (
    canonicalContentID ||
    hasUsableSourceTitle(title) ||
    hasUsableSourceCaption(caption) ||
    thumbnailURL ||
    input.resolvedURL !== input.originalURL ||
    input.networkURL !== input.originalURL
  ) {
    status = "resolved";
  } else {
    status = "opaque_unresolved";
  }

  return {
    originalURL: input.originalURL,
    resolvedURL: input.resolvedURL,
    redirectChain: input.redirectChain,
    canonicalContentID,
    status,
    title,
    caption,
    thumbnailURL,
  };
}

function canonicalSourceURL(html: string, baseURL: URL): URL | undefined {
  const tags = html.match(/<link\b[^>]*>/gi) ?? [];
  for (const tag of tags) {
    const rel = attrValue(tag, "rel")?.toLowerCase().split(/\s+/) ?? [];
    if (!rel.includes("canonical")) continue;
    const href = attrValue(tag, "href");
    if (!href) continue;
    let candidate: URL | undefined;
    try {
      candidate = safeURL(new URL(href, baseURL).toString());
    } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
      continue;
    }
    if (candidate && isSafePublicHTTPURLByHostname(candidate) && sameDomainFamily(candidate, baseURL)) {
      return candidate;
    }
  }
  return undefined;
}

function recoveredOriginalURL(url: URL): URL | undefined {
  const value = url.searchParams.get("originalUrl") ?? url.searchParams.get("original_url");
  if (!value) return undefined;
  const candidate = safeURL(value);
  if (!candidate || !isSafePublicHTTPURLByHostname(candidate) || !sameDomainFamily(candidate, url)) return undefined;
  return candidate;
}

function sameDomainFamily(lhs: URL, rhs: URL): boolean {
  const left = normalizedHostname(lhs).replace(/^www\./, "");
  const right = normalizedHostname(rhs).replace(/^www\./, "");
  return left === right || left.endsWith(`.${right}`) || right.endsWith(`.${left}`);
}

function canonicalContentIDFromURL(url: URL | undefined): string | undefined {
  if (!url) return undefined;
  const recovered = recoveredOriginalURL(url);
  if (recovered && recovered.toString() !== url.toString()) return canonicalContentIDFromURL(recovered);

  const parameterKeys = new Set([
    "id", "noteid", "note_id", "videoid", "video_id", "feedid", "feed_id",
    "shopid", "shop_id", "merchantid", "merchant_id", "poi_id", "poiid",
  ]);
  if (isPlacePlatformURL(url)) {
    const queryItems = [...url.searchParams.entries()];
    const fragmentItems = url.hash.startsWith("#")
      ? [...new URLSearchParams(url.hash.slice(1)).entries()]
      : [];
    for (const [key, value] of [...queryItems, ...fragmentItems]) {
      if (parameterKeys.has(key.toLowerCase()) && isCanonicalContentToken(value)) return value;
    }
  }

  const host = normalizedHostname(url);
  const parts = url.pathname.split("/").filter(Boolean);
  const markers: string[] = [];
  if (hostMatchesDomain(host, "xiaohongshu.com")) markers.push("item", "explore");
  if (hostMatchesDomain(host, "douyin.com") || hostMatchesDomain(host, "iesdouyin.com")) markers.push("video", "note");
  if (hostMatchesDomain(host, "dianping.com")) markers.push("shop", "feed", "review");
  if (hostMatchesDomain(host, "meituan.com")) markers.push("restaurant", "shop", "poi");
  if (hostMatchesDomain(host, "instagram.com")) markers.push("reel", "reels", "p", "tv");
  if (hostMatchesDomain(host, "threads.net") || hostMatchesDomain(host, "threads.com")) markers.push("post");
  if (hostMatchesDomain(host, "tiktok.com")) markers.push("video", "photo", "v");

  for (const marker of markers) {
    const markerIndex = parts.findIndex((part) => part.toLowerCase() === marker);
    const rawValue = markerIndex >= 0 ? parts[markerIndex + 1] : undefined;
    if (marker === "v" && hostMatchesDomain(host, "tiktok.com")) {
      const stripped = rawValue?.replace(/\.html$/i, "");
      if (stripped && /^\d{10,25}$/.test(stripped)) return stripped;
      continue;
    }
    if (rawValue && isCanonicalContentToken(rawValue)) return rawValue;
  }
  return undefined;
}

function isCanonicalContentToken(value: string): boolean {
  return /^[A-Za-z0-9_-]{5,100}$/.test(value) && !/^(login|signin|share|detail|index|home)$/i.test(value);
}

function hostMatchesDomain(host: string, domain: string): boolean {
  return host === domain || host.endsWith(`.${domain}`);
}

function cleanOptionalText(value: string | undefined, maxLength: number): string | undefined {
  const cleaned = value ? cleanText(value) : "";
  return cleaned ? cleaned.slice(0, maxLength) : undefined;
}

function persistedText(value: unknown, maxLength: number): string | undefined {
  if (typeof value !== "string") return undefined;
  const cleaned = cleanText(value);
  return cleaned && cleaned.length <= maxLength ? cleaned : undefined;
}

function persistedPublicURL(value: unknown): string | undefined {
  if (typeof value !== "string" || value.length > 2_048) return undefined;
  const parsed = safeURL(value);
  return parsed && isSafePublicHTTPURLByHostname(parsed) ? parsed.toString() : undefined;
}

function isExpiredSource(status: number, text: string): boolean {
  if (status === 404 || status === 410) return true;
  return /(链接|連結|页面|頁面|内容|內容).{0,12}(失效|不存在|已删除|已刪除|过期|過期)|\b(page|content|link)\s+(?:was\s+)?(?:not found|expired|removed)\b/i.test(text);
}

function isBlockedLoginDocument(status: number, title: string | undefined, text: string): boolean {
  if (status === 401 || status === 403) return true;
  const loginSignal = /(请先|請先)?(?:登录|登入)|\b(?:log\s*in|sign\s*in|login required)\b|安全验(?:证|證)|安全驗證|访问受限|訪問受限/i;
  const openAppSignal = /(?:打开|打開).{0,16}(?:App|应用|應用)|\bopen (?:this )?(?:in|with) (?:the )?app\b/i;
  const genericTitle = /^(?:美团|美團|美团外卖|美團外賣|淘宝|淘寶|淘宝闪购|淘寶閃購|饿了么|餓了麼|小红书|小紅書|抖音|大众点评|大眾點評|Ele\.me|Instagram|TikTok(?:\s*[-–—|]\s*Make Your Day)?|Threads|YouTube|Reddit)$/i;
  const trimmedTitle = title?.trim() ?? "";
  return loginSignal.test(trimmedTitle) ||
    (!hasUsableSourceTitle(title) && loginSignal.test(text)) ||
    (genericTitle.test(trimmedTitle) && openAppSignal.test(text));
}

function hasUsableSourceTitle(value: string | undefined): boolean {
  const trimmed = value?.trim();
  if (!trimmed || trimmed.length < 2) return false;
  return !/^(?:登录|登入|log\s*in|sign\s*in|美团|美團|美团外卖|美團外賣|淘宝|淘寶|淘宝闪购|淘寶閃購|饿了么|餓了麼|小红书|小紅書|抖音|大众点评|大眾點評|Ele\.me|Instagram|TikTok(?:\s*[-–—|]\s*Make Your Day)?|Threads|YouTube|Reddit)$/i.test(trimmed);
}

function hasUsableSourceCaption(value: string | undefined): boolean {
  if (!value || value.length < 4) return false;
  return !/(请先|請先)?(?:登录|登入)|\b(?:log\s*in|sign\s*in|login required)\b/i.test(value);
}

const ATTR_RE_CACHE = new Map<string, RegExp>([
  ["property", /\bproperty\s*=\s*(["'])([\s\S]*?)\1/i],
  ["name", /\bname\s*=\s*(["'])([\s\S]*?)\1/i],
  ["content", /\bcontent\s*=\s*(["'])([\s\S]*?)\1/i],
  ["rel", /\brel\s*=\s*(["'])([\s\S]*?)\1/i],
  ["href", /\bhref\s*=\s*(["'])([\s\S]*?)\1/i],
]);

function attrValue(tag: string, name: string): string | undefined {
  let pattern = ATTR_RE_CACHE.get(name);
  if (!pattern) {
    pattern = new RegExp(`\\b${name}\\s*=\\s*(["'])([\\s\\S]*?)\\1`, "i");
    ATTR_RE_CACHE.set(name, pattern);
  }
  return pattern.exec(tag)?.[2];
}

function extractMetaTagMap(html: string): Map<string, string> {
  const map = new Map<string, string>();
  const lowered = asciiLowerCase(html);
  const headEnd = lowered.indexOf("</head>");
  const scanLen = headEnd >= 0 ? Math.min(headEnd + 7, 250_000) : Math.min(html.length, 200_000);
  const propertyRe = ATTR_RE_CACHE.get("property")!;
  const nameRe = ATTR_RE_CACHE.get("name")!;
  const contentRe = ATTR_RE_CACHE.get("content")!;
  let cursor = 0;
  while (cursor < scanLen) {
    const openStart = lowered.indexOf("<meta", cursor);
    if (openStart < 0 || openStart >= scanLen) break;
    const afterTagName = openStart + 5;
    if (afterTagName < scanLen && !isHTMLTagBoundary(lowered.charCodeAt(afterTagName))) {
      cursor = afterTagName;
      continue;
    }
    const closeEnd = lowered.indexOf(">", afterTagName);
    if (closeEnd < 0 || closeEnd >= scanLen) break;
    cursor = closeEnd + 1;
    if (cursor - openStart > 8_192) continue;
    const tag = html.slice(openStart, cursor);
    const property = (propertyRe.exec(tag)?.[2] ?? nameRe.exec(tag)?.[2])?.toLowerCase();
    if (!property || map.has(property)) continue;
    const content = contentRe.exec(tag)?.[2];
    if (content?.trim()) map.set(property, content);
  }
  return map;
}

function firstMetaValue(metaMap: Map<string, string>, keys: string[]): string | undefined {
  // Respect the requested priority rather than the provider's HTML tag order.
  for (const key of keys) {
    const value = metaMap.get(key.toLowerCase());
    if (value !== undefined) return value;
  }
  return undefined;
}

function htmlTitle(html: string): string | undefined {
  return html.match(/<title[^>]*>([\s\S]*?)<\/title>/i)?.[1];
}

function decodedMetadataText(metadata: SourceMetadata): string {
  return [metadata.title, metadata.description]
    .filter(Boolean)
    .map((value) => decodeHTML(value ?? ""))
    .join("\n");
}


async function runWithOptionalTimeout<T>(
  operation: () => Promise<T>,
  timeoutMs: number | undefined,
  timeoutMessage: string,
): Promise<T> {
  if (timeoutMs === undefined) return await operation();
  if (timeoutMs <= 0) throw new Error(timeoutMessage);
  let timer: ReturnType<typeof setTimeout> | undefined;
  const opPromise = operation();
  opPromise.catch(() => {});
  try {
    return await Promise.race([
      opPromise,
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new Error(timeoutMessage)), timeoutMs);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

async function recoverSourceMediaEvidence(
  metadata: SourceMetadata | undefined,
  fetchMediaEvidence: FetchMediaEvidence,
  errors: string[],
  timeoutMs?: number,
): Promise<SourceMediaEvidence[]> {
  if (!metadata?.imageURL && !metadata?.videoURL) return [];
  try {
    return await runWithOptionalTimeout(
      () => fetchMediaEvidence(metadata),
      timeoutMs,
      "Media recovery timed out",
    );
  } catch (error) {
    if (error instanceof AnalysisControlError) throw error;
    const message = error instanceof Error ? error.message : "Unknown source media error";
    errors.push(`source media recovery: ${message}`);
    return [];
  }
}

async function defaultFetchMediaEvidence(metadata: SourceMetadata): Promise<SourceMediaEvidence[]> {
  const evidence: SourceMediaEvidence[] = [];
  if (metadata.imageURL) {
    const image = await fetchBoundedMedia(metadata.imageURL, 6_000_000);
    if (image) {
      const ocrText = await extractThumbnailOCRText(image.data, image.contentType);
      evidence.push({
        kind: "thumbnail",
        url: metadata.imageURL,
        contentType: image.contentType,
        byteLength: image.data.byteLength,
        sha256: sha256(image.data),
        ...(ocrText ? { text: ocrText, textSource: "ocr" as const } : {}),
      });
    }
  }

  // Keep server-side keyframe extraction opt-in because many social video URLs are
  // signed, large, or rate-limited. The code path is deterministic and bounded so
  // production can enable it without letting a Reel fetch consume the worker.
  if (metadata.videoURL && process.env.SAVE_ENABLE_SERVER_KEYFRAME_EXTRACTION === "true") {
    const video = await fetchBoundedMedia(metadata.videoURL, 24_000_000);
    if (video) {
      const transcript = await extractASRTranscript(video.data);
      evidence.push({
        kind: "video",
        url: metadata.videoURL,
        contentType: video.contentType,
        byteLength: video.data.byteLength,
        sha256: sha256(video.data),
        text: transcript,
        textSource: transcript ? "asr" : undefined,
      });
      const frame = await extractFirstKeyframe(video.data, metadata.videoURL);
      if (frame) evidence.push(frame);
    }
  }
  return evidence;
}

export async function fetchBoundedMedia(
  url: string,
  maxBytes: number,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 10_000,
): Promise<{ data: Uint8Array; contentType?: string } | undefined> {
  const parsed = safeURL(url);
  if (!parsed || !(await isSafePublicHTTPURL(parsed))) return undefined;

  const controller = new AbortController();
  let response: Response | undefined;
  let reader: ReadableStreamDefaultReader<Uint8Array> | undefined;
  let completed = false;
  // Cancel a pending read as well as the request, including injected streams
  // that do not themselves listen to the fetch signal.
  const cancelRead = () => { void reader?.cancel().catch(() => {}); };
  controller.signal.addEventListener("abort", cancelRead, { once: true });
  const timeout = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await analysisFetch("media_download", parsed.toString(), {
      headers: {
        "User-Agent": "Savvy source recovery media fetcher/1.0",
        "Accept": "image/avif,image/webp,image/apng,image/*,video/*,*/*;q=0.8",
      },
      redirect: "manual",
      signal: controller.signal,
    }, async fetchedResponse => {
      response = fetchedResponse;
      controller.signal.throwIfAborted();
      if (isRedirectResponse(response) || !response.ok) throw new RejectedMediaResponse("Rejected media response");
      const length = Number(response.headers.get("content-length") ?? "0");
      if (length > maxBytes) throw new RejectedMediaResponse("Response too large");

      const chunks: Uint8Array[] = [];
      let byteLength = 0;
      reader = response.body?.getReader();
      if (reader) {
        while (true) {
          const { value, done } = await reader.read();
          controller.signal.throwIfAborted();
          if (done) break;
          if (value.byteLength > maxBytes - byteLength) throw new RejectedMediaResponse("Response too large");
          byteLength += value.byteLength;
          if (value.byteLength > 0) chunks.push(value);
        }
      }
      const data = new Uint8Array(byteLength);
      let offset = 0;
      for (const chunk of chunks) {
        data.set(chunk, offset);
        offset += chunk.byteLength;
      }
      completed = true;
      return { data, contentType: response.headers.get("content-type") ?? undefined };
    }, fetchImpl);
  } catch (error) {
    if (error instanceof RejectedMediaResponse) return undefined;
    throw error;
  } finally {
    clearTimeout(timeout);
    controller.signal.removeEventListener("abort", cancelRead);
    if (!completed) {
      controller.abort();
      await (reader ? reader.cancel() : response?.body?.cancel())?.catch(() => {});
    }
    reader?.releaseLock();
  }
}

async function extractFirstKeyframe(videoData: Uint8Array, sourceUrl: string): Promise<SourceMediaEvidence | undefined> {
  const dir = await mkdtemp(join(tmpdir(), "save-reel-frame-"));
  const input = join(dir, "input.bin");
  const output = join(dir, "frame.jpg");
  try {
    await writeFile(input, videoData);
    await execFileAsync("ffmpeg", [
      "-hide_banner",
      "-loglevel",
      "error",
      "-y",
      "-ss",
      "1",
      "-i",
      input,
      "-frames:v",
      "1",
      "-vf",
      "scale='min(1024,iw)':-2",
      output,
    ], { timeout: 12_000, maxBuffer: 200_000 });
    const frameData = new Uint8Array(await readFile(output));
    if (frameData.byteLength === 0 || frameData.byteLength > 6_000_000) return undefined;
    const ocrText = await extractOCRText(output);
    return {
      kind: "video_keyframe",
      url: sourceUrl,
      contentType: "image/jpeg",
      byteLength: frameData.byteLength,
      sha256: sha256(frameData),
      frameSecond: 1,
      text: ocrText,
      textSource: ocrText ? "ocr" : undefined,
    };
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return undefined;
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

async function extractThumbnailOCRText(
  imageData: Uint8Array,
  contentType?: string,
): Promise<string | undefined> {
  if (process.env.SAVE_ENABLE_SERVER_OCR !== "true" || imageData.byteLength === 0 || imageData.byteLength > 6_000_000) {
    return undefined;
  }
  const normalizedType = (contentType ?? "").toLowerCase();
  const ext = normalizedType.includes("png")
    ? "png"
    : normalizedType.includes("webp")
      ? "webp"
      : "jpg";
  const dir = await mkdtemp(join(tmpdir(), "save-thumb-ocr-"));
  const imagePath = join(dir, `thumb.${ext}`);
  try {
    await writeFile(imagePath, imageData);
    return await extractOCRText(imagePath);
  } catch (error) {
    if (error instanceof AnalysisControlError) throw error;
    return undefined;
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

async function extractOCRText(imagePath: string): Promise<string | undefined> {
  if (process.env.SAVE_ENABLE_SERVER_OCR !== "true") return undefined;
  try {
    const command = process.env.SAVE_SERVER_OCR_COMMAND?.trim() || "tesseract";
    const { stdout } = await trackAnalysisOperation({operation:"local_ocr"}, () => execFileAsync(command, [imagePath, "stdout"], {
      timeout: 10_000,
      maxBuffer: 500_000,
    }));
    const text = cleanText(stdout);
    return text.length >= 2 ? text.slice(0, 2_000) : undefined;
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return undefined;
  }
}

async function extractASRTranscript(videoData: Uint8Array): Promise<string | undefined> {
  if (process.env.SAVE_ENABLE_SERVER_ASR !== "true") return undefined;
  const dir = await mkdtemp(join(tmpdir(), "save-reel-asr-"));
  const input = join(dir, "input.mp4");
  try {
    await writeFile(input, videoData);
    const command = process.env.SAVE_SERVER_ASR_COMMAND?.trim() || "whisper";
    const model = process.env.SAVE_SERVER_ASR_MODEL?.trim() || "base";
    await trackAnalysisOperation({operation:"local_asr"}, () => execFileAsync(command, [
      input,
      "--model",
      model,
      "--output_format",
      "txt",
      "--output_dir",
      dir,
    ], { timeout: 40_000, maxBuffer: 1_000_000 }));
    const text = cleanText(await readFile(join(dir, "input.txt"), "utf8"));
    return text.length >= 2 ? text.slice(0, 4_000) : undefined;
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return undefined;
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

function safePublicMediaURL(value: string | undefined, baseURL: URL | undefined): string | undefined {
  if (!value) return undefined;
  const url = safeURL(baseURL ? new URL(value, baseURL).toString() : value);
  return url && isSafePublicHTTPURLByHostname(url) ? url.toString() : undefined;
}

async function isSafePublicHTTPURL(url: URL): Promise<boolean> {
  if (!isSafePublicHTTPURLByHostname(url)) return false;
  const host = normalizedHostname(url);
  if (isIP(host)) return !isPrivateIPAddress(host);
  try {
    const addresses = await lookup(host, { all: true, verbatim: true });
    return addresses.length > 0 && addresses.every((address) => !isPrivateIPAddress(address.address));
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return false;
  }
}

export function isSafePublicHTTPURLByHostname(url: URL): boolean {
  if (url.protocol !== "http:" && url.protocol !== "https:") return false;
  if (url.username || url.password) return false;
  const host = normalizedHostname(url);
  if (!host || host === "localhost" || host.endsWith(".localhost")) return false;
  if (host.includes(":")) return isIP(host) === 6 && !isPrivateIPAddress(host);
  if (isIP(host)) return !isPrivateIPAddress(host);
  return true;
}

function normalizedHostname(url: URL): string {
  return url.hostname.toLowerCase().replace(/^\[/, "").replace(/\]$/, "");
}

export function isPrivateIPAddress(host: string): boolean {
  const trimmed = host.trim().replace(/^\[/, "").replace(/\]$/, "");
  if (!trimmed || trimmed.includes("%")) return true;
  const family = isIP(trimmed);
  if (family === 4) {
    const ipv4 = parseIPv4Uint32(trimmed);
    return ipv4 === undefined || isPrivateIPv4Uint32(ipv4);
  }
  if (family === 6) {
    const words = parseIPv6Words(trimmed);
    return words === undefined || isPrivateIPv6Words(words);
  }
  return true;
}

function parseIPv4Uint32(host: string): number | undefined {
  const parts = host.split(".");
  if (parts.length !== 4) return undefined;
  let value = 0;
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part)) return undefined;
    const octet = Number(part);
    if (!Number.isInteger(octet) || octet < 0 || octet > 255) return undefined;
    value = ((value << 8) | octet) >>> 0;
  }
  return value;
}

function isPrivateIPv4Uint32(value: number): boolean {
  return (
    (value & 0xff000000) >>> 0 === 0x00000000 || // 0.0.0.0/8 ("this" network)
    (value & 0xff000000) >>> 0 === 0x0a000000 || // 10.0.0.0/8 (RFC 1918)
    (value & 0xffc00000) >>> 0 === 0x64400000 || // 100.64.0.0/10 (CGNAT)
    (value & 0xff000000) >>> 0 === 0x7f000000 || // 127.0.0.0/8 (loopback)
    (value & 0xffff0000) >>> 0 === 0xa9fe0000 || // 169.254.0.0/16 (link-local / metadata)
    (value & 0xfff00000) >>> 0 === 0xac100000 || // 172.16.0.0/12 (RFC 1918)
    (value & 0xffffff00) >>> 0 === 0xc0000000 || // 192.0.0.0/24 (IETF protocol)
    (value & 0xffffff00) >>> 0 === 0xc0000200 || // 192.0.2.0/24 (TEST-NET-1)
    (value & 0xffffff00) >>> 0 === 0xc0586300 || // 192.88.99.0/24 (6to4 relay)
    (value & 0xffff0000) >>> 0 === 0xc0a80000 || // 192.168.0.0/16 (RFC 1918)
    (value & 0xfffe0000) >>> 0 === 0xc6120000 || // 198.18.0.0/15 (benchmarking)
    (value & 0xffffff00) >>> 0 === 0xc6336400 || // 198.51.100.0/24 (TEST-NET-2)
    (value & 0xffffff00) >>> 0 === 0xcb007100 || // 203.0.113.0/24 (TEST-NET-3)
    (value & 0xe0000000) >>> 0 === 0xe0000000    // 224.0.0.0/3 (multicast, reserved, broadcast)
  );
}

function parseIPv6Words(host: string): number[] | undefined {
  let normalized = host.toLowerCase();
  const lastColon = normalized.lastIndexOf(":");
  if (lastColon >= 0 && normalized.slice(lastColon + 1).includes(".")) {
    const ipv4 = parseIPv4Uint32(normalized.slice(lastColon + 1));
    if (ipv4 === undefined) return undefined;
    const high = ((ipv4 >>> 16) & 0xffff).toString(16);
    const low = (ipv4 & 0xffff).toString(16);
    normalized = `${normalized.slice(0, lastColon)}:${high}:${low}`;
  }
  const halves = normalized.split("::");
  if (halves.length > 2) return undefined;
  const parsePart = (part: string): number[] | undefined => {
    if (!part) return [];
    const tokens = part.split(":");
    const words: number[] = [];
    for (const token of tokens) {
      if (!/^[0-9a-f]{1,4}$/.test(token)) return undefined;
      words.push(Number.parseInt(token, 16));
    }
    return words;
  };
  const left = parsePart(halves[0] ?? "");
  if (!left) return undefined;
  if (halves.length === 1) {
    return left.length === 8 ? left : undefined;
  }
  const right = parsePart(halves[1] ?? "");
  if (!right) return undefined;
  const missing = 8 - (left.length + right.length);
  if (missing < 1) return undefined;
  return [...left, ...Array<number>(missing).fill(0), ...right];
}

function isPrivateIPv6Words(words: number[]): boolean {
  const [w0, w1, w2, w3, w4, w5] = words;
  // ::/96 (includes :: unspecified, ::1 loopback, and deprecated IPv4-compatible ::w6:w7)
  if (w0 === 0 && w1 === 0 && w2 === 0 && w3 === 0 && w4 === 0 && w5 === 0) return true;
  // ::ffff:0:0/96 (IPv4-mapped IPv6, e.g. ::ffff:127.0.0.1 / ::ffff:7f00:1 / ::ffff:169.254.169.254)
  if (w0 === 0 && w1 === 0 && w2 === 0 && w3 === 0 && w4 === 0 && w5 === 0xffff) return true;
  // ::ffff:0:0:0/96 (SIIT IPv4-translated IPv6)
  if (w0 === 0 && w1 === 0 && w2 === 0 && w3 === 0 && w4 === 0xffff && w5 === 0) return true;
  // 64:ff9b::/96 & 64:ff9b:1::/48 (NAT64 IPv4/IPv6 translation)
  if (w0 === 0x0064 && w1 === 0xff9b) return true;
  // 0100::/64 (Discard-only)
  if (w0 === 0x0100 && w1 === 0 && w2 === 0 && w3 === 0) return true;
  // 2001::/32 (Teredo), 2001:2::/48 (Benchmarking), 2001:db8::/32 (Documentation)
  if (w0 === 0x2001 && (w1 === 0x0000 || (w1 === 0x0002 && w2 === 0x0000) || w1 === 0x0db8)) return true;
  // 2002::/16 (6to4 tunneling)
  if (w0 === 0x2002) return true;
  // 3fff::/20 (Documentation, RFC 9637)
  if ((w0 & 0xfff0) === 0x3ff0) return true;
  // fc00::/7 (Unique Local Addresses: fc00:: - fdff::)
  if ((w0 & 0xfe00) === 0xfc00) return true;
  // fe80::/10 (Link-Local Unicast: fe80:: - febf::)
  if ((w0 & 0xffc0) === 0xfe80) return true;
  // fec0::/10 (Deprecated Site-Local: fec0:: - feff::)
  if ((w0 & 0xffc0) === 0xfec0) return true;
  // ff00::/8 (Multicast)
  if ((w0 & 0xff00) === 0xff00) return true;
  return false;
}

function isRedirectResponse(response: Response): boolean {
  return response.status >= 300 && response.status < 400;
}

export async function boundedResponseText(response: Response, maxBytes: number): Promise<string> {
  const length = Number(response.headers.get("content-length") ?? "0");
  if (length > maxBytes) throw new Error("Response too large");
  if (!response.body) return "";

  const chunks: Uint8Array[] = [];
  let byteLength = 0;
  const reader = response.body.getReader();
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      byteLength += value.byteLength;
      if (byteLength > maxBytes) {
        await reader.cancel();
        throw new Error("Response too large");
      }
      chunks.push(value);
    }

  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }

  const data = new Uint8Array(byteLength);
  let offset = 0;
  for (const chunk of chunks) {
    data.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(data);
}

export async function boundedHeadResponseText(response: Response, maxBytes: number, scanFullBody = false): Promise<string> {
  if (!response.body) return "";

  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let text = "";
  let byteLength = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;

      const exceedsLimit = value.byteLength > maxBytes - byteLength;
      const boundedChunk = value.subarray(0, maxBytes - byteLength);
      byteLength += boundedChunk.byteLength;
      text += decoder.decode(boundedChunk, { stream: true });

      const headEnd = text.match(/<\/head\s*>/i);
      if (headEnd?.index !== undefined) {
        const headLength = headEnd.index + headEnd[0].length;
        const head = text.slice(0, headLength);
        if ((!scanFullBody || exceedsLimit) && /<title\b|<meta\b[^>]*(?:description|og:|twitter:)/i.test(head)) {
          await reader.cancel();
          return head;
        }
        if (!scanFullBody && text.length >= headLength + 8_192) {
          await reader.cancel();
          return text.slice(0, headLength + 8_192);
        }
      }

      if (exceedsLimit) {
        await reader.cancel();
        throw new Error("Response too large");
      }
    }

    return text + decoder.decode();
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

function sha256(data: Uint8Array): string {
  return createHash("sha256").update(data).digest("hex");
}

function safeURL(value: string): URL | undefined {
  try {
    return new URL(value);
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return undefined;
  }
}

function canonicalSearchURL(url?: URL): string | undefined {
  if (!url) return undefined;
  const copy = new URL(url.toString());
  copy.search = "";
  copy.hash = "";
  return copy.toString();
}

function normalizeDuckDuckGoURL(value: string): string | undefined {
  try {
    const url = new URL(value, "https://duckduckgo.com");
    if (url.protocol === "https:" && !url.username && !url.password && !url.port
      && ["duckduckgo.com", "www.duckduckgo.com", "html.duckduckgo.com"].includes(url.hostname)
      && (url.pathname === "/l/" || url.pathname === "/l")) {
      const targets = url.searchParams.getAll("uddg");
      if (targets.length !== 0) return targets.length === 1 ? targets[0] || undefined : undefined;
    }
    return url.toString();
  } catch (error) {
    if(error instanceof AnalysisControlError) throw error;
    return undefined;
  }
}

function cleanText(value: string): string {
  return decodeHTML(value)
    .replace(/\s+/g, " ")
    .trim();
}

function stripTags(value: string): string {
  return value.replace(/<[^>]*>/g, " ");
}

export function decodeHTML(value: string): string {
  const character = (code: string, radix: number) => {
    const point = Number.parseInt(code, radix);
    return point > 0 && point <= 0x10ffff && !(point >= 0xd800 && point <= 0xdfff) ? String.fromCodePoint(point) : "\uFFFD";
  };
  return value
    .replace(/&#x([0-9a-fA-F]+);/g, (_, code) => character(code, 16))
    .replace(/&#([0-9]+);/g, (_, code) => character(code, 10))
    .replace(/&amp;/g, "&")
    .replace(/&quot;/g, "\"")
    .replace(/&#034;/g, "\"")
    .replace(/&#39;/g, "'")
    .replace(/&#039;/g, "'")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&nbsp;/g, " ");
}

function unique(values: string[]): string[] {
  const seen = new Set<string>();
  const result: string[] = [];
  for (const value of values.map((item) => item.trim()).filter(Boolean)) {
    if (seen.has(value)) continue;
    seen.add(value);
    result.push(value);
  }
  return result;
}

function canonicalName(value: string): string {
  return value.toLowerCase().replace(/[^a-z0-9\u4e00-\u9fff]+/g, " ").trim();
}
