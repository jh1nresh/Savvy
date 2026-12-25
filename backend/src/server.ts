import { LinkPlaceIntelligence, placePopularity } from "./linkPlaceIntelligence.js";
import { createFunnelAnalyticsHandler } from "./funnelAnalytics.js";
import { analyzeSocialCaption, defaultGooglePlaceSearch } from "./socialSemanticExtraction.js";
import {
  PublicUrlExtractionCache,
  composeLayeredExtractionCache,
} from "./publicUrlExtractionCache.js";
import { createCostOptimizedPlaceSearch } from "./placeSearchCostWaterfall.js";
import { capturedSourceTexts, recordCapturedSourceText, completeEmptySourceAnalysis, prepareCandidate, reconcileSavedCandidates, reuseCapture, supersedeSourceOnlyCandidates, duplicateCandidateGroups, supersededCandidateID, externalCandidateEvidence, sameCandidateIdentity, isGenericSourceOnlyCandidate, supersededCandidateIDs } from "./memoryStorage.js";
import { AnalysisControlError, AnalysisUsageStore, analysisID, analysisLimits, analysisPrices, geminiTokens, normalizeGeminiGenerationConfig, trackAnalysisOperation, withAnalysisUsage } from "./analysisUsage.js";
import { runAnalysisRecovery } from "./analysisRecovery.js";
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { randomUUID, randomBytes } from "node:crypto";
import { decodeJwt, importSPKI, jwtVerify, type JWTPayload, type KeyLike } from "jose";
import {
  APPLE_IDENTITY_ISSUER,
  AppleIdentityTokenError,
  verifiedAppleIdentity,
} from "./appleIdentityToken.js";
import pg, { type PoolClient } from "pg";
import {
  evaluateAccountConfirmationRequest,
  evaluateAccountStatusRequest,
  previousAccountRefSecrets,
  resolveProfileSubject,
  stableAccountRefSecret,
} from "./accountStatus.js";
import { createGuestSession, userIdFromGuestSessionToken } from "./guestSessions.js";
import { recoverMissingAnalysisReceipt } from "./workflowReceiptRecovery.js";
import {
  buildMaatPlaceAnalysis,
  buildPublicPlaceCard,
  buildTrustSummary,
  experienceReviewClaimType,
  experienceReviewMutationScope,
  formatPlaceClaim,
  normalizeExperienceReviewPatch,
  normalizePlaceClaimCreate,
  normalizeRecommendationRequest,
  normalizeUsageReceiptCreate,
  parseProofLevel,
  proofLevelsAtLeast,
  recommendPlacesByClaims,
} from "./placeClaims.js";
import { enrichMaatPlaceAnalysisWithPublicWeb } from "./maatPublicWebAnalysis.js";
import {
  buildSourceSearchCandidatePersistenceBody,
  runSourceSearchRecovery,
  sourceResolutionResponseBody,
  type SourceSearchCandidate,
} from "./sourceSearchWorker.js";
import {
  normalizeRelatedPlaceSourcesRequest,
  RelatedPlaceSourcesInputError,
} from "./relatedPlaceSources.js";
import { createCachedGooglePublicVenueVerifier } from "./googlePublicVenueVerifier.js";
import {
  ChinaPlaceResolverConfigurationError,
  ChinaPlaceResolverInputError,
  normalizeChinaPlaceResolveRequest,
  resolveChinaPlace,
} from "./chinaPlaceResolver.js";
import {
  createPlacePhotoProxyRateLimiter,
  createPlacePhotoResolveRateLimiter,
  executePlaceMediaProxy,
  executePlacePhotoProxy,
  executePlacePhotoResolve,
  PLACE_PHOTO_RESOLVE_MAX_BODY_BYTES,
  PlacePhotoResolveCache,
  resolvePublicApiOrigin,
} from "./placePhotoProxy.js";
import {
  CANONICAL_SCHEMA_VERSION,
  CanonicalSocialPlacesInputError,
  CanonicalSocialPlacesUnavailableError,
  createCanonicalSocialPlacesStore,
  evaluatePublicCanonicalPlacesRequest,
  isValidSavvyPlaceId,
  parseBboxString,
  PUBLIC_PACK_POLICY,
  resolveDefaultCanonicalPackPath,
} from "./canonicalSocialPlaces.js";
import { createOnDemandReviewRefresher } from "./onDemandReviews.js";
import {
  createStarterPackService,
  evaluatePublicStarterPackRequest,
} from "./starterPack.js";
import { CityDemandCollector } from "./trendingCityDemand.js";
import {
  mergeOrganicTrendingIntoCanonicalList,
  PgOrganicCrowdTrendingStore,
} from "./organicCrowdTrending.js";
import type {
  BoundingBox,
  CanonicalPlaceCategory,
  CanonicalPlaceWithSocialLinks,
  RegionJurisdiction,
} from "./canonicalSocialPlaces.js";
import {
  executeRelatedPlaceSourcesEndpoint,
  hasAccountBearerAuthorization,
  RelatedPlaceSourcesOwnerRateLimiter,
} from "./relatedPlaceSourcesEndpoint.js";
import { PgRelatedPlaceSourcesStore } from "./relatedPlaceSourcesStore.js";
import { DuplicateGooglePlaceError, resolveExistingUserGooglePlace } from "./placeGoogleDedup.js";
import { buildClearingBlockDraft } from "./clearingBlocks.js";
import {
  formatPublicSharedPlaceLink,
  formatSharedPlaceLink,
  normalizeSharedPlaceLinkCreate,
  normalizeSharedSenderSnapshot,
  isSharedPlaceLinkExpired,
  publicSharedPlaceLinkSelectSQL,
  sharedPlaceLinkBodyMaxBytes,
} from "./shareLinks.js";
import {
  friendShareEventExpiryDisposition,
  friendShareCodeFromPlaceCreate,
  friendShareExclusiveOpenFailurePredicate,
  friendSharePlaceOriginConflictClause,
  friendShareRecipientMetrics,
  friendShareShareMetrics,
  friendShareVerifiedCohortPredicate,
  isSelfFriendShareRecipient,
  normalizeFriendShareClientEvent,
  recipientPlaceMatchesSharedPayload,
  type FriendShareClientEvent,
  type FriendShareRecipientMetricsRow,
  type FriendShareShareMetricsRow,
} from "./friendShareEvents.js";
import {
  clipListPlaceIdentities,
  clipListSaveResponse,
  existingPlaceMatchingClipIdentity,
  parkOverCapPlacesInReviewInbox,
  planClipListSave,
  type ParkedReviewCandidateSummary,
} from "./clipListSave.js";
import {
  communityRecommendationSignal,
  normalizeFollowRequest,
  normalizeVisibilityRequest,
  parseLens,
  publicRecommendationRow,
} from "./socialContracts.js";
import {
  FollowListInputError,
  listFollowedFriends,
  listFollowedFriendsPage,
  normalizeFollowListOptions,
  unfollowByRelationshipId,
} from "./followList.js";
import {
  canDeleteListItem,
  formatListItemRow,
  formatListMemberRow,
  formatListRow,
  formatPublicListPreview,
  formatShareCodeRow,
  clipListPlacesBodyMaxBytes,
  listBodyMaxBytes,
  listForMember,
  listItemPayloadToPlaceCandidate,
  listItemVoteSummary,
  listMaxItems,
  listMembersForViewer,
  listShareURL,
  listsForMember,
  memberRole,
  normalizeListCloneInput,
  normalizeListCreate,
  normalizeListItemCreate,
  normalizeListItemId,
  normalizeListJoin,
  normalizeListMemberUserId,
  normalizeListShareCode,
  normalizeListVoteInput,
  normalizeShareCodeCreate,
  publicListForShareCode,
  referralShareURL,
  shareCodesForOwner,
} from "./listContracts.js";
import {
  WorkflowContractError,
  normalizePlaceRecoveryWorkOrderCreate,
  normalizePlaceRecoveryRunCreate,
  normalizePlaceRecoveryWorkerResult,
  normalizeUserDecision,
  placeRecoveryWorkflowId,
  placeRecoveryWorkflowVersion,
  receiptForResult,
  analysisReceiptForResult,
  type PlaceRecoveryWorkerResult,
  type UserDecisionInput,
} from "./workflowContracts.js";
import {
  WorkflowConflictError,
  isPendingInvestigateReplay,
  planDecisionTransition,
  validateDecisionAttempt,
  planResultTransition,
  reconcileReputation,
  safeOpaqueRefs,
} from "./workflowLifecycle.js";
import {
  buildRecommendationAnalysisReceiptDraft,
  envelopeForRecommendationAnalysisReceipt,
  normalizeRecommendationAnalysisReceiptPayload,
  RecommendationAnalysisReceiptPayloadError,
  recommendationAnalysisReceiptPayloadMaxBytes,
  sha256CanonicalJson,
  sha256ImmutableWorkflowReceipt,
} from "./receiptEnvelope.js";
import { readSourceRecoveryConfigStatus } from "./sourceRecoveryConfig.js";
import { readAnalysisReadiness } from "./analysisReadiness.js";
import { createPrivyUserProvisioner, PrivyUserProvisioningError } from "./privyUsers.js";
import {
  MemoryContractError,
  normalizePreferenceCreate,
  normalizePreferencePatch,
  normalizeRecommendationOutcome,
} from "./memoryContracts.js";
import {
  R8AgentMetricsQueryError,
  aggregateR8PilotMetrics,
  authorizeR8AgentMetrics,
  normalizeR8AgentMetricsQuery,
  r8AgentMetricsFailureLabels,
  r8AgentMetricsSql,
  type R8AgentMetricsRow,
} from "./r8AgentMetrics.js";
import {
  TrekKmlExportError,
  buildTrekKml,
  normalizeTrekKmlExportRequest,
  trekKmlPlacesSql,
  trekKmlResponseHeaders,
  type TrekKmlPlaceRow,
} from "./trekKmlExport.js";
import {
  TripSnapshotInputError,
  canonicalizeOwnedTripStops,
  deleteTripStopsSql,
  normalizeTripStopSnapshot,
  validateTripMetadataSnapshot,
  ownedTripForUpdateSql,
  ownedTripPlacesSql,
  type CanonicalTripStopSnapshot,
  type NormalizedTripStopSnapshot,
  type OwnedTripPlaceRow,
} from "./tripPersistence.js";
import {
  buildGeminiUsageEvent,
  buildUsageQuotaPreview,
  type AIUsageEvent,
  type UsageEventOutcome,
} from "./usageQuota.js";
import {
  monthlyLimitUnits,
  verifyAppleSignedTransaction,
} from "./proEntitlement.js";
import {
  notificationEffect,
  verifyAppleNotification,
} from "./appleNotifications.js";
import {
  storeAppleEntitlement, applyAppleNotification, entitlementTier, readEntitlementReadiness,
  EntitlementOwnershipError, EntitlementBindingRequiredError,
  appAccountTokenFor, isEntitlementSchemaUnavailable,
} from "./entitlementPersistence.js";
import {
  deleteReferralDataForUser,
  getReferralSummaryForUser,
  redeemReferralCode,
  referralBonusForUser,
  ReferralRedeemError,
  ZERO_REFERRAL_BONUS,
  type ReferralSummary,
} from "./referralRewards.js";
import { deleteAccount } from "./accountDeletion.js";
import {
  SavedPlaceLimitError,
  assertNewSavedPlaceAllowed,
  effectiveFreeSavedPlaceLimitForTransaction,
  updateSavedPlaceWithinLimit,
  deleteSavedPlace,
  savedPlaceDeleteScope,
  savedPlaceGrowthSnapshot,
  assertSavedPlaceGrowthAllowed,
} from "./savedPlaceLimit.js";
import {
  sanitizePlacePatchBody,
  sanitizePlacePostBody,
  sanitizePlaceWorkflowBody,
} from "./googlePlacesPhotoWrite.js";
import {
  FriendRatingError, listFriendRatings, getFriendRating, ownFriendRatings,
  putFriendRating, withdrawFriendRating, saveFriendRating, savedFriendAttributions,
} from "./friendRatings.js";
import { sharedPostBodyMaxBytes } from "./sharedPostPhotos.js";
import { listSharedPosts, getSharedPostPhoto, getSharedPost, putSharedPost, withdrawSharedPost, saveSharedPost, savedPostAttributions, getPassport, getSocialProfile } from "./sharedPosts.js";
import { evaluatePublicDiscoveryRequest } from "./publicDiscoveryEndpoint.js";
import { listPublicDiscoveryPosts } from "./publicDiscovery.js";
import { listDatabasePublicDiscoveryPosts } from "./editorialDiscoveryStore.js";
import {
  ASSISTANT_QUERY_MAX_BODY_BYTES,
  createAssistantQueryRateLimiter,
  executeAssistantQuery,
  normalizeAssistantQueryRequest,
} from "./assistantQuery.js";
import {
  createScreenshotCaptureRateLimiter,
  executeScreenshotCapture,
  normalizeScreenshotCaptureRequest,
  SCREENSHOT_CAPTURE_MAX_BODY_BYTES,
  ScreenshotCaptureInputError,
} from "./screenshotPrompt.js";
import {
  applyDailyAIQuotaHeaders,
  dailyAILimitExceededBody,
  DailyAIQuotaStore,
  DailyAIQuotaUnavailableError,
} from "./aiQuota.js";
import {
  createGoogleMapsListImportRateLimiter,
  executeGoogleMapsListImport,
  GOOGLE_MAPS_LIST_IMPORT_MAX_BODY_BYTES,
} from "./googleMapsListImport.js";
import { loadPublicDiscoverySaveIntake } from "./publicDiscoverySaveIntake.js";
import {
  normalizeShareAnalyzeInput,
  normalizeShareInstallationId,
  shareAnalysisInputHash,
  shareExtensionAnalysisResponse,
  ShareExtensionSessionError,
  ShareExtensionSessionStore,
} from "./shareExtensionSessions.js";
import {
  ApnsNotifier,
  DevicePushTokenError,
  DevicePushTokenStore,
  normalizeDevicePushTokenInput,
  normalizeDevicePushTokenValue,
} from "./apnsNotifier.js";
import {
  createForegroundShareAnalysisReuser,
  createShareAsyncExtractionExecutor,
  formatShareAsyncJobAccepted,
  formatShareAsyncJobDetail,
  type InFlightForegroundShareAnalysis,
  normalizeShareAsyncJobCreateInput,
  SHARE_ASYNC_JOB_MAX_BODY_BYTES,
  ShareAsyncJobError,
  ShareAsyncJobRunner,
  ShareAsyncJobStore,
} from "./shareAsyncJobs.js";

type JsonBody = Record<string, unknown>;
type QueryValue = string | number | boolean | Date | string[] | JsonBody | JsonBody[] | null;

const { Pool } = pg;

const databaseUrl = requireEnv("DATABASE_URL");
const privyAppId = requireEnv("PRIVY_APP_ID");
const privyVerificationKey = requireEnv("PRIVY_VERIFICATION_KEY");
const privyAppSecret = process.env.PRIVY_APP_SECRET?.trim();
const guestSessionSecret = process.env.SAVE_GUEST_SESSION_SECRET?.trim() || randomBytes(32).toString("hex");
const defaultJsonBodyMaxBytes = 256 * 1024;
const geminiProxyRequestMaxBytes = 64 * 1024;
const geminiProxyResponseMaxBytes = 512 * 1024;
const relatedPlaceSourcesRateLimiter = new RelatedPlaceSourcesOwnerRateLimiter();
const assistantQueryRateLimiter = createAssistantQueryRateLimiter();
const screenshotCaptureRateLimiter = createScreenshotCaptureRateLimiter();
const googleMapsListImportRateLimiter = createGoogleMapsListImportRateLimiter();
const verifyRelatedSourcesPublicVenue = createCachedGooglePublicVenueVerifier({
  apiKey: process.env.GOOGLE_PLACES_API_KEY,
});

const publicSourceIntakeDirectory = process.env.SAVE_PUBLIC_DISCOVERY_DRAFT_INTAKE_DIR;
const publicSourceIntake = publicSourceIntakeDirectory
  ? await loadPublicDiscoverySaveIntake(publicSourceIntakeDirectory, process.env.SAVE_PUBLIC_DISCOVERY_INDEX_FILE).catch(() => {
    console.warn("[public-discovery] Save-source intake could not start");
    return undefined;
  })
  : undefined;

const pool = new Pool({
  connectionString: databaseUrl,
  ssl: databaseSSLConfig(databaseUrl),
  options: "-c search_path=public",
});
const dailyAIQuotaStore = new DailyAIQuotaStore({ pool });
// Isolate health probes from user requests; bound connection, queue and SQL waits.
const analysisHealthPool = new Pool({
  connectionString: databaseUrl, ssl: databaseSSLConfig(databaseUrl),
  options: "-c search_path=public",
  max: 1, connectionTimeoutMillis: 2_000, statement_timeout: 2_000, query_timeout: 3_000,
  idleTimeoutMillis: 10_000, allowExitOnIdle: true,
});
analysisHealthPool.on("error", () => console.error("Analysis health database connection unavailable"));
const relatedPlaceSourcesStore = new PgRelatedPlaceSourcesStore(
  (sql, values) => pool.query(sql, [...values] as QueryValue[]),
);
const canonicalSocialPlacesStore = createCanonicalSocialPlacesStore({
  pool,
  packFilePath: resolveDefaultCanonicalPackPath(process.env),
});
const publicUrlExtractionCache = new PublicUrlExtractionCache({ pool });
const costOptimizedPlaceSearch = createCostOptimizedPlaceSearch({
  canonicalStore: canonicalSocialPlacesStore,
  chinaConfig: {
    usageAuthorized: process.env.AMAP_USAGE_AUTHORIZED === "true",
    internationalApiKey: process.env.AMAP_INTERNATIONAL_WEB_SERVICE_KEY,
    domesticApiKey: process.env.AMAP_WEB_SERVICE_KEY,
  },
  googleSearch: defaultGooglePlaceSearch,
});
const onDemandReviewRefresher = createOnDemandReviewRefresher({
  pool,
  getPlace: (id) => canonicalSocialPlacesStore.getPlace(id),
});
const starterPackService = createStarterPackService({
  canonicalStore: canonicalSocialPlacesStore,
});
const cityDemandCollector = new CityDemandCollector(
  (sql, params) => pool.query(sql, params as QueryValue[]),
  { flushIntervalMs: 60_000 },
);
const organicCrowdTrendingStore = new PgOrganicCrowdTrendingStore(pool);

let verificationKeyPromise: Promise<KeyLike> | undefined;
const privyUserProvisioner = createPrivyUserProvisioner({
  appId: privyAppId,
  appSecret: privyAppSecret,
});

const placeFields = [
  "id",
  "name",
  "address",
  "city",
  "latitude",
  "longitude",
  "google_place_id",
  "category",
  "status",
  "rating",
  "note",
  "source_url",
  "source_platform",
  "coordinate_system",
  "location_provider",
  "provider_place_id",
  "provider_map_url",
  "source_image_url",
  "extracted_dishes",
  "memory_meta",
  "price_range",
  "recommender",
  "google_rating",
  "google_price_level",
  "opening_hours",
  "created_at",
] as const;

const tripFields = [
  "id",
  "name",
  "city",
  "start_date",
  "end_date",
  "is_optimized",
  "created_at",
] as const;

const tripStopFields = [
  "id",
  "place_id",
  "place_name",
  "day",
  "order_index",
  "start_time",
  "duration",
  "note",
] as const;

const profileFields = [
  "display_name",
  "avatar_url",
  "handle",
  "referral_code",
] as const;

const captureFields = [
  "id",
  "source_type",
  "source_url",
  "raw_text",
  "title",
  "status",
  "created_at",
] as const;

const placeCandidateFields = [
  "id",
  "capture_id",
  "workflow_run_id",
  "place_id",
  "name",
  "address",
  "city",
  "latitude",
  "longitude",
  "evidence",
  "confidence",
  "missing_info",
  "status",
  "created_at",
] as const;

const placeClaimFields = [
  "id",
  "place_id",
  "claim_type",
  "claim",
  "idempotency_key",
  "agent_usable_summary",
  "author_type",
  "author_public_handle",
  "author_relationship",
  "proof_level",
  "evidence_refs",
  "visibility",
  "confidence",
  "context",
  "ratings",
  "observed_at",
  "expires_or_stale_after",
  "created_at",
] as const;

const experienceReviewPatchFields = [
  "claim",
  "agent_usable_summary",
  "context",
  "ratings",
  "observed_at",
  "expires_or_stale_after",
] as const;

const claimUsageReceiptFields = [
  "id",
  "claim_id",
  "place_id",
  "consumer_agent_id",
  "consumer_user_id",
  "action",
  "outcome",
  "created_at",
] as const;

const recommendationAnalysisReceiptFields = [
  "id",
  "user_id",
  "product",
  "receipt_type",
  "agent_id",
  "capability",
  "input_hash",
  "output_hash",
  "private_payload_ref",
  "private_payload",
  "public_summary",
  "preference_signals",
  "evaluator_verdict",
  "settlement_state",
  "created_at",
] as const;

const memoryPreferenceFields = [
  "user_id",
  "preference_type",
  "normalized_value",
  "context",
  "polarity",
  "source",
  "evidence_refs",
  "evidence_count",
  "confidence",
  "status",
  "corrected_from_id",
] as const;

const recommendationOutcomeFields = [
  "user_id",
  "recommendation_id",
  "labels",
  "label_source",
  "candidate_ids",
  "place_ids",
  "memory_refs",
  "evidence_refs",
  "correction_class",
  "receipt_ref",
  "model_version",
  "retrieval_version",
] as const;

const agentDecisionFields = [
  "id",
  "candidate_id",
  "action",
  "reason",
  "created_at",
] as const;

const agentToolCallFields = [
  "id",
  "capability_id",
  "capture_id",
  "recommendation_set_id",
  "input",
  "output",
  "status",
  "error",
  "created_at",
] as const;

const recommendationSetFields = [
  "id",
  "capture_id",
  "prompt",
  "summary",
  "context",
  "status",
  "created_at",
] as const;

const recommendationItemFields = [
  "id",
  "recommendation_set_id",
  "place_candidate_id",
  "place_id",
  "rank",
  "title",
  "rationale",
  "r8_score",
  "slr_status",
  "evidence",
  "created_at",
] as const;

const sharedPlaceLinkFields = [
  "code",
  "user_id",
  "source_place_id",
  "sender_display_name",
  "sender_handle",
  "source_verified_at",
  "note_consent_version",
  "payload",
  "expires_at",
] as const;

const workflowRunFields = [
  "work_order_id",
  "workflow_id",
  "listing_id",
  "user_id",
  "source_url",
  "source_type",
  "status",
  "result_type",
  "confidence",
  "evidence_tier",
  "result_evidence_refs",
  "result_candidate_refs",
  "current_attempt_no",
  "credit_reserved",
  "credit_settlement",
  "receipt_id",
  "completed_at",
] as const;

const workOrderFields = [
  "workflow_id",
  "listing_id",
  "user_id",
  "intent",
  "input_type",
  "input_ref",
  "source_url",
  "evaluator_policy_id",
  "settlement_mode",
  "budget_policy",
  "status",
] as const;

const userDecisionFields = [
  "id",
  "run_id",
  "user_id",
  "attempt_no",
  "candidate_id",
  "final_place_id",
  "action",
  "edited_payload",
  "reason",
  "reason_code",
  "idempotency_key",
  "before_hash",
  "after_hash",
] as const;

const workflowReceiptFields = [
  "run_id",
  "workflow_id",
  "workflow_version",
  "operator_id",
  "requester_id",
  "receipt_type",
  "attempt_no",
  "result_revision",
  "idempotency_key",
  "supersedes_receipt_id",
  "is_current",
  "failure_code",
  "failed_step",
  "retryable",
  "decision_id",
  "job_id",
  "agent_id",
  "model_provenance",
  "model_provenance_bucket",
  "input_hash",
  "output_hash",
  "permission_snapshot",
  "tool_trace_refs",
  "latency_ms",
  "cost_estimate",
  "failure_reason",
  "user_feedback_action",
  "quality_delta",
  "reputation_delta",
  "verdict",
  "settlement",
  "evaluator_summary",
  "evidence_refs",
  "candidate_refs",
  "receipt_hash",
  "anchor_status",
  "private_url",
  "privacy_validated",
] as const;

const clearingBlockFields = [
  "chain_namespace",
  "user_id",
  "block_number",
  "previous_block_hash",
  "merkle_root",
  "receipt_count",
  "block_hash",
  "signer_agent_id",
  "anchor_status",
  "anchor_chain",
  "anchor_tx_hash",
] as const;

const clearingBlockItemFields = [
  "block_id",
  "receipt_id",
  "receipt_hash",
  "merkle_proof",
  "position",
] as const;

const creditLedgerFields = [
  "run_id",
  "user_id",
  "attempt_no",
  "decision_id",
  "settlement_key",
  "delta",
  "reason",
  "settlement",
] as const;

const workflowReputationSnapshotFields = [
  "requester_id",
  "listing_id",
  "workflow_id",
  "workflow_version",
  "source_type",
  "operator_id",
  "model_provenance_bucket",
  "policy_version",
  "is_current",
  "run_count",
  "operational_success_count",
  "technical_failure_count",
  "confirmed_count",
  "edited_count",
  "rejected_count",
  "source_only_count",
  "refund_count",
  "median_latency_ms",
  "user_decision_coverage",
  "operational_success_rate",
  "confirmation_rate",
  "edit_rate",
  "rejection_rate",
  "technical_failure_rate",
  "pass_count",
  "partial_count",
  "fail_count",
  "confirmed_save_count",
  "user_rejection_count",
  "hallucination_report_count",
] as const;

const jsonbFields = new Set([
  "model_provenance",
  "permission_snapshot",
  "cost_estimate",
  "context",
  "evidence",
  "edited_payload",
  "input",
  "input_schema",
  "budget_policy",
  "output",
  "output_schema",
  "payload",
  "private_payload",
  "public_summary",
  "ratings",
  "memory_meta",
]);

const analysisUsageStore = new AnalysisUsageStore(pool);
const shareExtensionSessionStore = new ShareExtensionSessionStore(pool);
const devicePushTokenStore = new DevicePushTokenStore(pool);
const apnsNotifier = new ApnsNotifier();
const shareAsyncJobStore = new ShareAsyncJobStore(pool);
const inFlightForegroundShareAnalyses = new Map<string, InFlightForegroundShareAnalysis>();
const shareAsyncJobRunner = new ShareAsyncJobRunner({
  store: shareAsyncJobStore,
  pushTokenStore: devicePushTokenStore,
  apnsNotifier,
  executeExtraction: createShareAsyncExtractionExecutor({
    analysisUsageStore,
    ownerCacheForUser: (userId) => new LinkPlaceIntelligence(pool).ownerCache(userId),
    publicCache: publicUrlExtractionCache,
    search: costOptimizedPlaceSearch,
    lookupSavedPlaceIds: async (userId, verifiedPlaceIds) => {
      const { rows } = await pool.query(
        "select google_place_id from places where user_id = $1 and google_place_id = any($2::text[])",
        [userId, verifiedPlaceIds],
      );
      return new Set(
        rows
          .map((row) => (typeof row.google_place_id === "string" ? row.google_place_id.trim() : ""))
          .filter(Boolean),
      );
    },
    reuseForegroundAnalysis: createForegroundShareAnalysisReuser({
      inFlight: inFlightForegroundShareAnalyses,
      findOwnerAnalysis: (userId, analysisId) => shareExtensionSessionStore.findOwnerAnalysis(userId, analysisId),
    }),
  }),
});
const handleFunnelAnalyticsEvent = createFunnelAnalyticsHandler();

createServer(async (request, response) => {
  if (request.method === "OPTIONS") {
    return sendJson(response, null, 204);
  }

  try {
    const url = new URL(request.url ?? "/", "http://localhost");
    if (request.method === "GET" && url.pathname === "/") {
      return sendJson(response, { ok: true, service: "save-backend" });
    }
    if (request.method === "GET" && url.pathname === "/health/source-recovery") {
      const [status, analysis] = await Promise.all([
        readSourceRecoveryConfigStatus(),
        readAnalysisReadiness(sql => analysisHealthPool.query(sql)),
      ]);
      const ready = status.ready && analysis.ready;
      response.setHeader("Cache-Control", "no-store");
      return sendJson(response, { ...status, analysis, ready }, ready ? 200 : 503);
    }
    if (request.method === "GET" && url.pathname === "/health/entitlements") {
      const status = await readEntitlementReadiness(analysisHealthPool);
      response.setHeader("Cache-Control", "no-store");
      return sendJson(response, status, status.ready ? 200 : 503);
    }
    // Apple posts server notifications with no user session. Authentication is
    // the JWS signature itself, verified against the pinned Apple root, so this
    // route is matched before the bearer-token gate.
    if (request.method === "POST" && url.pathname === "/v0/notifications/apple") {
      return await handleAppleServerNotification(request, response);
    }
    // Fail-open client funnel telemetry (non-PII, allowlisted events).
    if (request.method === "POST" && url.pathname === "/v0/analytics/events") {
      return await handleFunnelAnalyticsEvent(request, response);
    }

    const rawSegments = url.pathname.split("/").filter(Boolean);
    if (rawSegments.join("/") === "internal/r8/pilot-metrics") {
      return await handleR8AgentPilotMetrics(request, response, url);
    }
    if (rawSegments.join("/") === "internal/friend-share/events") {
      return await handleInternalFriendShareEvents(request, response, url);
    }
    const isPublicV0 = rawSegments[0] === "public" && rawSegments[1] === "v0";
    if (isPublicV0) {
      return await handlePublicV0(request, response, rawSegments.slice(2), url);
    }

    const isV0 = rawSegments[0] === "v0";
    const segments = isV0 ? rawSegments.slice(1) : rawSegments;
    const [resource, id] = segments;

    if (request.method === "GET" && resource === "referrals" && !(isV0 && (id === "me" || id === "redeem"))) {
      return await handleReferrals(request, response, id, url);
    }
    if (
      isV0
      && request.method === "POST"
      && resource === "shared-place-links"
      && id
      && segments[2] === "events"
    ) {
      return await handlePublicFriendShareEvent(request, response, id);
    }
    if (isV0 && request.method === "GET" && resource === "shared-place-links" && id && segments.length === 2) {
      return await handleSharedPlaceLinkPublic(response, id);
    }
    if (isV0 && request.method === "GET" && resource === "shared-list-links" && id && segments.length === 2) {
      return await handleSharedListLinkPublic(response, id);
    }
    if (isV0 && request.method === "POST" && resource === "guest-sessions" && !id) {
      return sendJson(response, createGuestSession(guestSessionSecret), 201);
    }

    if (isV0 && request.method === "GET" && resource === "clip-apple-session" && !id) {
      response.setHeader("Cache-Control", "private, no-store");
      const token = request.headers.authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
      if (!token) return sendJson(response, { error: "Missing bearer token" }, 401);
      let appleIssuer = false;
      try {
        appleIssuer = decodeJwt(token).iss === APPLE_IDENTITY_ISSUER;
      } catch {
        appleIssuer = false;
      }
      if (!appleIssuer) {
        return sendJson(response, { error: "Apple identity token required" }, 401);
      }
      try {
        const privyUserId = await lookupAppleLinkedPrivySubject(token);
        return sendJson(response, { version: "v0", privy_user_id: privyUserId });
      } catch (error) {
        if (error instanceof AppleIdentityTokenError) {
          return sendJson(response, { error: error.message }, 401);
        }
        if (error instanceof ApiError) {
          return sendJson(response, { error: error.message }, error.status);
        }
        throw error;
      }
    }

    if (isV0 && resource === "account-status") {
      if (segments.length > 2 || (segments.length === 2 && segments[1] !== "confirm")) {
        return sendJson(response, { error: "Not found" }, 404);
      }
      response.setHeader("Cache-Control", "private, no-store");
      response.setHeader("Vary", "Authorization, X-SAVE-Account-Ref");
      response.setHeader("Referrer-Policy", "no-referrer");
      if (segments[1] === "confirm") {
        if (request.method !== "POST") {
          return sendJson(response, { error: "Method not allowed" }, 405);
        }
        const body = await readJson(request, 2_048);
        const client = await pool.connect();
        try {
          const result = await evaluateAccountConfirmationRequest({
            method: request.method,
            authorizationHeader: request.headers.authorization,
            accountRefSecret: stableAccountRefSecret(process.env),
            expectedAccountRef: body.account_ref,
            verifySubject: verifiedPrivyAccessSubject,
            beginTransaction: async () => { await client.query("begin"); },
            lockSubject: (subject) => lockProfileSubject(client, subject),
            query: (sql, values) => client.query(sql, [...values] as QueryValue[]),
            createProfile: async (subject) => {
              await client.query(
                `insert into profiles (id, display_name)
                 select $1, 'Savvy User'
                 where not exists (
                   select 1 from profiles where privy_user_id = $1
                 )
                 on conflict (id) do nothing`,
                [subject],
              );
            },
            commitTransaction: async () => { await client.query("commit"); },
            rollbackTransaction: async () => { await client.query("rollback"); },
          });
          return sendJson(response, result.body, result.statusCode);
        } finally {
          client.release();
        }
      }
      const result = await evaluateAccountStatusRequest({
        method: request.method,
        authorizationHeader: request.headers.authorization,
        accountRefSecret: stableAccountRefSecret(process.env),
        previousAccountRefSecrets: previousAccountRefSecrets(process.env),
        presentedAccountRef: request.headers["x-save-account-ref"],
        verifySubject: verifiedPrivyAccessSubject,
        query: (sql, values) => pool.query(sql, [...values] as QueryValue[]),
      });
      return sendJson(response, result.body, result.statusCode);
    }

    // Share Extension credentials are deliberately route-scoped. Session
    // creation accepts a real Privy bearer; later calls accept only the
    // revocable restricted token and never pass through resolveUserId().
    if (isV0 && resource === "share-extension" && id === "async-jobs") {
      return await handleShareAsyncJobs(request, response, segments.slice(2));
    }
    if (isV0 && resource === "share-extension") {
      return await handleShareExtension(request, response, segments.slice(1));
    }

    // Read-only screenshot-to-plan vision endpoint: accepts either the
    // route-scoped revocable Share Extension token (x-save-share-token) or
    // standard Bearer auth via resolveUserId(), without widening resolveUserId().
    if (isV0 && resource === "capture" && id === "screenshot" && segments.length === 2) {
      return await handleScreenshotCapture(request, response);
    }

    if (isV0 && resource === "discovery") {
      response.setHeader("Cache-Control", "private, no-store");
      response.setHeader("Vary", "Authorization, X-Savvy-Discovery-Associations, X-Savvy-Discovery-Google-Venues, X-Savvy-Discovery-Catalog-Venues, X-Savvy-Discovery-Large-Index");
      const hasStaticIndex = Boolean(process.env.SAVE_PUBLIC_DISCOVERY_INDEX_FILE?.trim());
      const result = await evaluatePublicDiscoveryRequest({
        method: request.method,
        authorization: request.headers.authorization,
        url,
        verifySubject: verifiedPrivyAccessSubject,
        multiVenue: request.headers["x-savvy-discovery-associations"] === "1",
        googleVenues: request.headers["x-savvy-discovery-google-venues"] === "1",
        catalogVenues: request.headers["x-savvy-discovery-catalog-venues"] === "1",
        largeIndex: request.headers["x-savvy-discovery-large-index"] === "1",
        readPosts: hasStaticIndex
          ? (requestUrl, caps) => listPublicDiscoveryPosts(requestUrl, caps)
          : (requestUrl, caps) => listDatabasePublicDiscoveryPosts(pool, requestUrl, caps),
      });
      return sendJson(response, result.body, result.statusCode);
    }

    const userId = await resolveUserId(request);

    if (isV0 && resource === "account" && !id) {
      if (request.method !== "DELETE") {
        return sendJson(response, { error: "Method not allowed" }, 405);
      }
      if (!privyUserProvisioner) {
        return sendJson(response, { error: "Account deletion is temporarily unavailable" }, 503);
      }
      const token = request.headers.authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
      if (!token) return sendJson(response, { error: "Missing bearer token" }, 401);
      const privyUserId = await verifiedPrivyAccessSubject(token);
      await deleteAccount({
        deleteProfile: async () => {
          await deleteReferralDataForUser(pool, userId);
          await pool.query(
            "delete from profiles where id = $1 returning id",
            [userId],
          );
        },
        deletePrivyUser: () => privyUserProvisioner.deleteUser(privyUserId),
      });
      return sendJson(response, null, 204);
    }

    await ensureProfile(userId);

    if (!isV0 && resource === "place-resolve") {
      return await handlePlaceResolve(request, response, userId);
    }

    if (isV0 && resource === "places" && id === "recommend-by-claims") {
      return await handleRecommendByClaims(request, response, userId);
    }
    if (isV0 && resource === "places" && id === "photos" && segments[2] === "resolve" && segments.length === 3) {
      return await handlePlacePhotoResolve(request, response, userId);
    }
    if (isV0 && resource === "places" && id === "photo" && segments.length === 2) {
      return await handlePlacePhotoProxy(request, response, url, userId);
    }
    if (isV0 && resource === "places" && id === "media" && segments.length === 2) {
      return await handlePlaceMediaProxy(request, response, url, userId);
    }
    if (isV0 && resource === "recommendation-analysis-receipts") {
      return await handleRecommendationAnalysisReceipts(request, response, userId);
    }
    if (isV0 && resource === "memory-preferences") {
      return await handleMemoryPreferences(request, response, id, segments[2], userId);
    }
    if (isV0 && resource === "recommendation-outcomes") {
      return await handleRecommendationOutcomes(request, response, userId);
    }
    if (isV0 && resource === "friend-share-events") {
      return await handleFriendShareEvents(request, response, url, userId);
    }
    if (isV0 && resource === "claims" && id === "usage-receipts") {
      return await handleAuthenticatedClaimUsageReceipts(request, response, userId);
    }
    if (isV0 && resource === "exports" && id === "trek-kml") {
      return await handleTrekKmlExport(request, response, userId);
    }
    if (isV0 && resource === "usage" && id === "quota" && segments.length === 2) {
      return await handleUsageQuotaPreview(request, response, userId);
    }
    if (isV0 && resource === "referrals" && segments.length === 2 && (id === "me" || id === "redeem")) {
      if (!hasAccountBearerAuthorization(request.headers.authorization)) {
        return sendJson(response, { error: "Sign in to a Savvy account to manage referrals" }, 401);
      }
      return await handleReferralRewards(request, response, id, userId);
    }
    if (isV0 && resource === "entitlements" && id === "apple") {
      if (!hasAccountBearerAuthorization(request.headers.authorization)) {
        return sendJson(response, { error: "Sign in to a Savvy account to manage purchases" }, 401);
      }
      if (segments.length === 3 && segments[2] === "account-token") {
        if (request.method !== "GET") return sendJson(response, { error: "Method not allowed" }, 405);
        response.setHeader("Cache-Control", "private, no-store");
        return sendJson(response, { app_account_token: appAccountTokenFor(userId) });
      }
      if (segments.length === 2) return await handleAppleEntitlement(request, response, userId);
    }
    if (isV0 && resource === "analysis") {
      return await handleAnalysis(request,response,segments.slice(1),userId);
    }
    if (isV0 && resource === "llm") {
      return await handleLLMProxy(request, response, segments.slice(1), userId);
    }
    if (isV0 && resource === "assistant" && id === "query" && segments.length === 2) {
      return await handleAssistantQuery(request, response, userId);
    }
    if (isV0 && resource === "import" && id === "google-maps-list" && segments.length === 2) {
      return await handleGoogleMapsListImport(request, response, userId);
    }
    if (isV0 && resource === "places" && id && segments[2] === "verified-claims") {
      return await handlePlaceVerifiedClaims(request, response, id, segments[3], url, userId);
    }
    if (isV0 && resource === "places" && id && segments[2] === "maat-analysis") {
      return await handlePlaceMaatAnalysis(request, response, id, url, userId);
    }
    if (isV0 && resource === "places" && id && segments[2] === "related-sources") {
      return await handlePlaceRelatedSources(request, response, id, userId);
    }
    if (isV0 && resource === "places" && id && segments[2] === "consensus" && segments.length === 3) {
      return await handleOwnedPlaceConsensus(request, response, id, url, userId);
    }
    if (isV0 && resource === "places" && id && segments[2] === "trust-summary") {
      return await handlePlaceTrustSummary(request, response, id, userId);
    }
    if (isV0 && ["shared-posts", "passports", "social-profile", "followers"].includes(resource)) {
      response.setHeader("Cache-Control", "private, no-store");
      response.setHeader("Vary", "Authorization");
      if (resource === "social-profile" && request.method === "GET" && segments.length === 1) {
        return sendJson(response, await getSocialProfile(pool, userId));
      }
      if (resource === "passports" && request.method === "GET" && id && segments.length === 2) {
        return sendJson(response, await getPassport(pool, userId, decodeURIComponent(id), url));
      }
      if (resource === "followers" && request.method === "GET" && segments.length === 1) {
        try {
          return sendJson(response, await listFollowedFriendsPage(userId, normalizeFollowListOptions({
            search: url.searchParams.get("q"), limit: url.searchParams.get("limit"), cursor: url.searchParams.get("cursor"),
          }), (sql, values) => pool.query(sql, [...values] as QueryValue[]), "followers"));
        } catch (error) {
          if (error instanceof FollowListInputError) return sendJson(response, { error: error.message }, 400);
          throw error;
        }
      }
      if (resource === "shared-posts") {
        if (request.method === "GET" && id && segments.length === 4 && segments[2] === "photos") {
          const data = await getSharedPostPhoto(pool, userId, id, segments[3]);
          response.setHeader("Content-Type", "image/jpeg");
          response.setHeader("X-Content-Type-Options", "nosniff");
          response.writeHead(200);
          return response.end(data);
        }
        if (request.method === "GET" && segments.length === 1) return sendJson(response, await listSharedPosts(pool, userId, url));
        if (request.method === "GET" && segments.length === 2 && id === "reminders") return sendJson(response, await listSharedPosts(pool, userId, url, "reminders"));
        if (request.method === "GET" && segments.length === 2 && id === "mine") return sendJson(response, await listSharedPosts(pool, userId, url, "mine"));
        if (request.method === "GET" && segments.length === 2 && id === "saved") return sendJson(response, await savedPostAttributions(pool, userId));
        if (id && segments.length === 2) {
          if (request.method === "GET") return sendJson(response, await getSharedPost(pool, userId, id));
          if (request.method === "PUT") return sendJson(response, await putSharedPost(pool, userId, id, await readJson(request, sharedPostBodyMaxBytes)));
          if (request.method === "DELETE") {
            await withdrawSharedPost(pool, userId, id);
            return sendJson(response, null, 204);
          }
        }
        if (id && request.method === "POST" && segments.length === 3 && segments[2] === "save") {
          const body = await readJson(request, 2048);
          if (Object.keys(body).length) return sendJson(response, { error: "Save accepts only the shared post id" }, 400);
          return sendJson(response, formatPlace(await saveSharedPost(pool, userId, id)), 201);
        }
      }
      return sendJson(response, { error: "Unsupported social route" }, 405);
    }
    if (isV0 && resource === "friend-ratings") {
      response.setHeader("Cache-Control", "private, no-store");
      response.setHeader("Vary", "Authorization");
      if (request.method === "GET" && segments.length === 1) return sendJson(response, await listFriendRatings(pool, userId, url));
      if (request.method === "GET" && segments.length === 2 && id === "mine") return sendJson(response, await ownFriendRatings(pool, userId));
      if (request.method === "GET" && segments.length === 2 && id === "saved") return sendJson(response, await savedFriendAttributions(pool, userId));
      if (id && segments.length === 2) {
        if (request.method === "GET") return sendJson(response, await getFriendRating(pool, userId, id));
        if (request.method === "PUT") return sendJson(response, await putFriendRating(pool, userId, id, await readJson(request, 2048)));
        if (request.method === "DELETE") {
          await withdrawFriendRating(pool, userId, id);
          return sendJson(response, null, 204);
        }
      }
      if (id && request.method === "POST" && segments.length === 3 && segments[2] === "save") {
        const body = await readJson(request, 2048);
        if (Object.keys(body).length) return sendJson(response, { error: "Save accepts only the shared rating id" }, 400);
        return sendJson(response, formatPlace(await saveFriendRating(pool, userId, id)), 201);
      }
      return sendJson(response, { error: "Unsupported friend ratings route" }, 405);
    }
    if (resource === "places" && id && segments[2] === "visibility") {
      return await handlePlaceVisibility(request, response, id, userId);
    }
    if (isV0 && resource === "place-intelligence" && id === "trending" && segments.length === 2) {
      if (request.method !== "GET") return sendJson(response, { error: "Unsupported popularity route" }, 405);
      response.setHeader("Cache-Control","private, no-store");
      try { return sendJson(response, await placePopularity(pool)); }
      catch (error) {
        if (isMissingRelationError(error)) return sendJson(response, { error: "Place intelligence migration required" }, 503);
        throw error;
      }
    }
    if (isV0 && resource === "places" && id && segments[2] === "source-associations" && segments.length === 3) {
      if (request.method !== "GET") return sendJson(response, { error: "Unsupported source associations route" }, 405);
      if (!isUuid(id)) return sendJson(response, { error: "Invalid place ID" }, 400);
      response.setHeader("Cache-Control","private, no-store");
      const result = await new LinkPlaceIntelligence(pool).sources(userId,id);
      return result ? sendJson(response,result) : sendJson(response,{error:"Place not found"},404);
    }
    if (resource === "places") return await handlePlaces(request, response, id, userId, url);
    if (resource === "trips") return await handleTrips(request, response, id, userId);
    if (resource === "profile") return await handleProfile(request, response, userId);
    if (resource === "follows") {
      return await handleFollows(request, response, id, url, userId, isV0);
    }
    if (isV0 && resource === "shared-place-links") return await handleSharedPlaceLinks(request, response, id, userId);
    if (isV0 && resource === "devices" && id === "push-token" && segments.length === 2) {
      return await handleDevicePushToken(request, response, url, userId);
    }
    if (isV0 && resource === "lists" && segments.length <= 4) {
      return await handleLists(request, response, id, segments[2], segments[3], userId);
    }
    if (isV0 && resource === "lists" && segments.length === 5 && segments[2] === "items" && segments[4] === "vote") {
      return await handleListItemVote(request, response, id, segments[3], userId);
    }
    if (isV0 && resource === "list-joins" && !id) {
      return await handleListJoins(request, response, userId);
    }
    if (isV0 && resource === "me" && id === "referral" && segments.length === 2) {
      return await handleMyReferral(request, response, userId);
    }
    if (isV0 && resource === "workflows") return await handleWorkflows(request, response, segments.slice(1), userId);
    if (resource === "social" && id === "signals") return await handleSocialSignals(request, response, url, userId);
    if (resource === "memory") {
      return await handleMemory(request, response, segments.slice(1), url, userId);
    }
    if (resource === "agents") {
      return await handleAgents(request, response, segments.slice(1), url, userId);
    }

    return sendJson(response, { error: "Not found" }, 404);
  } catch (error) {
    if (error instanceof FriendRatingError) return sendJson(response, { error: error.message }, error.status);
    if (error instanceof SavedPlaceLimitError) return sendJson(response, error.body, error.status);
    if (error instanceof DailyAIQuotaUnavailableError) return sendJson(response, { error: error.message, code: error.code }, error.status);
    if (error instanceof DuplicateGooglePlaceError) {
      return sendJson(response, {
        error: error.message,
        code: error.code,
        existing_place: formatPlace(error.existingPlace),
      }, error.status);
    }
    if (error instanceof AnalysisProviderError) return sendJson(response,{error:"Gemini upstream request failed",status:error.upstreamStatus},502);
    if (error instanceof AnalysisControlError) return sendJson(response,{error:error.message,code:error.code},error.status);
    const status = error instanceof ApiError
      ? error.status
      : error instanceof WorkflowContractError
        ? 400
        : error instanceof WorkflowConflictError
          ? 409
          : error instanceof SyntaxError
            ? 400
            : 500;
    const message = error instanceof SyntaxError
      ? "Invalid JSON body"
      : status < 500 && error instanceof Error
        ? error.message
        : "Internal server error";
    if (status >= 500) {
      let safePath = "/";
      try {
        safePath = new URL(request.url ?? "/", "http://localhost").pathname;
      } catch {
        safePath = "/";
      }
      const pgCode =
        error && typeof error === "object" && "code" in error && typeof (error as { code?: unknown }).code === "string"
          ? (error as { code: string }).code.slice(0, 32)
          : error instanceof Error
            ? error.name.slice(0, 32)
            : undefined;
      const rawMsg = error instanceof Error ? error.message : "Unknown server error";
      const safeMessage = rawMsg
        .replace(/[\r\n\t]+/g, " ")
        .replace(/Bearer\s+\S+/gi, "Bearer [redacted]")
        .replace(/\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b/g, "[jwt]")
        .replace(/\b(?:AIza[0-9A-Za-z_-]{16,}|sk-[0-9A-Za-z_-]{12,})\b/g, "[key]")
        .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[email]")
        .trim()
        .slice(0, 160);
      console.error("[api] unhandled_500", {
        method: request.method ?? "UNKNOWN",
        path: safePath,
        ...(pgCode ? { code: pgCode } : {}),
        message: safeMessage,
      });
    }
    return sendJson(response, { error: message }, status);
  }
}).listen(Number(process.env.PORT ?? 3000), () => {
  console.log(`Savvy backend listening on ${process.env.PORT ?? 3000}`);
  shareAsyncJobRunner.startRecoveryLoop();
});

async function handlePlaceResolve(request: IncomingMessage, response: ServerResponse, userId: string): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported place resolver route" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");
  try {
    const body = normalizeChinaPlaceResolveRequest(await readJson(request, 4_096));
    const aid=requestAnalysisId(request);
    if(!aid && analysisLimits().enabled) throw new AnalysisControlError(400,"analysis_required","Start an analysis before requesting this provider");
    if(aid) await analysisUsageStore.owner(userId,aid);
    const resolve=()=>resolveChinaPlace(body, {
      usageAuthorized: process.env.AMAP_USAGE_AUTHORIZED === "true",
      internationalApiKey: process.env.AMAP_INTERNATIONAL_WEB_SERVICE_KEY,
      domesticApiKey: process.env.AMAP_WEB_SERVICE_KEY,
    });
    const result=aid ? await withAnalysisUsage(analysisUsageStore,userId,aid,resolve) : await resolve();
    return sendJson(response, result);
  } catch (error) {
    if (error instanceof ChinaPlaceResolverInputError) {
      return sendJson(response, { error: error.message }, 400);
    }
    if (error instanceof ChinaPlaceResolverConfigurationError) {
      return sendJson(response, { error: error.message }, 503);
    }
    throw error;
  }
}

const placePhotoResolveRateLimiter = createPlacePhotoResolveRateLimiter();
const placePhotoProxyRateLimiter = createPlacePhotoProxyRateLimiter();
const placeMediaProxyRateLimiter = createPlacePhotoProxyRateLimiter();
const placePhotoResolveCache = new PlacePhotoResolveCache();

async function handlePlacePhotoResolve(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");
  const body = await readJson(request, PLACE_PHOTO_RESOLVE_MAX_BODY_BYTES);
  const result = await executePlacePhotoResolve(body, {
    publicOrigin: resolvePublicApiOrigin(request.headers),
    cache: placePhotoResolveCache,
    consumeQuota: () => placePhotoResolveRateLimiter.consume(userId),
  });
  if (result.statusCode === 429) {
    response.setHeader("Retry-After", String(result.retryAfterSeconds));
  }
  return sendJson(response, result.body, result.statusCode);
}

async function handlePlacePhotoProxy(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  const result = await executePlacePhotoProxy(url, {
    consumeQuota: () => placePhotoProxyRateLimiter.consume(userId),
  });
  if (result.statusCode === 200) {
    response.writeHead(200, {
      "Content-Type": result.contentType,
      "Cache-Control": "private, max-age=3600",
      "X-Content-Type-Options": "nosniff",
      "Content-Length": String(result.bytes.byteLength),
    });
    response.end(result.bytes);
    return;
  }
  if (result.statusCode === 429) {
    response.setHeader("Retry-After", String(result.retryAfterSeconds));
  }
  response.setHeader("Cache-Control", "private, no-store");
  return sendJson(response, result.body, result.statusCode);
}

async function handlePlaceMediaProxy(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  const result = await executePlaceMediaProxy(url, {
    publicOrigin: resolvePublicApiOrigin(request.headers),
    consumeQuota: () => placeMediaProxyRateLimiter.consume(userId),
  });
  if (result.statusCode === 200) {
    response.writeHead(200, {
      "Content-Type": result.contentType,
      "Cache-Control": "public, max-age=86400, stale-while-revalidate=604800",
      "X-Content-Type-Options": "nosniff",
      "Content-Length": String(result.bytes.byteLength),
    });
    response.end(result.bytes);
    return;
  }
  if (result.statusCode === 429) {
    response.setHeader("Retry-After", String(result.retryAfterSeconds));
  }
  response.setHeader("Cache-Control", "private, no-store");
  return sendJson(response, result.body, result.statusCode);
}

async function handlePlaces(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string | undefined,
  userId: string,
  url: URL,
): Promise<void> {
  if (placeId !== undefined && !isUuid(placeId)) {
    return sendJson(response, { error: "Invalid place ID" }, 400);
  }
  if (request.method === "GET" && !placeId) {
    const rows = await fetchPlacesWithOptionalVisibility(userId);
    return sendJson(response, rows.map(formatPlace));
  }

  if (request.method === "POST" && !placeId) {
    const rawBody = await readJson(request, clipListPlacesBodyMaxBytes);
    if (Array.isArray(rawBody.places)) {
      return await saveClipListPlaces(response, userId, rawBody.places);
    }
    if (rawBody.id !== undefined && rawBody.id !== null) {
      if (typeof rawBody.id !== "string" || !isUuid(rawBody.id.trim())) {
        return sendJson(response, { error: "Invalid place ID" }, 400);
      }
      rawBody.id = rawBody.id.trim();
    }
    const providerFieldError = providerCoordinateFieldError(rawBody);
    if (providerFieldError) return sendJson(response, { error: providerFieldError }, 400);
    let friendShareCode: string | undefined;
    try {
      friendShareCode = friendShareCodeFromPlaceCreate(rawBody);
    } catch (error) {
      const message = error instanceof Error ? error.message : "Invalid friend share code";
      return sendJson(response, { error: message }, 400);
    }

    const body = sanitizePlacePostBody(rawBody, userId);
    if (friendShareCode) {
      const link = await friendShareLinkForEvent(friendShareCode);
      if (friendShareLinkIsExpired(link)) {
        return sendJson(response, { error: "Shared place link expired" }, 410);
      }
      if (isSelfFriendShareRecipient(link.user_id, userId)) {
        return sendJson(response, { error: "Sender cannot save their own friend share receipt" }, 409);
      }
      if (!recipientPlaceMatchesSharedPayload(body, link.payload)) {
        return sendJson(response, { error: "Place does not match the shared place" }, 409);
      }

      const client = await pool.connect();
      try {
        await client.query("begin");
        await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
        const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
        const existing = await client.query(
          "select * from places where user_id = $1",
          [userId],
        );
        const matched = existingPlaceMatchingClipIdentity(existing.rows, body);
        let created: unknown;
        let canonicalPlace: JsonBody | undefined;
        if (matched) {
          await client.query(
            `insert into friend_share_events (
               shared_place_link_id,
               sender_user_id,
               recipient_user_id,
               recipient_place_id,
               event_type,
               surface
             )
             values ($1, $2, $3, $4, $5, 'server')
             on conflict do nothing`,
            [link.id, link.user_id, userId, matched.id, "friend_share_duplicate_blocked"],
          );
        } else {
          const receiptBody: JsonBody = {
            ...body,
            origin_shared_place_link_id: link.id,
          };
          const insert = buildInsert(
            "places",
            receiptBody,
            [...placeFields, "user_id", "origin_shared_place_link_id"],
          );
          const { rows } = await client.query(
            `${insert.sql}
             ${friendSharePlaceOriginConflictClause}
             returning *, (xmax = 0) as friend_share_receipt_created`,
            insert.values,
          );
          const result = asObject(rows[0]);
          const { friend_share_receipt_created: nextCreated, ...nextPlace } = result;
          created = nextCreated;
          canonicalPlace = nextPlace;
          const terminalEvent = nextCreated === true
            ? "friend_share_saved"
            : "friend_share_duplicate_blocked";
          await client.query(
            `insert into friend_share_events (
               shared_place_link_id,
               sender_user_id,
               recipient_user_id,
               recipient_place_id,
               event_type,
               surface
             )
             values ($1, $2, $3, $4, $5, 'server')
             on conflict do nothing`,
            [link.id, link.user_id, userId, nextPlace.id, terminalEvent],
          );
        }
        await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
        await client.query("commit");
        if (matched) {
          return sendJson(response, {
            place: formatPlace(asObject(matched)),
            outcome: "already_saved",
          }, 201);
        }
        if (!canonicalPlace) {
          throw new Error("Friend share insert returned no place");
        }
        if (created === true) {
          await publicSourceIntake?.afterSave(canonicalPlace);
          if (typeof canonicalPlace.city === "string") {
            cityDemandCollector.recordOrganicSave(canonicalPlace.city);
          }
        }
        return sendJson(response, {
          place: formatPlace(canonicalPlace),
          outcome: created === true ? "saved" : "already_saved",
        }, 201);
      } catch (error) {
        await client.query("rollback");
        throw error;
      } finally {
        client.release();
      }
    }

    const insert = buildInsert("places", body, [...placeFields, "user_id"]);
    const client = await pool.connect();
    try {
      await client.query("begin");
      await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
      const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
      const dedup = await resolveExistingUserGooglePlace(client, userId, body);
      if (dedup.kind === "id_conflict") {
        await client.query("rollback");
        return sendJson(response, { error: "Place id conflict" }, 409);
      }
      if (dedup.kind === "duplicate_google_place_id") {
        await client.query("rollback");
        return sendJson(response, {
          error: "Place already saved",
          code: "duplicate_google_place_id",
          existing_place: formatPlace(dedup.row),
        }, 409);
      }
      const { rows } = dedup.kind === "existing_same_id"
        ? { rows: [dedup.row] }
        : await client.query(
            `${insert.sql}
             on conflict (id) do update
             set id = excluded.id
             where places.user_id = excluded.user_id
             returning *`,
            insert.values,
          );
      if (!rows[0]) {
        await client.query("rollback");
        return sendJson(response, { error: "Place id conflict" }, 409);
      }
      // PostgreSQL may coerce accepted JSON fields (for example string float8
      // coordinates). Gate actual stored rows, not a raw-request approximation.
      await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
      await client.query("commit");
      if (dedup.kind !== "existing_same_id") {
        await publicSourceIntake?.afterSave(asObject(rows[0]));
        const savedRow = asObject(rows[0]);
        if (typeof savedRow.city === "string") {
          cityDemandCollector.recordOrganicSave(savedRow.city);
        }
      }
      return sendJson(response, formatPlace(rows[0]), 201);
    } catch (error) {
      await client.query("rollback");
      throw error;
    } finally {
      client.release();
    }
  }

  if (request.method === "PATCH" && placeId) {
    const rawBody = await readJson(request);
    const providerFieldError = providerCoordinateFieldError(rawBody);
    if (providerFieldError) return sendJson(response, { error: providerFieldError }, 400);
    const createdAt = rawBody.created_at;
    if (createdAt !== undefined && (typeof createdAt !== "string" || !Number.isFinite(Date.parse(createdAt)))) {
      return sendJson(response, { error: "created_at must be a valid timestamp" }, 400);
    }
    const { persist: body, silentPhotoNoop } = sanitizePlacePatchBody(rawBody);
    let update: { sql: string; values: unknown[]; googlePlaceId?: unknown } | undefined = buildUpdate("places", body, placeFields);
    if (typeof createdAt === "string") {
      const separator = update ? "," : "";
      update ??= { sql: "update places set", values: [] };
      update.values.push(new Date(createdAt).toISOString());
      // Source merges retain the earliest collection time, even with concurrent
      // updates; an incoming timestamp can never move the owned Stamp later.
      update.sql += `${separator} created_at = least(created_at, $${update.values.length}::timestamptz)`;
    }
    if (!update) {
      if (silentPhotoNoop) {
        const { rows } = await pool.query(
          "select * from places where id = $1 and user_id = $2 limit 1",
          [placeId, userId],
        );
        if (!rows[0]) return sendJson(response, { error: "Place not found" }, 404);
        return sendJson(response, formatPlace(asObject(rows[0])));
      }
      return sendJson(response, { error: "No writable fields" }, 400);
    }

    if (typeof body.google_place_id === "string" && body.google_place_id.trim()) {
      update.googlePlaceId = body.google_place_id;
    }
    const updated = await updateSavedPlaceWithinLimit(pool, userId, placeId, update);
    if (!updated) return sendJson(response, { error: "Place not found" }, 404);
    return sendJson(response, formatPlace(updated));
  }

  if (request.method === "DELETE" && placeId) {
    const scope = savedPlaceDeleteScope(url.searchParams.getAll("scope"));
    if (!scope) return sendJson(response, { error: "Unsupported place delete scope" }, 400);
    await deleteSavedPlace(pool, userId, placeId, scope);
    return sendJson(response, null, 204);
  }

  return sendJson(response, { error: "Unsupported places route" }, 405);
}

async function saveClipListPlaces(
  response: ServerResponse,
  userId: string,
  items: unknown,
  extraFields?: Record<string, unknown>,
  options?: { parkOverCap?: boolean; listId?: string; captureTitle?: string },
): Promise<void> {
  if (!Array.isArray(items) || items.length === 0) {
    return sendJson(response, { error: "places required" }, 400);
  }
  if (items.length > listMaxItems) {
    return sendJson(response, { error: "Too many places" }, 400);
  }

  // Validate the complete batch before opening a transaction or inserting any row.
  for (const item of items) {
    if (!item || typeof item !== "object" || Array.isArray(item)) {
      return sendJson(response, { error: "Invalid place in batch" }, 400);
    }
    const providerFieldError = providerCoordinateFieldError(item as JsonBody);
    if (providerFieldError) return sendJson(response, { error: providerFieldError }, 400);
  }

  const client = await pool.connect();
  try {
    await client.query("begin");
    await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
    await client.query("select pg_advisory_xact_lock(hashtext($1))", [`clip-list-save:${userId}`]);
    const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
    const effectiveFreeLimit = savedPlaceCountBefore === undefined
      ? undefined
      : await effectiveFreeSavedPlaceLimitForTransaction(client, userId);
    const existing = await client.query(
      "select id, name, latitude, longitude, google_place_id, provider_place_id from places where user_id = $1",
      [userId],
    );
    const existingIdentities = existing.rows.flatMap((row) => clipListPlaceIdentities(row));
    const plan = planClipListSave({
      items,
      existingIdentities,
      existingPlaces: existing.rows,
      savedPlaceCount: savedPlaceCountBefore,
      limit: effectiveFreeLimit,
    });

    const inserted: Record<string, unknown>[] = [];
    for (const item of plan.toInsert) {
      const body = withOwner(item, userId);
      if (typeof body.id !== "string" || !isUuid(body.id.trim())) body.id = randomUUID();
      else body.id = body.id.trim();
      const insert = buildInsert("places", body, [...placeFields, "user_id"]);
      const { rows } = await client.query(
        `${insert.sql}
         on conflict (id) do update
         set id = excluded.id
         where places.user_id = excluded.user_id
         returning *`,
        insert.values,
      );
      if (!rows[0]) {
        throw new Error("Place id conflict");
      }
      inserted.push(rows[0]);
    }

    let parked: ParkedReviewCandidateSummary[] = [];
    if (options?.parkOverCap && plan.overCapItems.length > 0) {
      parked = await parkOverCapPlacesInReviewInbox(client, userId, plan.overCapItems, {
        listId: options.listId,
        captureTitle: options.captureTitle,
      });
    }

    await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
    await client.query("commit");
    await publicSourceIntake?.afterSave(...inserted);
    return sendJson(response, {
      ...(extraFields ?? {}),
      ...clipListSaveResponse(plan, inserted),
      ...(options?.parkOverCap
        ? {
            parked_to_review: parked.length,
            parked,
          }
        : {}),
    }, 201);
  } catch (error) {
    await client.query("rollback");
    throw error;
  } finally {
    client.release();
  }
}

function providerCoordinateFieldError(body: JsonBody): string | undefined {
  const city = body.city;
  if (city !== undefined && city !== null && (typeof city !== "string" || city.length > 120)) {
    return "Invalid city";
  }
  const coordinateSystem = body.coordinate_system;
  const provider = body.location_provider;
  const providerPlaceId = body.provider_place_id;
  const providerMapURL = body.provider_map_url;

  if (coordinateSystem !== undefined && !["WGS84", "GCJ-02", "BD-09"].includes(String(coordinateSystem))) {
    return "Unsupported coordinate_system";
  }
  if (provider !== undefined && !["apple_maps", "google_places", "amap", "baidu"].includes(String(provider))) {
    return "Unsupported location_provider";
  }
  if (providerPlaceId !== undefined && (typeof providerPlaceId !== "string" || providerPlaceId.length > 255)) {
    return "Invalid provider_place_id";
  }
  if (providerMapURL !== undefined) {
    if (typeof providerMapURL !== "string" || providerMapURL.length > 1_000) return "Invalid provider_map_url";
    try {
      const url = new URL(providerMapURL);
      if (url.protocol !== "https:" || url.hostname !== "uri.amap.com") return "Invalid provider_map_url";
    } catch {
      return "Invalid provider_map_url";
    }
  }
  if (coordinateSystem === "GCJ-02" && (provider !== "amap" || !providerPlaceId || !providerMapURL)) {
    return "GCJ-02 places require an Amap provider reference";
  }
  return undefined;
}

async function handlePlaceRelatedSources(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string,
  userId: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Vary", "Authorization, X-Savvy-Related-Sources-Threads-Com");

  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported related-sources route" }, 405);
  }
  if (!hasAccountBearerAuthorization(request.headers.authorization)) {
    return sendJson(response, { error: "Bearer account required" }, 401);
  }

  const body = await readJson(request, 2_048);

  try {
    const requestBody = normalizeRelatedPlaceSourcesRequest(body);
    const result = await executeRelatedPlaceSourcesEndpoint(
      placeId,
      userId,
      requestBody,
      {
        loadOwnedPlace: async (ownedPlaceId, ownerId) => {
          const place = await ownedPlaceForAnalysis(ownedPlaceId, ownerId);
          return {
            id: String(place.id),
            googlePlaceId: stringValue(place.google_place_id),
            name: stringValue(place.name),
            category: stringValue(place.category),
            sourceUrl: stringValue(place.source_url),
          };
        },
        verifyPublicVenue: verifyRelatedSourcesPublicVenue,
        loadStoredPack: (ownedPlaceId, ownerId) => relatedPlaceSourcesStore.load(ownedPlaceId, ownerId),
        storePack: (ownedPlaceId, ownerId, stored) => relatedPlaceSourcesStore.save(
          ownedPlaceId,
          ownerId,
          stored,
        ),
        consumeDiscoveryQuota: () => relatedPlaceSourcesRateLimiter.consume(userId),
        preferCurrentThreadsDomain: request.headers["x-savvy-related-sources-threads-com"] === "1",
      },
    );
    if (result.retryAfterSeconds !== undefined) {
      response.setHeader("Retry-After", String(result.retryAfterSeconds));
    }
    return sendJson(response, result.body, result.statusCode);
  } catch (error) {
    if (error instanceof RelatedPlaceSourcesInputError) {
      return sendJson(response, { error: error.message }, 400);
    }
    throw error;
  }
}

async function fetchPlacesWithOptionalVisibility(userId: string): Promise<JsonBody[]> {
  try {
    const { rows } = await pool.query(
      `select p.*, pv.visibility
       from places p
       left join place_visibility pv on pv.place_id = p.id
       where p.user_id = $1
       order by p.created_at desc`,
      [userId],
    );
    return rows;
  } catch (error) {
    if (!isMissingRelationError(error)) throw error;

    console.warn("place_visibility table is missing; returning places with private visibility fallback.");
    const { rows } = await pool.query(
      `select p.*, 'private' as visibility
       from places p
       where p.user_id = $1
       order by p.created_at desc`,
      [userId],
    );
    return rows;
  }
}

async function handleOwnedPlaceConsensus(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string,
  url: URL,
  userId: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Vary", "Authorization");

  if (request.method !== "GET") {
    return sendJson(response, { error: "Unsupported place consensus route" }, 405);
  }
  if (!hasAccountBearerAuthorization(request.headers.authorization)) {
    return sendJson(response, { error: "Bearer account required" }, 401);
  }

  try {
    const owned = await ownedPlaceForAnalysis(placeId, userId);
    const provider = stringValue(owned.location_provider);
    const providerPlaceId = stringValue(owned.provider_place_id);
    const matched = await canonicalSocialPlacesStore.matchPlace({
      savvyPlaceId: stringValue(owned.savvy_place_id),
      googlePlaceId: stringValue(owned.google_place_id),
      amapId: provider === "amap" ? providerPlaceId : undefined,
      appleMuid: provider === "apple_maps" ? providerPlaceId : undefined,
      name: stringValue(owned.name),
      address: stringValue(owned.address),
      creator: url.searchParams.get("creator") ?? undefined,
    });
    if (!matched) {
      return sendJson(response, {
        schema_version: CANONICAL_SCHEMA_VERSION,
        matched: false,
        place_id: String(owned.id),
        policy: PUBLIC_PACK_POLICY,
        canonical_place: null,
        unbiased_consensus: null,
        inbound_china_kit: null,
        social_links: [],
      });
    }
    return sendJson(response, {
      schema_version: matched.schema_version,
      pack_version: matched.pack_version,
      source: matched.source,
      matched: true,
      place_id: String(owned.id),
      policy: matched.policy,
      savvy_place_id: matched.place.savvy_place_id,
      canonical_place: matched.place,
      unbiased_consensus: matched.place.unbiased_consensus,
      inbound_china_kit: matched.place.inbound_china_kit,
      social_links: matched.place.social_links,
    });
  } catch (error) {
    if (error instanceof CanonicalSocialPlacesInputError) {
      return sendJson(response, { error: error.message }, 400);
    }
    if (error instanceof CanonicalSocialPlacesUnavailableError) {
      return sendJson(response, { error: "canonical_places_unavailable" }, 503);
    }
    throw error;
  }
}

async function handlePublicV0(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
  url: URL,
): Promise<void> {
  const [resource, id] = segments;

  if (
    resource === "places" &&
    request.method === "POST" &&
    segments.length === 4 &&
    segments[2] === "reviews" &&
    segments[3] === "refresh"
  ) {
    response.setHeader("Cache-Control", "no-store");
    let placeId = "";
    try {
      placeId = decodeURIComponent(segments[1] ?? "");
    } catch {
      return sendJson(response, { error: "Invalid savvy_place_id format" }, 400);
    }
    if (!isValidSavvyPlaceId(placeId)) {
      return sendJson(response, { error: "Invalid savvy_place_id format" }, 400);
    }
    const forwarded = String(request.headers["x-forwarded-for"] ?? "").split(",")[0]?.trim();
    const clientIp = forwarded || request.socket.remoteAddress || "unknown";
    if (!onDemandReviewRefresher.allowIp(clientIp)) {
      return sendJson(
        response,
        { error: "Too many review refresh requests; please retry shortly" },
        429,
      );
    }
    const refreshed = await onDemandReviewRefresher.refreshPlaceReviews(placeId);
    if (!refreshed) {
      return sendJson(response, { error: "Canonical place not found" }, 404);
    }
    return sendJson(response, refreshed, 200);
  }

  if (resource === "places" || resource === "creators") {
    response.setHeader("Cache-Control", "public, max-age=60, stale-while-revalidate=300");
    const result = await evaluatePublicCanonicalPlacesRequest({
      method: request.method,
      segments,
      url,
      store: canonicalSocialPlacesStore,
    });
    if (resource === "places" && result.statusCode === 200) {
      const sp = url.searchParams;
      const isGeneralDiscoveryList =
        segments.length === 1 &&
        !sp.get("creator") &&
        !sp.get("q") &&
        !sp.get("google_place_id") &&
        !sp.get("amap_id") &&
        !sp.get("apple_muid") &&
        Number(sp.get("offset") ?? "0") === 0 &&
        Array.isArray(result.body.places);
      if (isGeneralDiscoveryList) {
        const rawBbox = sp.get("bbox");
        let parsedBbox: BoundingBox | undefined;
        if (rawBbox) {
          try {
            parsedBbox = parseBboxString(rawBbox);
          } catch {
            parsedBbox = undefined;
          }
        }
        const rawLimit = Number(sp.get("limit") ?? "50");
        const effectiveLimit = Number.isFinite(rawLimit) && rawLimit > 0 ? Math.min(500, Math.floor(rawLimit)) : 50;
        let organicRows: Awaited<ReturnType<typeof organicCrowdTrendingStore.listTrendingForQuery>> = [];
        try {
          organicRows = await organicCrowdTrendingStore.listTrendingForQuery({
            city: sp.get("city") ?? undefined,
            jurisdiction: (sp.get("jurisdiction") ?? undefined) as RegionJurisdiction | undefined,
            category: (sp.get("category") ?? undefined) as CanonicalPlaceCategory | undefined,
            bbox: parsedBbox,
            limit: Math.min(50, effectiveLimit),
          });
        } catch {
          // Optional organic enrichment must never break canonical file-backed fallback on DB outage.
          organicRows = [];
        }
        if (organicRows.length > 0) {
          const merged = mergeOrganicTrendingIntoCanonicalList({
            places: result.body.places as CanonicalPlaceWithSocialLinks[],
            organicRows,
            limit: effectiveLimit,
          });
          result.body.places = merged.places;
          if (typeof result.body.total === "number") {
            result.body.total += merged.addedCount;
          }
        }
      }

      const requestedCity = sp.get("city");
      if (requestedCity) {
        cityDemandCollector.recordViewportHit(requestedCity);
      } else if (Array.isArray(result.body.places)) {
        const seenViewportCities = new Set<string>();
        for (const item of result.body.places) {
          if (seenViewportCities.size >= 2) break;
          const rawCity =
            item && typeof item === "object" && typeof (item as { city?: unknown }).city === "string"
              ? (item as { city: string }).city
              : null;
          if (rawCity && !seenViewportCities.has(rawCity)) {
            seenViewportCities.add(rawCity);
            cityDemandCollector.recordViewportHit(rawCity);
          }
        }
      }
    }
    return sendJson(response, result.body, result.statusCode);
  }
  if (resource === "starter-pack" && !id) {
    response.setHeader("Cache-Control", "public, max-age=300, stale-while-revalidate=3600");
    const result = await evaluatePublicStarterPackRequest({
      method: request.method,
      url,
      service: starterPackService,
    });
    return sendJson(response, result.body, result.statusCode);
  }
  if (resource === "cards" && id) {
    return await handlePublicPlaceCard(request, response, id);
  }
  if (resource === "claim-usage-receipts") {
    return await handlePublicClaimUsageReceipts(request, response);
  }

  return sendJson(response, { error: "Unsupported public v0 route" }, 404);
}

async function handlePublicPlaceCard(
  request: IncomingMessage,
  response: ServerResponse,
  cardId: string,
): Promise<void> {
  if (request.method !== "GET") return sendJson(response, { error: "Unsupported public card route" }, 405);

  const { rows } = await pool.query(
    `select
       p.*,
       pv.visibility as public_visibility,
       owner.handle as owner_handle
     from places p
     join place_visibility pv on pv.place_id = p.id
     join profiles owner on owner.id = p.user_id
     where p.id = $1
       and pv.visibility in ('public_link', 'public_guide')
     limit 1`,
    [cardId],
  );
  if (!rows[0]) return sendJson(response, { error: "Public card not found" }, 404);

  const { rows: claims } = await pool.query(
    `select
       pc.*,
       coalesce(receipts.usage_count, 0)::int as usage_count,
       coalesce(receipts.accepted_count, 0)::int as accepted_count
     from place_claims pc
     left join (
       select
         claim_id,
         count(*)::int as usage_count,
         count(*) filter (where outcome = 'accepted')::int as accepted_count
       from claim_usage_receipts
       group by claim_id
     ) receipts on receipts.claim_id = pc.id
     where pc.place_id = $1
       and pc.visibility in ('public', 'link_shared')
       and (pc.expires_or_stale_after is null or pc.expires_or_stale_after >= now())
     order by pc.created_at desc`,
    [cardId],
  );

  return sendJson(response, buildPublicPlaceCard(formatDates(rows[0]), claims.map((claim) => formatDates(claim))));
}

async function handlePublicClaimUsageReceipts(
  request: IncomingMessage,
  response: ServerResponse,
): Promise<void> {
  if (request.method !== "POST") return sendJson(response, { error: "Unsupported usage receipt route" }, 405);

  let body: JsonBody;
  try {
    body = normalizeUsageReceiptCreate(await readJson(request));
  } catch (error) {
    const message = error instanceof Error ? error.message : "Invalid usage receipt";
    return sendJson(response, { error: message }, 400);
  }

  const claim = await publicClaimForReceipt(String(body.claim_id));
  body.place_id = claim.place_id;
  const insert = buildInsert("claim_usage_receipts", body, claimUsageReceiptFields);
  const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
  return sendJson(response, formatDates(rows[0]), 201);
}

async function handleAuthenticatedClaimUsageReceipts(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") return sendJson(response, { error: "Unsupported usage receipt route" }, 405);

  let body: JsonBody;
  try {
    body = normalizeUsageReceiptCreate(await readJson(request));
  } catch (error) {
    const message = error instanceof Error ? error.message : "Invalid usage receipt";
    return sendJson(response, { error: message }, 400);
  }

  const claim = await ownedClaimForReceipt(String(body.claim_id), userId);
  body.place_id = claim.place_id;
  body.consumer_user_id = userId;
  const insert = buildInsert("claim_usage_receipts", body, claimUsageReceiptFields);
  const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
  return sendJson(response, formatDates(rows[0]), 201);
}

async function handlePlaceVerifiedClaims(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string,
  claimId: string | undefined,
  url: URL,
  userId: string,
): Promise<void> {
  await ensureOwnedPlaceReference(placeId, userId);

  if (request.method === "GET" && !claimId) {
    const includePrivateEvidence = url.searchParams.get("includePrivateEvidence") === "true" ||
      url.searchParams.get("include_private_evidence") === "true";
    const claims = await placeClaimsForPlace(placeId, userId, {
      proofLevelMin: url.searchParams.get("proofLevelMin") ?? url.searchParams.get("proof_level_min"),
      claimType: url.searchParams.get("claimType") ?? url.searchParams.get("claim_type"),
      visibility: url.searchParams.get("visibility"),
      relationship: url.searchParams.get("relationship"),
      freshness: url.searchParams.get("freshness"),
    });

    return sendJson(response, {
      place_id: placeId,
      claims: claims.map((claim) => formatPlaceClaim(formatDates(claim), includePrivateEvidence)),
    });
  }

  if (request.method === "POST" && !claimId) {
    let body: JsonBody;
    try {
      body = normalizePlaceClaimCreate(await readJson(request), placeId, userId);
    } catch (error) {
      const message = error instanceof Error ? error.message : "Invalid claim";
      return sendJson(response, { error: message }, 400);
    }

    const insert = buildInsert("place_claims", body, [...placeClaimFields, "user_id"]);
    if (body.claim_type !== experienceReviewClaimType) {
      const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
      return sendJson(response, formatPlaceClaim(formatDates(rows[0]), true), 201);
    }

    const { rows } = await pool.query(
      `${insert.sql}
       on conflict (user_id, place_id, idempotency_key)
       where claim_type = 'experience_review' and idempotency_key is not null
       do nothing
       returning *`,
      insert.values,
    );
    if (rows[0]) return sendJson(response, formatPlaceClaim(formatDates(rows[0]), true), 201);

    const { rows: replayRows } = await pool.query(
      `select * from place_claims
       where user_id = $1 and place_id = $2 and claim_type = 'experience_review' and idempotency_key = $3
       limit 1`,
      [userId, placeId, String(body.idempotency_key)],
    );
    if (!replayRows[0]) throw new Error("Experience review idempotency replay was not found");
    return sendJson(response, formatPlaceClaim(formatDates(replayRows[0]), true), 200);
  }

  if (request.method === "PATCH" && claimId) {
    const scope = experienceReviewMutationScope(placeId, claimId, userId);
    const { rows: existingRows } = await pool.query(
      `select * from place_claims where ${scope.clause} limit 1`,
      scope.values,
    );
    if (!existingRows[0]) return sendJson(response, { error: "Experience review not found" }, 404);

    let patch: JsonBody;
    try {
      patch = normalizeExperienceReviewPatch(await readJson(request), asObject(existingRows[0]));
    } catch (error) {
      const message = error instanceof Error ? error.message : "Invalid experience review";
      return sendJson(response, { error: message }, 400);
    }
    const update = buildUpdate("place_claims", patch, experienceReviewPatchFields);
    if (!update) return sendJson(response, { error: "No writable experience fields" }, 400);
    const updateScope = experienceReviewMutationScope(placeId, claimId, userId, update.values.length);
    const { rows } = await pool.query(
      `${update.sql}, updated_at = now() where ${updateScope.clause} returning *`,
      [...update.values, ...updateScope.values],
    );
    if (!rows[0]) return sendJson(response, { error: "Experience review not found" }, 404);
    return sendJson(response, formatPlaceClaim(formatDates(rows[0]), true));
  }

  if (request.method === "DELETE" && claimId) {
    const scope = experienceReviewMutationScope(placeId, claimId, userId);
    const { rows } = await pool.query(
      `delete from place_claims where ${scope.clause} returning id`,
      scope.values,
    );
    if (!rows[0]) return sendJson(response, { error: "Experience review not found" }, 404);
    return sendJson(response, null, 204);
  }

  return sendJson(response, { error: "Unsupported verified claims route" }, 405);
}

async function handlePlaceMaatAnalysis(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") return sendJson(response, { error: "Unsupported maat analysis route" }, 405);

  const place = await ownedPlaceForAnalysis(placeId, userId);
  const claims = await placeClaimsForPlace(placeId, userId);
  const includePrivateEvidence = url.searchParams.get("includePrivateEvidence") === "true" ||
    url.searchParams.get("include_private_evidence") === "true";
  const includePublicWeb = url.searchParams.get("includePublicWeb") === "true" ||
    url.searchParams.get("include_public_web") === "true";
  const maxCitedClaims = Number(url.searchParams.get("maxCitedClaims") ?? url.searchParams.get("max_cited_claims") ?? 3);
  const formattedClaims = claims.map((claim) => formatDates(claim));
  const analysis = buildMaatPlaceAnalysis(place, formattedClaims, {
    includePrivateEvidence,
    maxCitedClaims,
  });
  const enrichedAnalysis = includePublicWeb
    ? await enrichMaatPlaceAnalysisWithPublicWeb({
      place,
      claims: formattedClaims,
      analysis,
      includePrivateEvidence,
    })
    : analysis;
  return sendJson(response, enrichedAnalysis);
}

async function handlePlaceTrustSummary(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") return sendJson(response, { error: "Unsupported trust summary route" }, 405);

  await ensureOwnedPlaceReference(placeId, userId);
  const claims = await placeClaimsForPlace(placeId, userId);
  return sendJson(response, buildTrustSummary(placeId, claims.map((claim) => formatDates(claim))));
}

async function handleRecommendByClaims(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") return sendJson(response, { error: "Unsupported recommend-by-claims route" }, 405);

  const recommendationRequest = normalizeRecommendationRequest(await readJson(request));
  const proofLevels = proofLevelsAtLeast(recommendationRequest.proofLevelMin ?? "user_confirmed_place");
  const { rows } = await pool.query(
    `select
       pc.*,
       p.name as place_name,
       p.address as place_address,
       p.category as place_category,
       p.status as place_status,
       p.rating as place_rating,
       p.google_rating as place_google_rating,
       p.price_range as place_price_range,
       coalesce(receipts.usage_count, 0)::int as usage_count,
       coalesce(receipts.accepted_count, 0)::int as accepted_count
     from place_claims pc
     join places p on p.id = pc.place_id
     left join (
       select
         claim_id,
         count(*)::int as usage_count,
         count(*) filter (where outcome = 'accepted')::int as accepted_count
       from claim_usage_receipts
       group by claim_id
     ) receipts on receipts.claim_id = pc.id
     where pc.user_id = $1
       and p.user_id = $1
       and pc.proof_level = any($2::text[])
     order by pc.created_at desc
     limit 200`,
    [userId, proofLevels],
  );

  const recommendationOutput = recommendPlacesByClaims(rows.map((row) => formatDates(row)), recommendationRequest);
  const receiptDraft = buildRecommendationAnalysisReceiptDraft({
    userId,
    request: recommendationRequest as JsonBody,
    output: recommendationOutput,
  });
  const receiptInsert = buildInsert(
    "recommendation_analysis_receipts",
    receiptDraft,
    recommendationAnalysisReceiptFields,
  );
  const { rows: receiptRows } = await pool.query(`${receiptInsert.sql} returning *`, receiptInsert.values);

  return sendJson(response, {
    ...recommendationOutput,
    agent_shack_receipt_envelope: envelopeForRecommendationAnalysisReceipt(formatDates(receiptRows[0])),
  });
}

async function handleRecommendationAnalysisReceipts(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported recommendation analysis receipt route" }, 405);
  }

  const body = await readJson(request, recommendationAnalysisReceiptPayloadMaxBytes);
  let payload;
  try {
    payload = normalizeRecommendationAnalysisReceiptPayload(body);
  } catch (error) {
    if (error instanceof RecommendationAnalysisReceiptPayloadError) {
      const status = error.message.includes("too large") ? 413 : 400;
      return sendJson(response, { error: error.message }, status);
    }
    throw error;
  }
  const receiptDraft = buildRecommendationAnalysisReceiptDraft({
    userId,
    agentId: payload.agentId,
    request: payload.request,
    output: payload.output,
  });
  const receiptInsert = buildInsert(
    "recommendation_analysis_receipts",
    receiptDraft,
    recommendationAnalysisReceiptFields,
  );
  const { rows } = await pool.query(`${receiptInsert.sql} returning *`, receiptInsert.values);
  const row = formatDates(rows[0]);

  return sendJson(response, {
    id: row.id,
    envelope: envelopeForRecommendationAnalysisReceipt(row),
    full_payload_json: JSON.stringify(row.private_payload),
  }, 201);
}

async function handleR8AgentPilotMetrics(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  if (request.method !== "GET") {
    return sendJson(response, { error: "Unsupported R8 pilot metrics route" }, 405);
  }

  const configuredToken = process.env.SAVE_INTERNAL_AGENT_TOKEN?.trim();
  const authorization = authorizeR8AgentMetrics(configuredToken, request.headers.authorization);
  if (authorization === "unavailable") {
    return sendJson(response, { error: "Internal agent metrics are not configured" }, 503);
  }
  if (authorization === "unauthorized") {
    return sendJson(response, { error: "Unauthorized" }, 401);
  }

  let query;
  try {
    query = normalizeR8AgentMetricsQuery(url.searchParams);
  } catch (error) {
    if (error instanceof R8AgentMetricsQueryError) {
      return sendJson(response, { error: error.message }, 400);
    }
    throw error;
  }

  const generatedAt = new Date();
  const since = new Date(generatedAt.getTime() - query.days * 24 * 60 * 60 * 1000);
  const { rows } = await pool.query<R8AgentMetricsRow>(r8AgentMetricsSql, [
    since,
    generatedAt,
    r8AgentMetricsFailureLabels,
  ]);
  const metrics = aggregateR8PilotMetrics({
    rows,
    token: configuredToken as string,
    days: query.days,
    limit: query.limit,
    generatedAt: generatedAt.toISOString(),
  });
  console.info(
    `[r8-pilot-metrics] access days=${query.days} limit=${query.limit} cohort_users=${metrics.cohort.users_total} returned_users=${metrics.cohort.users_returned} starts_at=${metrics.window.starts_at} generated_at=${metrics.window.generated_at}`,
  );
  return sendJson(response, metrics);
}

async function handleInternalFriendShareEvents(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  if (request.method !== "GET") {
    return sendJson(response, { error: "Unsupported friend share event metrics route" }, 405);
  }

  const configuredToken = process.env.SAVE_INTERNAL_AGENT_TOKEN?.trim();
  const authorization = authorizeR8AgentMetrics(configuredToken, request.headers.authorization);
  if (authorization === "unavailable") {
    return sendJson(response, { error: "Internal agent metrics are not configured" }, 503);
  }
  if (authorization === "unauthorized") {
    return sendJson(response, { error: "Unauthorized" }, 401);
  }

  let query;
  try {
    query = normalizeR8AgentMetricsQuery(url.searchParams);
  } catch (error) {
    if (error instanceof R8AgentMetricsQueryError) {
      return sendJson(response, { error: error.message }, 400);
    }
    throw error;
  }

  const code = url.searchParams.get("code")?.trim();
  if (code && !/^[A-Za-z0-9_-]{6,32}$/.test(code)) {
    return sendJson(response, { error: "code is invalid" }, 400);
  }

  const generatedAt = new Date();
  const since = new Date(generatedAt.getTime() - query.days * 24 * 60 * 60 * 1000);
  const filters = [
    "event.created_at >= $1",
    "event.created_at <= $2",
    friendShareVerifiedCohortPredicate,
  ];
  const values: QueryValue[] = [since, generatedAt];
  if (code) {
    values.push(code);
    filters.push(`link.code = $${values.length}`);
  }
  values.push(query.limit);
  const limitPlaceholder = `$${values.length}`;
  const exclusiveOpenFailure = friendShareExclusiveOpenFailurePredicate(
    "event",
    "terminal_event",
    { startsAt: "$1", endsAt: "$2" },
  );

  const { rows: shareRows } = await pool.query<FriendShareShareMetricsRow>(
    `select
       link.id as link_id,
       event.sender_user_id,
       count(*)::int as events_total,
       (count(*) filter (where event.event_type = 'friend_share_receipt_opened'))::int as receipt_opened,
       (count(*) filter (where event.event_type = 'friend_share_save_tapped'))::int as save_tapped,
       (count(*) filter (where event.event_type = 'friend_share_saved'))::int as saved,
       (count(*) filter (where event.event_type = 'friend_share_duplicate_blocked'))::int as duplicate_blocked,
       (count(*) filter (where ${exclusiveOpenFailure}))::int as open_failed,
       (count(distinct event.recipient_user_id))::int as identified_recipient_sessions,
       (count(distinct event.recipient_user_id) filter (
         where left(event.recipient_user_id, 6) <> 'guest_'
       ))::int as account_recipient_users,
       (count(distinct event.recipient_user_id) filter (
         where left(event.recipient_user_id, 6) = 'guest_'
       ))::int as guest_recipient_sessions,
       (count(distinct event.recipient_user_id) filter (
         where event.event_type in ('friend_share_saved', 'friend_share_duplicate_blocked')
           and left(event.recipient_user_id, 6) <> 'guest_'
       ))::int as account_recipient_users_succeeded,
       (count(distinct event.recipient_user_id) filter (
         where event.event_type in ('friend_share_saved', 'friend_share_duplicate_blocked')
           and left(event.recipient_user_id, 6) = 'guest_'
       ))::int as guest_recipient_sessions_succeeded,
       (count(distinct event.recipient_user_id) filter (
         where ${exclusiveOpenFailure}
           and left(event.recipient_user_id, 6) <> 'guest_'
       ))::int as account_recipient_users_open_failed,
       (count(distinct event.recipient_user_id) filter (
         where ${exclusiveOpenFailure}
           and left(event.recipient_user_id, 6) = 'guest_'
       ))::int as guest_recipient_sessions_open_failed,
       (count(*) filter (where event.recipient_user_id is null))::int as anonymous_events,
       max(event.created_at) as last_activity_at
     from friend_share_events event
     join shared_place_links link on link.id = event.shared_place_link_id
     where ${filters.join(" and ")}
     group by link.id, event.sender_user_id
     order by last_activity_at desc, link.id
     limit ${limitPlaceholder}`,
    values,
  );

  const recipientValues = values.slice(0, -1);
  recipientValues.push(query.limit);
  const recipientLimitPlaceholder = `$${recipientValues.length}`;
  const { rows: recipientRows } = await pool.query<FriendShareRecipientMetricsRow>(
    `select
       link.id as link_id,
       event.recipient_user_id,
       (count(*) filter (where event.event_type = 'friend_share_receipt_opened'))::int as receipt_opened,
       (count(*) filter (where event.event_type = 'friend_share_save_tapped'))::int as save_tapped,
       (count(*) filter (where event.event_type = 'friend_share_saved'))::int as saved,
       (count(*) filter (where event.event_type = 'friend_share_duplicate_blocked'))::int as duplicate_blocked,
       (count(*) filter (where ${exclusiveOpenFailure}))::int as open_failed,
       max(event.created_at) as last_activity_at
     from friend_share_events event
     join shared_place_links link on link.id = event.shared_place_link_id
     where ${filters.join(" and ")}
       and event.recipient_user_id is not null
     group by link.id, event.recipient_user_id
     order by last_activity_at desc, link.id, event.recipient_user_id
     limit ${recipientLimitPlaceholder}`,
    recipientValues,
  );

  return sendJson(response, {
    window: {
      days: query.days,
      starts_at: since.toISOString(),
      generated_at: generatedAt.toISOString(),
    },
    shares: friendShareShareMetrics(shareRows, configuredToken as string),
    recipients: friendShareRecipientMetrics(recipientRows, configuredToken as string),
    definitions: {
      success: "An identified account or guest session saved the place or confirmed it was already saved.",
      failure: "An identified account or guest session recorded an open failure and no save or duplicate receipt in this window.",
      unresolved: "The recipient opened or tapped save without a saved, duplicate, or failure receipt in this window.",
      demand_proof: "Use account_recipient_users and account_recipient_users_succeeded for the account-user conversion threshold; guest sessions are reported separately.",
      privacy: "Share and user references are token-scoped pseudonyms; raw link codes, display names, note text, and precise coordinates are not returned.",
    },
  });
}

async function handleMemoryPreferences(
  request: IncomingMessage,
  response: ServerResponse,
  preferenceId: string | undefined,
  action: string | undefined,
  userId: string,
): Promise<void> {
  if (request.method === "GET" && !preferenceId) {
    const { rows } = await pool.query(
      "select * from memory_preferences where user_id = $1 order by updated_at desc",
      [userId],
    );
    return sendJson(response, rows.map((row) => formatDates(asObject(row))));
  }

  try {
    if (request.method === "POST" && !preferenceId) {
      const normalized = normalizePreferenceCreate(await readJson(request));
      const insert = buildInsert(
        "memory_preferences",
        { ...normalized, user_id: userId },
        memoryPreferenceFields,
      );
      const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
      return sendJson(response, formatDates(asObject(rows[0])), 201);
    }

    if (request.method === "PATCH" && preferenceId && !action) {
      const patch = normalizePreferencePatch(await readJson(request));
      const update = buildUpdate("memory_preferences", patch, memoryPreferenceFields);
      if (!update) return sendJson(response, { error: "No writable fields" }, 400);
      const { rows } = await pool.query(
        `${update.sql}, updated_at = now() where id = $${update.values.length + 1} and user_id = $${update.values.length + 2} returning *`,
        [...update.values, preferenceId, userId],
      );
      if (!rows[0]) return sendJson(response, { error: "Preference not found" }, 404);
      return sendJson(response, formatDates(asObject(rows[0])));
    }

    if (request.method === "POST" && preferenceId && action === "corrections") {
      const normalized = normalizePreferenceCreate({ ...await readJson(request), source: "explicit", status: "active" });
      const client = await pool.connect();
      try {
        await client.query("begin");
        const { rows: previousRows } = await client.query(
          "update memory_preferences set status = 'corrected', updated_at = now() where id = $1 and user_id = $2 and status <> 'removed' returning id",
          [preferenceId, userId],
        );
        if (!previousRows[0]) {
          await client.query("rollback");
          return sendJson(response, { error: "Preference not found" }, 404);
        }
        const insert = buildInsert(
          "memory_preferences",
          { ...normalized, user_id: userId, corrected_from_id: preferenceId },
          memoryPreferenceFields,
        );
        const { rows } = await client.query(`${insert.sql} returning *`, insert.values);
        await client.query("commit");
        return sendJson(response, formatDates(asObject(rows[0])), 201);
      } catch (error) {
        await client.query("rollback");
        throw error;
      } finally {
        client.release();
      }
    }
  } catch (error) {
    if (error instanceof MemoryContractError) return sendJson(response, { error: error.message }, 400);
    throw error;
  }

  return sendJson(response, { error: "Unsupported memory preference route" }, 405);
}

async function handleRecommendationOutcomes(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method === "GET") {
    const { rows } = await pool.query(
      "select * from recommendation_outcomes where user_id = $1 order by created_at desc limit 200",
      [userId],
    );
    return sendJson(response, rows.map((row) => formatDates(asObject(row))));
  }
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported recommendation outcome route" }, 405);
  }

  try {
    const normalized = normalizeRecommendationOutcome(await readJson(request));
    await ensureOwnedPlaceReferences(normalized.place_ids as unknown[], userId);
    await ensureOwnedCandidateReferences(normalized.candidate_ids as unknown[], userId);
    const insert = buildInsert(
      "recommendation_outcomes",
      { ...normalized, user_id: userId },
      recommendationOutcomeFields,
    );
    const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
    return sendJson(response, formatDates(asObject(rows[0])), 201);
  } catch (error) {
    if (error instanceof MemoryContractError) return sendJson(response, { error: error.message }, 400);
    throw error;
  }
}

class AnalysisProviderError extends Error { constructor(readonly upstreamStatus:number) { super("Upstream provider failed"); } }

async function handleShareAsyncJobs(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");
  try {
    let userId: string;
    let ownerSubject: string;
    if (request.headers["x-save-share-token"] !== undefined) {
      const token = requiredShareExtensionToken(request);
      const session = await shareExtensionSessionStore.authorize(token);
      userId = session.ownerId;
      ownerSubject = session.ownerSubject;
    } else {
      const identity = await resolveUserIdentity(request);
      userId = identity.userId;
      ownerSubject = identity.ownerSubject;
      await ensureProfile(userId);
    }

    if (segments.length === 0) {
      if (request.method !== "POST") {
        return sendJson(response, { error: "Method not allowed" }, 405);
      }
      const body = await readJson(request, SHARE_ASYNC_JOB_MAX_BODY_BYTES);
      const input = normalizeShareAsyncJobCreateInput(body, request.headers["idempotency-key"]);
      const { job, deduped } = await shareAsyncJobStore.enqueue(userId, input, { ownerSubject });
      if (!deduped || shareAsyncJobRunner.shouldScheduleRecovered(job)) {
        shareAsyncJobRunner.schedule(job, input);
      }
      return sendJson(response, formatShareAsyncJobAccepted(job, deduped), 202);
    }

    if (segments.length === 1) {
      if (request.method !== "GET") {
        return sendJson(response, { error: "Method not allowed" }, 405);
      }
      const job = await shareAsyncJobStore.getForOwner(segments[0], userId);
      if (!job) return sendJson(response, { error: "Async share job not found" }, 404);
      return sendJson(response, formatShareAsyncJobDetail(job));
    }

    return sendJson(response, { error: "Not found" }, 404);
  } catch (error) {
    if (error instanceof ShareAsyncJobError || error instanceof ShareExtensionSessionError) {
      return sendJson(
        response,
        { error: error.message, ...(error.code ? { code: error.code } : {}) },
        error.status,
      );
    }
    if (isMissingRelationError(error)) {
      return sendJson(response, { error: "Async share jobs are unavailable" }, 503);
    }
    throw error;
  }
}

async function handleDevicePushToken(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");
  try {
    if (request.method === "POST") {
      const body = await readJson(request, 2_048);
      const input = normalizeDevicePushTokenInput(body);
      const record = await devicePushTokenStore.upsert(userId, input);
      return sendJson(response, {
        registered: true,
        platform: record.platform,
        environment: record.environment,
        updated_at: record.updatedAt,
      });
    }
    if (request.method === "DELETE") {
      const body = await readJson(request, 2_048);
      const rawToken = body.device_token
        ?? body.deviceToken
        ?? url.searchParams.get("device_token")
        ?? url.searchParams.get("deviceToken");
      const token = normalizeDevicePushTokenValue(rawToken);
      await devicePushTokenStore.remove(userId, token);
      return sendJson(response, null, 204);
    }
    return sendJson(response, { error: "Method not allowed" }, 405);
  } catch (error) {
    if (error instanceof DevicePushTokenError) {
      return sendJson(response, { error: error.message }, error.status);
    }
    if (isMissingRelationError(error)) {
      return sendJson(response, { error: "Device push tokens are unavailable" }, 503);
    }
    throw error;
  }
}

async function handleShareExtension(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");
  const [action] = segments;
  if (segments.length !== 1 || !["sessions", "analyze"].includes(action)) {
    return sendJson(response, { error: "Not found" }, 404);
  }
  try {
    if (action === "sessions" && request.method === "POST") {
      const bearer = request.headers.authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
      if (!bearer) throw new ShareExtensionSessionError(401, "A Privy bearer token is required");
      let ownerSubject: string;
      try { ownerSubject = await verifiedPrivyAccessSubject(bearer); }
      catch { throw new ShareExtensionSessionError(401, "Invalid Privy bearer token"); }
      const body = await readJson(request, 2_048);
      if (Object.keys(body).some(key => key !== "installation_id")) {
        throw new ShareExtensionSessionError(400, "Unsupported share session field");
      }
      const installationId = normalizeShareInstallationId(body.installation_id);
      const ownerId = await profileIdForPrivySubject(ownerSubject);
      const issued = await shareExtensionSessionStore.issue(ownerId, ownerSubject, installationId);
      return sendJson(response, {
        token: issued.token,
        owner_subject: issued.session.ownerSubject,
        expires_at: issued.session.expiresAt.toISOString(),
      }, 201);
    }
    if (action === "sessions" && request.method === "DELETE") {
      const token = requiredShareExtensionToken(request);
      await shareExtensionSessionStore.revoke(token);
      return sendJson(response, null, 204);
    }
    if (action === "analyze" && request.method === "POST") {
      const token = requiredShareExtensionToken(request);
      const session = await shareExtensionSessionStore.authorize(token);
      const input = normalizeShareAnalyzeInput(await readJson(request, 65_536));
      const inputHash = shareAnalysisInputHash(input);
      const claim = await shareExtensionSessionStore.claimAnalysis(session.id, input.analysisId, inputHash).catch(async error => {
        if (error instanceof ShareExtensionSessionError && error.code === "analysis_failed") {
          await analysisUsageStore.finish(session.ownerId, input.analysisId, "failed", []).catch(() => {});
        }
        throw error;
      });
      if (claim.kind === "replay") return sendJson(response, claim.response);

      const inFlightKey = `${session.ownerId}:${input.analysisId}`;
      const foregroundPromise = (async (): Promise<Record<string, unknown>> => {
        let usageStarted = false;
        let usageFinished = false;
        let claimFinished = false;
        try {
          await analysisUsageStore.start(session.ownerId, input.analysisId, false, true);
          usageStarted = true;
          const ownerCache = new LinkPlaceIntelligence(pool).ownerCache(session.ownerId);
          const recovery = await withAnalysisUsage(analysisUsageStore, session.ownerId, input.analysisId, () =>
            runSourceSearchRecovery({
              sourceUrl: input.sourceUrl,
              semanticSourceText: input.caption,
              ...(input.ocrText !== undefined ? { ocrText: input.ocrText } : {}),
            }, undefined, undefined, {
              includeMediaEvidence: true,
              preferPublicFetchBeforeClientCaption: true,
              mediaRecoveryPolicy: "zero_verified_venues",
              mediaRecoveryTimeoutMs: 12_000,
              semanticAnalyzer: (source, context) => analyzeSocialCaption(source, {
                cache: composeLayeredExtractionCache({
                  ownerCache,
                  publicCache: publicUrlExtractionCache,
                  provenance: context?.provenance ?? { kind: "owner_private" },
                }),
                search: costOptimizedPlaceSearch,
              }),
            }));
          const providerFailed = recovery.receipt.failureReason?.kind === "provider_failure";
          await analysisUsageStore.finish(
            session.ownerId,
            input.analysisId,
            providerFailed ? "failed" : recovery.candidates.length ? "review_candidate" : "source_only",
            [],
          );
          usageFinished = true;
          const verifiedPlaceIds = [...new Set(
            recovery.candidates
              .filter(candidate => candidate.quickFacts?.needsBranchConfirmation !== true)
              .map(candidate => candidate.placeId?.trim() || candidate.googlePlaceId?.trim())
              .filter((value): value is string => Boolean(value)),
          )];
          let savedPlaceIds: ReadonlySet<string> | undefined;
          if (verifiedPlaceIds.length > 0) {
            try {
              const { rows } = await pool.query(
                "select google_place_id from places where user_id = $1 and google_place_id = any($2::text[])",
                [session.ownerId, verifiedPlaceIds],
              );
              savedPlaceIds = new Set(
                rows
                  .map(row => (typeof row.google_place_id === "string" ? row.google_place_id.trim() : ""))
                  .filter(Boolean),
              );
            } catch {
              savedPlaceIds = undefined;
            }
          }
          const result = shareExtensionAnalysisResponse(session.ownerSubject, recovery, { savedPlaceIds });
          await shareExtensionSessionStore.completeAnalysis(session.id, input.analysisId, inputHash, result);
          claimFinished = true;
          return result;
        } catch (error) {
          if (!claimFinished) {
            await shareExtensionSessionStore.failAnalysis(session.id, input.analysisId, inputHash).catch(() => {});
          }
          if (usageStarted && !usageFinished) {
            await analysisUsageStore.finish(session.ownerId, input.analysisId, "failed", []).catch(() => {});
          }
          throw error;
        } finally {
          inFlightForegroundShareAnalyses.delete(inFlightKey);
        }
      })();
      foregroundPromise.catch(() => {});
      inFlightForegroundShareAnalyses.set(inFlightKey, {
        userId: session.ownerId,
        sessionId: session.id,
        analysisId: input.analysisId,
        requestHash: inputHash,
        sourceUrl: input.sourceUrl,
        caption: input.caption,
        ocrText: input.ocrText,
        promise: foregroundPromise,
      });
      const result = await foregroundPromise;
      return sendJson(response, result);
    }
    return sendJson(response, { error: "Method not allowed" }, 405);
  } catch (error) {
    if (error instanceof ShareExtensionSessionError) return sendJson(response, { error: error.message, ...(error.code ? { code: error.code } : {}) }, error.status);
    if (isMissingRelationError(error)) return sendJson(response, { error: "Share Extension sessions are unavailable" }, 503);
    throw error;
  }
}

function requiredShareExtensionToken(request: IncomingMessage): string {
  const header = request.headers["x-save-share-token"];
  if (typeof header !== "string" || !/^[A-Za-z0-9_-]{32,128}$/.test(header)) {
    throw new ShareExtensionSessionError(401, "A share session token is required");
  }
  return header;
}

function requestAnalysisId(request: IncomingMessage, body?: JsonBody): string | undefined {
  const header=request.headers["x-save-analysis-id"];
  if (Array.isArray(header)) throw new AnalysisControlError(400,"analysis_invalid_id","Invalid analysis identifier");
  const value=header ?? body?.analysis_id;
  if (header && body?.analysis_id && header !== body.analysis_id) throw new AnalysisControlError(400,"analysis_invalid_id","Conflicting analysis identifier");
  return value === undefined ? undefined : analysisID(value);
}
async function handleAnalysis(request:IncomingMessage,response:ServerResponse,segments:string[],userId:string):Promise<void> {
  response.setHeader("Cache-Control","private, no-store");
  const [id,action]=segments;
  try {
    if(request.method === "POST" && !id) {
      const body=await readJson(request,2048);
      return sendJson(response,{analysis_id:await analysisUsageStore.start(userId,analysisID(body.id))},201);
    }
    if(!id || segments.length>2) return sendJson(response,{error:"Not found"},404);
    const aid=analysisID(id);
    if(request.method === "GET" && !action) return sendJson(response,await analysisUsageStore.summary(userId,aid));
    if(request.method !== "POST") return sendJson(response,{error:"Unsupported analysis route"},405);
    const body=await readJson(request,65536);
    if(action === "finish") {
      await analysisUsageStore.finish(userId,aid,body.outcome,body.capture_ids ?? []);
      return sendJson(response,await analysisUsageStore.summary(userId,aid));
    }
    if(action === "client-events") {
      await analysisUsageStore.clientEvents(userId,aid,body.events,body.events_truncated ?? false);
      return sendJson(response,{recorded:true});
    }
    if(action === "extract-place-clues") {
      await analysisUsageStore.owner(userId,aid);
      if (typeof body.caption !== "string" || (body.ocrText !== undefined && typeof body.ocrText !== "string")) {
        throw new ApiError(400,"Invalid source text");
      }
      const result = await withAnalysisUsage(analysisUsageStore,userId,aid,() =>
        analyzeSocialCaption({ caption: body.caption as string, ocrText: body.ocrText as string | undefined },
          { cache:new LinkPlaceIntelligence(pool).ownerCache(userId) }));
      return sendJson(response,result);
    }
    if(action === "places") {
      await analysisUsageStore.owner(userId,aid);
      const query=typeof body.query === "string" ? body.query.trim() : "";
      if(!query || query.length>500) throw new ApiError(400,"Invalid place query");
      const key=process.env.GOOGLE_PLACES_API_KEY;
      if(!key) throw new AnalysisControlError(503,"analysis_controls_unavailable","Place analysis is not configured");
      const url=new URL("https://maps.googleapis.com/maps/api/place/textsearch/json");
      url.searchParams.set("query",query);url.searchParams.set("key",key);
      if(body.latitude !== undefined || body.longitude !== undefined) {
        if(typeof body.latitude !== "number" || typeof body.longitude !== "number" || !Number.isFinite(body.latitude) || !Number.isFinite(body.longitude) || Math.abs(body.latitude)>90 || Math.abs(body.longitude)>180) throw new ApiError(400,"Invalid place coordinates");
        url.searchParams.set("location",`${body.latitude},${body.longitude}`);url.searchParams.set("radius","5000");
      }
      const result=await withAnalysisUsage(analysisUsageStore,userId,aid,()=>trackAnalysisOperation({operation:"google_places"},async()=>{
        const upstream=await fetch(url,{redirect:"manual",signal:AbortSignal.timeout(10000)});
        const raw=await boundedResponseBuffer(upstream,1_000_000);
        if(!upstream.ok) throw new ApiError(502,"Place provider unavailable");
        const result=JSON.parse(new TextDecoder().decode(raw));
        if(!["OK","ZERO_RESULTS"].includes(result.status)) throw new ApiError(502,"Place provider unavailable");
        return result;
      }));
      return sendJson(response,result);
    }
    return sendJson(response,{error:"Not found"},404);
  } catch(error) {
    if(isMissingRelationError(error)) throw new AnalysisControlError(503,"analysis_controls_unavailable","Analysis controls are temporarily unavailable");
    throw error;
  }
}
async function handleAssistantQuery(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");
  const body = await readJson(request, ASSISTANT_QUERY_MAX_BODY_BYTES);
  try {
    normalizeAssistantQueryRequest(body);
  } catch (error) {
    return sendJson(response, { error: error instanceof Error ? error.message : "Invalid assistant query" }, 400);
  }
  const tier = await currentEntitlementTier(userId);
  const referralBonus = tier === "free" ? await currentReferralBonus(userId) : ZERO_REFERRAL_BONUS;
  const dailyQuota = await dailyAIQuotaStore.consume(userId, tier, referralBonus.bonusDailyAI);
  if (!dailyQuota.allowed) {
    applyDailyAIQuotaHeaders(response, dailyQuota);
    response.setHeader("Retry-After", String(dailyQuota.retryAfterSeconds));
    return sendJson(response, dailyAILimitExceededBody(dailyQuota), 429);
  }
  let result;
  try {
    result = await executeAssistantQuery(body, {
      consumeQuota: () => assistantQueryRateLimiter.consume(userId),
      onTelemetry: async (event) => {
        await recordAIUsageEvent(userId, buildGeminiUsageEvent({
          model: event.model,
          outcome: event.outcome,
          upstreamStatus: event.upstreamStatus,
          latencyMs: event.latencyMs,
        }));
      },
    });
  } catch (error) {
    if (dailyQuota.tier === "free") {
      await dailyAIQuotaStore.refund(userId, dailyQuota.dayKey, dailyQuota.storage);
    }
    throw error;
  }
  if (result.statusCode !== 200 && dailyQuota.tier === "free") {
    const refundedQuota = await dailyAIQuotaStore.refund(userId, dailyQuota.dayKey, dailyQuota.storage);
    applyDailyAIQuotaHeaders(response, refundedQuota);
  } else {
    applyDailyAIQuotaHeaders(response, dailyQuota);
  }
  if (result.statusCode === 429) {
    response.setHeader("Retry-After", String(result.retryAfterSeconds));
  }
  return sendJson(response, result.body, result.statusCode);
}

function validateScreenshotCaptureBody(body: unknown): { statusCode: number; error: string } | null {
  try {
    normalizeScreenshotCaptureRequest(body);
    return null;
  } catch (error) {
    if (error instanceof ScreenshotCaptureInputError) return { statusCode: error.statusCode, error: error.message };
    return { statusCode: 400, error: "Invalid screenshot capture request" };
  }
}

async function handleScreenshotCapture(
  request: IncomingMessage,
  response: ServerResponse,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");

  let userId: string;
  if (request.headers["x-save-share-token"] !== undefined) {
    try {
      const shareToken = requiredShareExtensionToken(request);
      const session = await shareExtensionSessionStore.authorize(shareToken);
      userId = session.ownerId;
    } catch (error) {
      if (error instanceof ShareExtensionSessionError) {
        return sendJson(response, { error: error.message, ...(error.code ? { code: error.code } : {}) }, error.status);
      }
      if (isMissingRelationError(error)) {
        return sendJson(response, { error: "Share Extension sessions are unavailable" }, 503);
      }
      throw error;
    }
  } else {
    userId = await resolveUserId(request);
  }

  const body = await readJson(request, SCREENSHOT_CAPTURE_MAX_BODY_BYTES);
  const validationError = validateScreenshotCaptureBody(body);
  if (validationError) return sendJson(response, { error: validationError.error }, validationError.statusCode);
  const tier = await currentEntitlementTier(userId);
  const referralBonus = tier === "free" ? await currentReferralBonus(userId) : ZERO_REFERRAL_BONUS;
  const dailyQuota = await dailyAIQuotaStore.consume(userId, tier, referralBonus.bonusDailyAI);
  if (!dailyQuota.allowed) {
    applyDailyAIQuotaHeaders(response, dailyQuota);
    response.setHeader("Retry-After", String(dailyQuota.retryAfterSeconds));
    return sendJson(response, dailyAILimitExceededBody(dailyQuota), 429);
  }
  let result;
  try {
    result = await executeScreenshotCapture(body, {
      consumeQuota: () => screenshotCaptureRateLimiter.consume(userId),
      onTelemetry: async (event) => {
        await recordAIUsageEvent(userId, buildGeminiUsageEvent({
          model: event.model,
          outcome: event.outcome,
          upstreamStatus: event.upstreamStatus,
          latencyMs: event.latencyMs,
        }));
      },
    });
  } catch (error) {
    if (dailyQuota.tier === "free") {
      await dailyAIQuotaStore.refund(userId, dailyQuota.dayKey, dailyQuota.storage);
    }
    throw error;
  }
  if (result.statusCode !== 200 && dailyQuota.tier === "free") {
    const refundedQuota = await dailyAIQuotaStore.refund(userId, dailyQuota.dayKey, dailyQuota.storage);
    applyDailyAIQuotaHeaders(response, refundedQuota);
  } else {
    applyDailyAIQuotaHeaders(response, dailyQuota);
  }
  if (result.statusCode === 429) {
    response.setHeader("Retry-After", String(result.retryAfterSeconds));
  }
  return sendJson(response, result.body, result.statusCode);
}

async function handleGoogleMapsListImport(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");
  const body = await readJson(request, GOOGLE_MAPS_LIST_IMPORT_MAX_BODY_BYTES);
  const result = await executeGoogleMapsListImport(body, {
    consumeQuota: () => googleMapsListImportRateLimiter.consume(userId),
  });
  if (result.statusCode === 429) {
    response.setHeader("Retry-After", String(result.retryAfterSeconds));
  }
  return sendJson(response, result.body, result.statusCode);
}

async function handleLLMProxy(request:IncomingMessage,response:ServerResponse,segments:string[],userId:string):Promise<void> {
  if(segments[0] !== "gemini-generate-content") return sendJson(response,{error:"Unsupported LLM route"},404);
  if(request.method !== "POST") return sendJson(response,{error:"Unsupported LLM route"},405);
  const body=await readJson(request,geminiProxyRequestMaxBytes);
  const aid=requestAnalysisId(request,body);
  if(!aid) {
    if(analysisLimits().enabled) throw new AnalysisControlError(400,"analysis_required","Start an analysis before requesting this provider");
    return sendJson(response,await handleLLMProxyUnmetered(request,response,segments,userId,body));
  }
  await analysisUsageStore.owner(userId,aid);
  if(!(process.env.GEMINI_API_KEY ?? process.env.GOOGLE_GEMINI_API_KEY)) throw new AnalysisControlError(503,"analysis_controls_unavailable","Gemini analysis is not configured");
  const model=geminiProxyModel(body.model);
  const geminiBody=geminiProxyBody(body, model);
  // A text-only caption request has no images, cached content, tools or billable grounding.
  const contents=geminiBody.contents;
  if(!Array.isArray(contents) || contents.length !== 1 || !contents[0] || typeof contents[0] !== "object") throw new ApiError(400,"Analysis requires one text input");
  const parts=(contents[0] as JsonBody).parts;
  if(!Array.isArray(parts) || parts.length !== 1 || !parts[0] || typeof parts[0] !== "object" || typeof (parts[0] as JsonBody).text !== "string" || Object.keys(parts[0]).some(key=>key!=="text") || body.tools || body.systemInstruction || body.cachedContent) throw new ApiError(400,"Analysis requires text-only input");
  const text=String((parts[0] as JsonBody).text);
  if(Buffer.byteLength(text,"utf8")>16384) throw new ApiError(400,"Analysis input is too large");
  const config=asObject(geminiBody.generationConfig);
  const maxOutput=typeof config.maxOutputTokens === "number" && Number.isInteger(config.maxOutputTokens) ? config.maxOutputTokens : 256;
  if(maxOutput<1 || maxOutput>1024 || (config.candidateCount !== undefined && config.candidateCount !== 1)) throw new ApiError(400,"Analysis output limit is invalid");
  body.generationConfig={...config,maxOutputTokens:maxOutput,candidateCount:1};
  const price=analysisPrices[`gemini:${model}`];
  // Conservative byte-based input reservation plus protocol overhead; output includes thoughts.
  const reserve=price?.inputMicrosPerMillion !== undefined && price.outputMicrosPerMillion !== undefined
    ? Math.ceil(((Buffer.byteLength(JSON.stringify(body),"utf8")+4096)*price.inputMicrosPerMillion+maxOutput*price.outputMicrosPerMillion)/1_000_000) : undefined;
  const result=await withAnalysisUsage(analysisUsageStore,userId,aid,()=>trackAnalysisOperation({operation:"gemini",model,reserveMicros:reserve},()=>handleLLMProxyUnmetered(request,response,segments,userId,body),geminiTokens));
  return sendJson(response,result);
}

async function handleLLMProxyUnmetered(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
  userId: string,
  body: JsonBody,
): Promise<unknown> {
  const [providerAction] = segments;
  if (providerAction !== "gemini-generate-content") {
    return sendJson(response, { error: "Unsupported LLM route" }, 404);
  }
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported LLM route" }, 405);
  }

  const apiKey = process.env.GEMINI_API_KEY ?? process.env.GOOGLE_GEMINI_API_KEY;
  if (!apiKey) throw new ApiError(503, "Gemini proxy is not configured");

  const model = geminiProxyModel(body.model);
  const geminiBody = geminiProxyBody(body, model);
  const startedAt = Date.now();
  let upstream: Response;
  try {
    upstream = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(apiKey)}`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "User-Agent": "Savvy backend Gemini proxy/1.0",
        },
        body: JSON.stringify(geminiBody),
        redirect: "manual",
        signal: AbortSignal.timeout(20_000),
      },
    );
  } catch (error) {
    await recordAIUsageEvent(userId, buildGeminiUsageEvent({
      model,
      outcome: "transport_failure",
      latencyMs: Date.now() - startedAt,
    }));
    throw error;
  }

  if (upstream.status >= 300 && upstream.status < 400) {
    await recordGeminiFailure(userId, model, "upstream_failure", upstream.status, startedAt);
    throw new ApiError(502, "Gemini proxy blocked redirect response");
  }
  let raw: Uint8Array;
  try {
    raw = await boundedResponseBuffer(upstream, geminiProxyResponseMaxBytes);
  } catch (error) {
    await recordGeminiFailure(userId, model, "invalid_response", upstream.status, startedAt);
    throw error;
  }
  if (!upstream.ok) {
    await recordGeminiFailure(userId, model, "upstream_failure", upstream.status, startedAt);
    throw new AnalysisProviderError(upstream.status);
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(raw));
  } catch {
    await recordGeminiFailure(userId, model, "invalid_response", upstream.status, startedAt);
    throw new ApiError(502, "Gemini upstream returned invalid JSON");
  }
  await recordAIUsageEvent(userId, buildGeminiUsageEvent({
    model,
    outcome: "success",
    upstreamStatus: upstream.status,
    latencyMs: Date.now() - startedAt,
    responseBody: parsed,
  }));
  return parsed;
}

async function handleUsageQuotaPreview(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") {
    return sendJson(response, { error: "Unsupported usage quota route" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");

  const tier = await currentEntitlementTier(userId);

  try {
    const { rows } = await pool.query(
      `select coalesce(sum(units), 0)::int as used_units
       from ai_usage_events
       where user_id = $1
         and created_at >= (date_trunc('month', now() at time zone 'UTC') at time zone 'UTC')
         and created_at < ((date_trunc('month', now() at time zone 'UTC') + interval '1 month') at time zone 'UTC')`,
      [userId],
    );
    return sendJson(response, buildUsageQuotaPreview({
      usedUnits: asObject(rows[0]).used_units,
      meteringAvailable: true,
      tier,
      limitUnits: monthlyLimitUnits(tier),
    }));
  } catch (error) {
    if (!isMissingRelationError(error)) throw error;
    console.warn("AI usage table is missing; returning a non-enforcing warming-up preview.");
    return sendJson(response, buildUsageQuotaPreview({
      meteringAvailable: false,
      tier,
      limitUnits: monthlyLimitUnits(tier),
    }));
  }
}

/// Resolve the caller's tier from verified entitlement state.
///
/// Fails to `free` on any storage error. That is the safe direction: a database
/// hiccup must not silently hand out Pro, and because enforcement is off it
/// cannot lock anyone out either.
async function currentReferralBonus(userId: string) {
  try {
    return await referralBonusForUser(pool, userId);
  } catch {
    return ZERO_REFERRAL_BONUS;
  }
}

function serializeReferralSummary(summary: ReferralSummary) {
  return {
    code: summary.code,
    invited_count: summary.invitedCount,
    credited_invites: summary.creditedInvites,
    max_invites: summary.maxInvites,
    has_redeemed: summary.hasRedeemed,
    bonus_places: summary.bonusPlaces,
    bonus_daily_ai: summary.bonusDailyAI,
    effective_free_place_limit: summary.effectiveFreePlaceLimit,
    effective_free_daily_ai_limit: summary.effectiveFreeDailyAILimit,
    per_invite_places: summary.perInvitePlaces,
    per_invite_daily_ai: summary.perInviteDailyAI,
  };
}

async function handleReferralRewards(
  request: IncomingMessage,
  response: ServerResponse,
  action: "me" | "redeem",
  userId: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  if (action === "me") {
    if (request.method !== "GET") {
      return sendJson(response, { error: "Method not allowed" }, 405);
    }
    try {
      const summary = await getReferralSummaryForUser(pool, userId);
      return sendJson(response, serializeReferralSummary(summary), 200);
    } catch (error) {
      if (error instanceof ReferralRedeemError) {
        return sendJson(response, { error: error.message, code: error.code }, error.status);
      }
      console.warn("Referral lookup failed:", error);
      return sendJson(response, { error: "Referral service temporarily unavailable", code: "referral_unavailable" }, 503);
    }
  }
  if (request.method !== "POST") {
    return sendJson(response, { error: "Method not allowed" }, 405);
  }
  const body = await readJson(request);
  const code = typeof body.code === "string" ? body.code : "";
  try {
    const summary = await redeemReferralCode(pool, userId, code);
    return sendJson(response, serializeReferralSummary(summary), 200);
  } catch (error) {
    if (error instanceof ReferralRedeemError) {
      return sendJson(response, { error: error.message, code: error.code }, error.status);
    }
    console.warn("Referral redemption failed:", error);
    return sendJson(response, { error: "Referral service temporarily unavailable", code: "referral_unavailable" }, 503);
  }
}

async function currentEntitlementTier(userId: string): Promise<"free" | "pro"> {
  try {
    return await entitlementTier(pool, userId);
  } catch (error) {
    if (!isMissingRelationError(error)) {
      console.warn("Entitlement lookup failed; treating the caller as free.");
    }
    return "free";
  }
}

/// Record a StoreKit 2 signed transaction against the authenticated user.
///
/// The client sends only the opaque signed JWS. Everything that matters —
/// product, expiry, revocation, environment — is read from Apple's signature,
/// never from the request body, so a crafted payload cannot grant Pro.
async function handleAppleEntitlement(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported entitlement route" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");

  const body = await readJson(request);
  const signedTransaction = typeof body.signed_transaction === "string"
    ? body.signed_transaction.trim()
    : "";
  if (!signedTransaction) {
    return sendJson(response, { error: "signed_transaction is required" }, 400);
  }

  const transaction = await verifyAppleSignedTransaction(signedTransaction);
  if (!transaction) {
    // Deliberately vague: do not tell a prober which check failed.
    return sendJson(response, { error: "Transaction could not be verified" }, 400);
  }

  try {
    const { row } = await storeAppleEntitlement(pool, userId, transaction);
    return sendJson(response, {
      tier: await currentEntitlementTier(userId),
      status: row.status,
      product_id: row.product_id,
      expires_at: row.expires_at,
      environment: row.environment,
    });
  } catch (error) {
    if (error instanceof EntitlementOwnershipError) {
      return sendJson(response, { code: "subscription_owner_conflict", error: error.message }, 409);
    }
    if (error instanceof EntitlementBindingRequiredError) {
      return sendJson(response, { code: "subscription_account_binding_required", error: error.message }, 409);
    }
    if (!isEntitlementSchemaUnavailable(error)) throw error;
    console.warn("Entitlement schema is unavailable; transaction was not persisted.");
    return sendJson(response, { error: "Entitlement storage is unavailable" }, 503);
  }
}

/// Handle an App Store Server Notification v2.
///
/// Verify before applying, never create ownership from a webhook, and compare
/// signed period/event versions atomically. Storage failures return non-2xx so
/// Apple can retry rather than permanently losing a refund or renewal.
async function handleAppleServerNotification(
  request: IncomingMessage,
  response: ServerResponse,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");

  let signedPayload = "";
  try {
    const body = await readJson(request);
    signedPayload = typeof body.signedPayload === "string" ? body.signedPayload.trim() : "";
  } catch {
    return sendJson(response, { error: "Malformed notification body" }, 400);
  }
  if (!signedPayload) {
    return sendJson(response, { error: "signedPayload is required" }, 400);
  }

  const notification = await verifyAppleNotification(signedPayload);
  if (!notification) {
    // Unverified signed data must never reach entitlement persistence.
    return sendJson(response, { error: "Notification could not be verified" }, 400);
  }

  const effect = notificationEffect(notification);
  if (effect.kind === "ignore") {
    console.log(
      `[apple-notifications] ignoring ${notification.notificationType}: ${effect.reason}`,
    );
    return sendJson(response, { received: true, applied: false });
  }

  try {
    const applied = await applyAppleNotification(
      pool, notification.transaction, effect, notification.signedDateMs,
    );
    return sendJson(response, { received: true, applied });
  } catch (error) {
    if (error instanceof EntitlementOwnershipError) {
      return sendJson(response, { code: "subscription_owner_conflict", error: error.message }, 409);
    }
    if (!isEntitlementSchemaUnavailable(error)) throw error;
    console.warn("Entitlement schema is unavailable; notification was not applied.");
    return sendJson(response, { error: "Entitlement storage is unavailable" }, 503);
  }
}

async function recordGeminiFailure(
  userId: string,
  model: string,
  outcome: UsageEventOutcome,
  upstreamStatus: number,
  startedAt: number,
): Promise<void> {
  await recordAIUsageEvent(userId, buildGeminiUsageEvent({
    model,
    outcome,
    upstreamStatus,
    latencyMs: Date.now() - startedAt,
  }));
}

async function recordAIUsageEvent(userId: string, event: AIUsageEvent): Promise<void> {
  try {
    await pool.query(
      `insert into ai_usage_events (
         user_id, operation, provider, model, outcome, units, upstream_status,
         latency_ms, input_tokens, output_tokens, total_tokens
       ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)`,
      [
        userId,
        event.operation,
        event.provider,
        event.model,
        event.outcome,
        event.units,
        event.upstreamStatus,
        event.latencyMs,
        event.inputTokens,
        event.outputTokens,
        event.totalTokens,
      ],
    );
  } catch (error) {
    const code = error && typeof error === "object" && "code" in error
      ? String((error as { code?: unknown }).code ?? "unknown")
      : "unknown";
    console.warn(`AI usage telemetry unavailable; request remains fail-open (code=${code}).`);
  }
}

function geminiProxyModel(value: unknown): string {
  const model = typeof value === "string" && value.trim() ? value.trim() : "gemini-4-hydrogen";
  const allowed = new Set((process.env.SAVE_GEMINI_PROXY_MODELS ?? "gemini-4-hydrogen,gemini-3.5-flash,gemini-2.5-flash")
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean));
  if (!allowed.has(model)) throw new ApiError(400, "Unsupported Gemini model");
  return model;
}

function geminiProxyBody(body: JsonBody, model: string): JsonBody {
  const contents = body.contents;
  if (!Array.isArray(contents) || contents.length === 0) throw new ApiError(400, "contents is required");
  const result: JsonBody = { contents };
  const rawConfig = body.generationConfig && typeof body.generationConfig === "object" && !Array.isArray(body.generationConfig)
    ? body.generationConfig as JsonBody
    : undefined;
  const normalizedConfig = normalizeGeminiGenerationConfig(model, rawConfig);
  if (normalizedConfig) {
    result.generationConfig = normalizedConfig as JsonBody;
  }
  if (body.systemInstruction && typeof body.systemInstruction === "object" && !Array.isArray(body.systemInstruction)) {
    result.systemInstruction = body.systemInstruction as JsonBody;
  }
  return result;
}

async function placeClaimsForPlace(
  placeId: string,
  userId: string,
  filters: {
    proofLevelMin?: string | null;
    claimType?: string | null;
    visibility?: string | null;
    relationship?: string | null;
    freshness?: string | null;
  } = {},
): Promise<JsonBody[]> {
  const values: QueryValue[] = [placeId, userId];
  const where = ["pc.place_id = $1", "pc.user_id = $2"];

  if (filters.proofLevelMin) {
    values.push(proofLevelsAtLeast(parseProofLevel(filters.proofLevelMin, "source_backed")));
    where.push(`pc.proof_level = any($${values.length}::text[])`);
  }
  if (filters.claimType) {
    values.push(filters.claimType);
    where.push(`pc.claim_type = $${values.length}`);
  }
  if (filters.visibility) {
    values.push(filters.visibility);
    where.push(`pc.visibility = $${values.length}`);
  }
  if (filters.relationship) {
    values.push(filters.relationship);
    where.push(`pc.author_relationship = $${values.length}`);
  }
  if (filters.freshness === "active") {
    where.push("(pc.expires_or_stale_after is null or pc.expires_or_stale_after >= now())");
  } else if (filters.freshness === "stale") {
    where.push("pc.expires_or_stale_after < now()");
  }

  const { rows } = await pool.query(
    `select
       pc.*,
       coalesce(receipts.usage_count, 0)::int as usage_count,
       coalesce(receipts.accepted_count, 0)::int as accepted_count
     from place_claims pc
     left join (
       select
         claim_id,
         count(*)::int as usage_count,
         count(*) filter (where outcome = 'accepted')::int as accepted_count
       from claim_usage_receipts
       group by claim_id
     ) receipts on receipts.claim_id = pc.id
     where ${where.join(" and ")}
     order by pc.created_at desc`,
    values,
  );
  return rows;
}

async function publicClaimForReceipt(claimId: string): Promise<JsonBody> {
  const { rows } = await pool.query(
    `select pc.id, pc.place_id
     from place_claims pc
     join place_visibility pv on pv.place_id = pc.place_id
     where pc.id = $1
       and pc.visibility in ('public', 'link_shared')
       and pv.visibility in ('public_link', 'public_guide')
     limit 1`,
    [claimId],
  );
  if (!rows[0]) throw new ApiError(404, "Public claim not found");
  return asObject(rows[0]);
}

async function ownedClaimForReceipt(claimId: string, userId: string): Promise<JsonBody> {
  const { rows } = await pool.query(
    "select id, place_id from place_claims where id = $1 and user_id = $2 limit 1",
    [claimId, userId],
  );
  if (!rows[0]) throw new ApiError(404, "Claim not found");
  return asObject(rows[0]);
}

async function handleTrips(
  request: IncomingMessage,
  response: ServerResponse,
  tripId: string | undefined,
  userId: string,
): Promise<void> {
  if (request.method === "GET" && !tripId) {
    const { rows } = await pool.query(tripsSelect("where t.user_id = $1", "order by t.created_at desc"), [userId]);
    return sendJson(response, rows.map(formatTrip));
  }

  if (request.method === "POST" && !tripId) {
    const body = await readJson(request);
    validateTripMetadataForApi(body, true);
    const stops = normalizeTripStopsForApi(body);
    const tripBody = withOwner(writableFields(body, ["trip_stops"]), userId);
    const client = await pool.connect();
    let transactionFinished = false;

    try {
      await client.query("begin");
      const canonicalStops = await canonicalTripStopsForUser(client, userId, stops);
      const insert = buildInsert("trips", tripBody, [...tripFields, "user_id"]);
      const { rows: tripRows } = await client.query(`${insert.sql} returning *`, insert.values);
      const trip = tripRows[0] as { id: string };

      await insertTripStops(client, trip.id, canonicalStops);

      const { rows } = await client.query(tripsSelect("where t.id = $1 and t.user_id = $2"), [trip.id, userId]);
      const responseBody = formatTrip(rows[0]);
      await client.query("commit");
      transactionFinished = true;
      return sendJson(response, responseBody, 201);
    } catch (error) {
      if (!transactionFinished) await rollbackQuietly(client);
      throw error;
    } finally {
      client.release();
    }
  }

  if (request.method === "PATCH" && tripId) {
    if (!isUuid(tripId)) return sendJson(response, { error: "Trip id must be a UUID" }, 400);

    const requestBody = await readJson(request);
    validateTripMetadataForApi(requestBody, false);
    const stops = normalizeTripStopsForApi(requestBody);
    const body = writableFields(requestBody, ["id", "user_id", "trip_stops", "created_at", "updated_at"]);
    const update = buildUpdate("trips", body, tripFields);
    const client = await pool.connect();
    let transactionFinished = false;

    try {
      await client.query("begin");
      const { rows: tripRows } = await client.query(ownedTripForUpdateSql, [tripId, userId]);
      if (!tripRows[0]) throw new ApiError(404, "Trip not found");

      const canonicalStops = await canonicalTripStopsForUser(client, userId, stops);
      if (update) {
        const values = [...update.values, tripId, userId];
        await client.query(
          `${update.sql}, updated_at = now() where id = $${values.length - 1} and user_id = $${values.length}`,
          values,
        );
      } else {
        await client.query("update trips set updated_at = now() where id = $1 and user_id = $2", [tripId, userId]);
      }

      await client.query(deleteTripStopsSql, [tripId]);
      await insertTripStops(client, tripId, canonicalStops);

      const { rows: trips } = await client.query(tripsSelect("where t.id = $1 and t.user_id = $2"), [tripId, userId]);
      const responseBody = formatTrip(trips[0]);
      await client.query("commit");
      transactionFinished = true;
      return sendJson(response, responseBody);
    } catch (error) {
      if (!transactionFinished) await rollbackQuietly(client);
      throw error;
    } finally {
      client.release();
    }
  }

  if (request.method === "DELETE" && tripId) {
    const { rows } = await pool.query(
      "delete from trips where id = $1 and user_id = $2 returning id",
      [tripId, userId],
    );
    if (!rows[0]) return sendJson(response, { error: "Trip not found" }, 404);
    return sendJson(response, null, 204);
  }

  return sendJson(response, { error: "Unsupported trips route" }, 405);
}

function normalizeTripStopsForApi(body: JsonBody): NormalizedTripStopSnapshot[] {
  try {
    return normalizeTripStopSnapshot(body);
  } catch (error) {
    if (error instanceof TripSnapshotInputError) throw new ApiError(400, error.message);
    throw error;
  }
}

function validateTripMetadataForApi(body: JsonBody, requireName: boolean): void {
  try {
    validateTripMetadataSnapshot(body, requireName);
  } catch (error) {
    if (error instanceof TripSnapshotInputError) throw new ApiError(400, error.message);
    throw error;
  }
}

async function canonicalTripStopsForUser(
  client: PoolClient,
  userId: string,
  stops: NormalizedTripStopSnapshot[],
): Promise<CanonicalTripStopSnapshot[]> {
  if (stops.length === 0) return [];

  const placeIds = [...new Set(stops.map((stop) => stop.place_id))];
  const { rows } = await client.query(ownedTripPlacesSql, [userId, placeIds]);
  try {
    return canonicalizeOwnedTripStops(stops, rows as OwnedTripPlaceRow[]);
  } catch (error) {
    if (error instanceof TripSnapshotInputError) throw new ApiError(400, error.message);
    throw error;
  }
}

async function insertTripStops(
  client: PoolClient,
  tripId: string,
  stops: CanonicalTripStopSnapshot[],
): Promise<void> {
  for (const stop of stops) {
    const stopInsert = buildInsert("trip_stops", { ...stop, trip_id: tripId }, [...tripStopFields, "trip_id"]);
    await client.query(stopInsert.sql, stopInsert.values);
  }
}

async function rollbackQuietly(client: PoolClient): Promise<void> {
  try {
    await client.query("rollback");
  } catch {
    // Preserve the mutation error that caused the rollback.
  }
}

async function handleTrekKmlExport(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported TREK KML export route" }, 405);
  }

  let placeIds: string[];
  try {
    placeIds = normalizeTrekKmlExportRequest(await readJson(request));
  } catch (error) {
    if (error instanceof TrekKmlExportError) {
      return sendJson(response, { error: error.message }, 400);
    }
    throw error;
  }

  const { rows } = await pool.query<TrekKmlPlaceRow>(trekKmlPlacesSql, [userId, placeIds]);
  if (rows.length !== placeIds.length) {
    return sendJson(response, { error: "One or more places were not found" }, 404);
  }

  let kml: string;
  try {
    kml = buildTrekKml(rows);
  } catch (error) {
    if (error instanceof TrekKmlExportError) {
      return sendJson(response, { error: error.message }, 422);
    }
    throw error;
  }

  response.writeHead(200, trekKmlResponseHeaders());
  response.end(kml);
}

async function handleProfile(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method === "GET") {
    const { rows } = await pool.query(
      `select
        p.*,
        (select count(*)::int from places where user_id = p.id) as saved_count,
        (select count(*)::int from places where user_id = p.id and status = 'visited') as visited_count,
        (select count(distinct city)::int from trips where user_id = p.id and city <> '') as cities_count
      from profiles p
      where p.id = $1`,
      [userId],
    );
    return sendJson(response, formatProfile(rows[0]));
  }

  if (request.method === "PATCH") {
    const rawBody = await readJson(request);
    const body = pickFields(rawBody, ["display_name", "avatar_url", "handle", "referral_code"] as const);
    const update = buildUpdate("profiles", body, profileFields);
    if (!update) return sendJson(response, { error: "No writable fields" }, 400);

    const values = [...update.values, userId];
    const { rows } = await pool.query(`${update.sql} where id = $${values.length} returning *`, values);
    return sendJson(response, formatProfile(rows[0]));
  }

  return sendJson(response, { error: "Unsupported profile route" }, 405);
}

async function handleFollows(
  request: IncomingMessage,
  response: ServerResponse,
  followId: string | undefined,
  url: URL,
  userId: string,
  isVersioned: boolean,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Vary", "Authorization");

  if (request.method === "GET") {
    if (followId) return sendJson(response, { error: "Not found" }, 404);
    if (isVersioned) {
      try {
        const page = await listFollowedFriendsPage(
          userId,
          normalizeFollowListOptions({
            search: url.searchParams.get("q"),
            limit: url.searchParams.get("limit"),
            cursor: url.searchParams.get("cursor"),
          }),
          (sql, values) => pool.query(sql, [...values] as QueryValue[]),
        );
        return sendJson(response, page);
      } catch (error) {
        if (error instanceof FollowListInputError) {
          return sendJson(response, { error: error.message }, 400);
        }
        throw error;
      }
    }
    const friends = await listFollowedFriends(
      userId,
      (sql, values) => pool.query(sql, [...values] as QueryValue[]),
    );
    return sendJson(response, friends);
  }

  if (request.method === "DELETE") {
    if (!isVersioned || !followId) {
      return sendJson(response, { error: "Follow id is required" }, 400);
    }
    try {
      await unfollowByRelationshipId(
        userId,
        followId,
        (sql, values) => pool.query(sql, [...values] as QueryValue[]),
      );
    } catch (error) {
      if (error instanceof FollowListInputError) {
        return sendJson(response, { error: error.message }, 400);
      }
      throw error;
    }
    return sendJson(response, null, 204);
  }

  if (request.method !== "POST" || followId) {
    return sendJson(response, { error: "Unsupported follows route" }, 405);
  }

  const followRequest = normalizeFollowRequest(await readJson(request));
  const target = await resolveFollowTarget(followRequest);
  const targetId = stringValue(target.id);
  if (!targetId) throw new ApiError(404, "Profile not found");
  if (targetId === userId) return sendJson(response, { error: "Cannot follow yourself" }, 400);

  const { rows } = await pool.query(
    `insert into follows (follower_id, following_id, lens, source, referral_code)
     values ($1, $2, $3, $4, $5)
     on conflict (follower_id, following_id) do update set
       lens = excluded.lens,
       source = excluded.source,
       referral_code = coalesce(excluded.referral_code, follows.referral_code)
     returning *`,
    [userId, targetId, followRequest.lens, followRequest.source, followRequest.referralCode ?? null],
  );

  return sendJson(response, {
    follow: formatFollow(rows[0]),
    profile: formatPublicProfile(target),
  }, 201);
}

async function handlePlaceVisibility(
  request: IncomingMessage,
  response: ServerResponse,
  placeId: string,
  userId: string,
): Promise<void> {
  if (request.method !== "PATCH") return sendJson(response, { error: "Unsupported place visibility route" }, 405);

  await ensureOwnedPlaceReference(placeId, userId);
  const visibility = normalizeVisibilityRequest(await readJson(request));
  const { rows } = await pool.query(
    `insert into place_visibility (
       place_id,
       user_id,
       visibility,
       allow_friend_signal,
       allow_trending_signal,
       published_at
     )
     values ($1, $2, $3, $4, $5, case when $3 = 'private' then null else now() end)
     on conflict (place_id) do update set
       visibility = excluded.visibility,
       allow_friend_signal = excluded.allow_friend_signal,
       allow_trending_signal = excluded.allow_trending_signal,
       published_at = case
         when excluded.visibility = 'private' then null
         when place_visibility.published_at is null then now()
         else place_visibility.published_at
       end
     returning *`,
    [
      placeId,
      userId,
      visibility.visibility,
      visibility.allowFriendSignal,
      visibility.allowTrendingSignal,
    ],
  );

  return sendJson(response, formatDates(rows[0]));
}

async function handleSharedPlaceLinkPublic(
  response: ServerResponse,
  code: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");
  const { rows } = await pool.query(publicSharedPlaceLinkSelectSQL, [code]);
  if (!rows[0]) return sendJson(response, { error: "Shared place link not found" }, 404);
  if (isSharedPlaceLinkExpired(rows[0].expires_at)) {
    return sendJson(response, { error: "Shared place link expired" }, 410);
  }
  return sendJson(response, formatPublicSharedPlaceLink(formatDates(rows[0])));
}

async function handleSharedListLinkPublic(
  response: ServerResponse,
  code: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Referrer-Policy", "no-referrer");
  const row = await publicListForShareCode(code, (sql, values) => pool.query(sql, [...values] as QueryValue[]));
  if (!row) return sendJson(response, { error: "Shared list link not found" }, 404);
  if (isSharedPlaceLinkExpired(row.expires_at)) {
    return sendJson(response, { error: "Shared list link expired" }, 410);
  }
  return sendJson(response, formatPublicListPreview(row));
}

async function handlePublicFriendShareEvent(
  request: IncomingMessage,
  response: ServerResponse,
  code: string,
): Promise<void> {
  let event: FriendShareClientEvent;
  try {
    event = normalizeFriendShareClientEvent(await readJson(request), "public");
  } catch (error) {
    const message = error instanceof Error ? error.message : "Invalid friend share event";
    return sendJson(response, { error: message }, 400);
  }

  const link = await friendShareLinkForEvent(code);
  const expiryDisposition = friendShareEventExpiryDisposition(event, friendShareLinkIsExpired(link));
  if (expiryDisposition === "link_expired") {
    return sendJson(response, { error: "Shared place link expired" }, 410);
  }
  if (expiryDisposition === "reason_mismatch") {
    return sendJson(response, { error: "Shared place link is not expired" }, 400);
  }

  const created = await insertFriendShareEvent(link, event, null);
  return sendJson(response, created, 201);
}

async function handleFriendShareEvents(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method === "POST") {
    const body = await readJson(request);
    const code = stringValue(body.code);
    if (!code) return sendJson(response, { error: "code is required" }, 400);

    let event: FriendShareClientEvent;
    try {
      event = normalizeFriendShareClientEvent(body, "authenticated");
    } catch (error) {
      const message = error instanceof Error ? error.message : "Invalid friend share event";
      return sendJson(response, { error: message }, 400);
    }

    const link = await friendShareLinkForEvent(code);
    if (isSelfFriendShareRecipient(link.user_id, userId)) {
      return sendJson(response, { error: "Share owners cannot record recipient events on their own links" }, 409);
    }
    const expiryDisposition = friendShareEventExpiryDisposition(event, friendShareLinkIsExpired(link));
    if (expiryDisposition === "link_expired") {
      return sendJson(response, { error: "Shared place link expired" }, 410);
    }
    if (expiryDisposition === "reason_mismatch") {
      return sendJson(response, { error: "Shared place link is not expired" }, 400);
    }
    const created = await insertFriendShareEvent(link, event, userId);
    return sendJson(response, created, 201);
  }

  if (request.method === "GET") {
    const code = url.searchParams.get("code")?.trim();
    if (!code) return sendJson(response, { error: "code is required" }, 400);
    const { rows: links } = await pool.query(
      "select id from shared_place_links where code = $1 and user_id = $2 limit 1",
      [code, userId],
    );
    if (!links[0]) return sendJson(response, { error: "Shared place link not found" }, 404);

    const exclusiveOpenFailure = friendShareExclusiveOpenFailurePredicate(
      "event",
      "terminal_event",
    );
    const { rows: summaryRows } = await pool.query(
      `select
         count(*)::int as events_total,
         (count(*) filter (where event_type = 'friend_share_link_created'))::int as link_created,
         (count(*) filter (where event_type = 'friend_share_receipt_opened'))::int as receipt_opened,
         (count(*) filter (where event_type = 'friend_share_save_tapped'))::int as save_tapped,
         (count(*) filter (where event_type = 'friend_share_saved'))::int as saved,
         (count(*) filter (where event_type = 'friend_share_duplicate_blocked'))::int as duplicate_blocked,
         (count(*) filter (where ${exclusiveOpenFailure}))::int as open_failed,
         (count(distinct recipient_user_id))::int as identified_recipient_sessions,
         (count(distinct recipient_user_id) filter (
           where left(recipient_user_id, 6) <> 'guest_'
         ))::int as account_recipient_users,
         (count(distinct recipient_user_id) filter (
           where left(recipient_user_id, 6) = 'guest_'
         ))::int as guest_recipient_sessions,
         (count(distinct recipient_user_id) filter (
           where event_type in ('friend_share_saved', 'friend_share_duplicate_blocked')
             and left(recipient_user_id, 6) <> 'guest_'
         ))::int as account_recipient_users_succeeded,
         (count(distinct recipient_user_id) filter (
           where event_type in ('friend_share_saved', 'friend_share_duplicate_blocked')
             and left(recipient_user_id, 6) = 'guest_'
         ))::int as guest_recipient_sessions_succeeded,
         (count(distinct recipient_user_id) filter (
           where ${exclusiveOpenFailure}
             and left(recipient_user_id, 6) <> 'guest_'
         ))::int as account_recipient_users_open_failed,
         (count(distinct recipient_user_id) filter (
           where ${exclusiveOpenFailure}
             and left(recipient_user_id, 6) = 'guest_'
         ))::int as guest_recipient_sessions_open_failed,
         (count(*) filter (where recipient_user_id is null))::int as anonymous_events
       from friend_share_events event
       where event.shared_place_link_id = $1`,
      [links[0].id],
    );
    const { rows } = await pool.query(
      `select event_type, surface, reason_code, created_at
       from friend_share_events
       where shared_place_link_id = $1
       order by created_at desc
       limit 100`,
      [links[0].id],
    );
    return sendJson(response, {
      code,
      summary: asObject(summaryRows[0]),
      events: rows.map((row) => {
        const event = asObject(row);
        return formatDates({
          event_type: event.event_type,
          surface: event.surface,
          reason_code: event.reason_code ?? null,
          created_at: event.created_at,
        });
      }),
    });
  }

  return sendJson(response, { error: "Unsupported friend share events route" }, 405);
}

async function friendShareLinkForEvent(code: string): Promise<JsonBody> {
  if (!/^[A-Za-z0-9_-]{6,32}$/.test(code)) throw new ApiError(404, "Shared place link not found");
  const { rows } = await pool.query(
    `select id, user_id, payload, expires_at
     from shared_place_links
     where code = $1
     limit 1`,
    [code],
  );
  if (!rows[0]) throw new ApiError(404, "Shared place link not found");
  return asObject(rows[0]);
}

function friendShareLinkIsExpired(link: JsonBody): boolean {
  if (!link.expires_at) return false;
  const expiresAt = link.expires_at instanceof Date
    ? link.expires_at.getTime()
    : Date.parse(String(link.expires_at));
  return !Number.isFinite(expiresAt) || expiresAt <= Date.now();
}

async function insertFriendShareEvent(
  link: JsonBody,
  event: FriendShareClientEvent,
  recipientUserId: string | null,
): Promise<JsonBody> {
  const { rows } = await pool.query(
    `insert into friend_share_events (
       shared_place_link_id,
       sender_user_id,
       recipient_user_id,
       recipient_place_id,
       event_type,
       surface,
       reason_code
     )
     values ($1, $2, $3, $4, $5, $6, $7)
     on conflict do nothing
     returning event_type, surface, reason_code, created_at`,
    [
      link.id,
      link.user_id,
      recipientUserId,
      event.recipientPlaceId,
      event.eventType,
      event.surface,
      event.reasonCode,
    ],
  );
  if (rows[0]) return formatDates(asObject(rows[0]));

  const { rows: existingRows } = await pool.query(
    `select event_type, surface, reason_code, created_at
     from friend_share_events
     where shared_place_link_id = $1
       and recipient_user_id is not distinct from $2
       and event_type = $3
       and surface = $4
       and reason_code is not distinct from $5
     limit 1`,
    [link.id, recipientUserId, event.eventType, event.surface, event.reasonCode],
  );
  if (existingRows[0]) return formatDates(asObject(existingRows[0]));

  throw new Error("Friend share event receipt could not be persisted");
}

async function handleSharedPlaceLinks(
  request: IncomingMessage,
  response: ServerResponse,
  code: string | undefined,
  userId: string,
): Promise<void> {
  if (request.method === "GET" && !code) {
    const { rows } = await pool.query(
      `select *
       from shared_place_links
       where user_id = $1
       order by created_at desc
       limit 100`,
      [userId],
    );
    return sendJson(response, rows.map((row) => formatSharedPlaceLink(formatDates(row))));
  }

  if (request.method === "POST" && !code) {
    let create;
    try {
      create = normalizeSharedPlaceLinkCreate(await readJson(request, sharedPlaceLinkBodyMaxBytes));
    } catch (error) {
      const message = error instanceof Error ? error.message : "Invalid shared place payload";
      return sendJson(response, { error: message }, 400);
    }

    const code = await uniqueShareCode();
    const client = await pool.connect();
    try {
      await client.query("begin");
      let senderDisplayName: string | null = null;
      let senderHandle: string | null = null;
      let sourceVerifiedAt: Date | null = null;
      if (create.sourcePlaceId) {
        const { rows: senderRows } = await client.query(
          `select
             place.name,
             place.address,
             place.latitude,
             place.longitude,
             place.source_url,
             profile.display_name,
             profile.handle,
             now() as source_verified_at
           from places place
           join profiles profile on profile.id = place.user_id
           where place.id = $1 and place.user_id = $2
           limit 1`,
          [create.sourcePlaceId, userId],
        );
        if (!senderRows[0]) throw new ApiError(404, "Place not found");
        if (!recipientPlaceMatchesSharedPayload(asObject(senderRows[0]), create.payload)) {
          throw new ApiError(409, "Shared payload does not match the verified source place");
        }
        const senderSnapshot = normalizeSharedSenderSnapshot(
          senderRows[0].display_name,
          senderRows[0].handle,
        );
        senderDisplayName = senderSnapshot.displayName;
        senderHandle = senderSnapshot.handle;
        sourceVerifiedAt = senderRows[0].source_verified_at as Date;
      }
      const body: JsonBody = {
        code,
        user_id: userId,
        source_place_id: create.sourcePlaceId ?? null,
        sender_display_name: senderDisplayName,
        sender_handle: senderHandle,
        source_verified_at: sourceVerifiedAt,
        note_consent_version: create.noteConsentVersion,
        payload: create.payload,
        expires_at: create.expiresAt,
      };
      const insert = buildInsert("shared_place_links", body, sharedPlaceLinkFields);
      const { rows } = await client.query(`${insert.sql} returning *`, insert.values);
      await client.query(
        `insert into friend_share_events (
           shared_place_link_id,
           sender_user_id,
           event_type,
           surface
         )
         values ($1, $2, 'friend_share_link_created', 'server')`,
        [rows[0].id, userId],
      );
      await client.query("commit");
      return sendJson(response, formatSharedPlaceLink(formatDates(rows[0])), 201);
    } catch (error) {
      await client.query("rollback");
      throw error;
    } finally {
      client.release();
    }
  }

  return sendJson(response, { error: "Unsupported shared place links route" }, 405);
}

function poolListQuery(sql: string, values: readonly unknown[]): Promise<{ rows: JsonBody[] }> {
  return pool.query(sql, [...values] as QueryValue[]);
}

async function handleListItemVote(
  request: IncomingMessage,
  response: ServerResponse,
  listId: string | undefined,
  rawItemId: string | undefined,
  userId: string,
): Promise<void> {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Vary", "Authorization");
  if (request.method !== "POST" && request.method !== "DELETE") {
    return sendJson(response, { error: "Unsupported list item vote route" }, 405);
  }
  if (!listId || !isUuid(listId)) throw new ApiError(404, "List not found");
  const itemId = normalizeListItemId(rawItemId);
  if (!itemId) throw new ApiError(404, "List item not found");

  const role = await memberRole(listId, userId, poolListQuery);
  if (!role) return sendJson(response, { error: "You must be a member of this list to vote" }, 403);

  const { rows: itemRows } = await pool.query(
    "select id::text as id from list_items where id = $1 and list_id = $2 limit 1",
    [itemId, listId],
  );
  if (!itemRows[0]) throw new ApiError(404, "List item not found");

  if (request.method === "POST") {
    let voteInput: ReturnType<typeof normalizeListVoteInput>;
    try {
      voteInput = normalizeListVoteInput(await readJson(request, 2_048));
    } catch (error) {
      if (error instanceof ApiError) throw error;
      const message = error instanceof Error ? error.message : "Invalid vote payload";
      return sendJson(response, { error: message }, 400);
    }

    if (voteInput.toggle) {
      const client = await pool.connect();
      let transactionFinished = false;
      try {
        await client.query("begin");
        const deleted = await client.query(
          `delete from list_item_votes
           where list_id = $1 and list_item_id = $2 and user_id = $3
           returning list_item_id`,
          [listId, itemId, userId],
        );
        if (deleted.rows.length === 0) {
          await client.query(
            `insert into list_item_votes (list_id, list_item_id, user_id)
             values ($1, $2, $3)
             on conflict (list_item_id, user_id) do nothing`,
            [listId, itemId, userId],
          );
        }
        const summary = await listItemVoteSummary(
          listId,
          itemId,
          userId,
          (sql, values) => client.query(sql, [...values] as QueryValue[]),
        );
        await client.query("commit");
        transactionFinished = true;
        return sendJson(response, summary);
      } catch (error) {
        if (!transactionFinished) await rollbackQuietly(client);
        throw error;
      } finally {
        client.release();
      }
    }

    await pool.query(
      `insert into list_item_votes (list_id, list_item_id, user_id)
       values ($1, $2, $3)
       on conflict (list_item_id, user_id) do nothing`,
      [listId, itemId, userId],
    );
    const summary = await listItemVoteSummary(listId, itemId, userId, poolListQuery);
    return sendJson(response, summary);
  }

  await pool.query(
    "delete from list_item_votes where list_id = $1 and list_item_id = $2 and user_id = $3",
    [listId, itemId, userId],
  );
  const summary = await listItemVoteSummary(listId, itemId, userId, poolListQuery);
  return sendJson(response, summary);
}

async function handleLists(
  request: IncomingMessage,
  response: ServerResponse,
  listId: string | undefined,
  sub: string | undefined,
  subId: string | undefined,
  userId: string,
): Promise<void> {
  if (request.method === "GET") {
    response.setHeader("Cache-Control", "private, no-store");
    response.setHeader("Vary", "Authorization");
  }

  if (request.method === "GET" && !listId) {
    const rows = await listsForMember(userId, poolListQuery);
    return sendJson(response, rows.map((row) => formatListRow(row)));
  }

  if (request.method === "GET" && listId && !sub) {
    const row = await listForMember(listId, userId, poolListQuery);
    if (!row) throw new ApiError(404, "List not found");
    return sendJson(response, formatListRow(row));
  }

  if (request.method === "POST" && !listId) {
    let create: ReturnType<typeof normalizeListCreate>;
    try {
      create = normalizeListCreate(await readJson(request, listBodyMaxBytes));
    } catch (error) {
      if (error instanceof ApiError) throw error;
      const message = error instanceof Error ? error.message : "Invalid list payload";
      return sendJson(response, { error: message }, 400);
    }

    const client = await pool.connect();
    let transactionFinished = false;
    try {
      await client.query("begin");
      let createdListId: string;
      if (create.id) {
        // Offline-first idempotency: honor the client-supplied uuid, but never
        // let one account claim (or read back) another account's list id.
        const { rows } = await client.query(
          `insert into lists (id, owner_id, title, note)
           values ($1, $2, $3, $4)
           on conflict (id) do nothing
           returning id::text as id`,
          [create.id, userId, create.title, create.note],
        );
        if (rows[0]) {
          createdListId = String(rows[0].id);
        } else {
          const { rows: existing } = await client.query(
            "select id::text as id, owner_id from lists where id = $1",
            [create.id],
          );
          if (!existing[0] || existing[0].owner_id !== userId) {
            throw new ApiError(409, "List id conflict");
          }
          createdListId = String(existing[0].id);
        }
      } else {
        const { rows } = await client.query(
          "insert into lists (owner_id, title, note) values ($1, $2, $3) returning id::text as id",
          [userId, create.title, create.note],
        );
        createdListId = String(rows[0].id);
      }

      await client.query(
        `insert into list_members (list_id, user_id, role)
         values ($1, $2, 'owner')
         on conflict (list_id, user_id) do nothing`,
        [createdListId, userId],
      );

      const created = await listForMember(
        createdListId,
        userId,
        (sql, values) => client.query(sql, [...values] as QueryValue[]),
      );
      if (!created) throw new ApiError(404, "List not found");
      await client.query("commit");
      transactionFinished = true;
      return sendJson(response, formatListRow(created), 201);
    } catch (error) {
      if (!transactionFinished) await rollbackQuietly(client);
      throw error;
    } finally {
      client.release();
    }
  }

  if (request.method === "GET" && listId && sub === "members" && !subId) {
    // Membership is enforced inside the SQL: a member list always includes the
    // viewer themselves, so an empty result means "not a member" (or no list).
    const rows = await listMembersForViewer(listId, userId, poolListQuery);
    if (rows.length === 0) throw new ApiError(404, "List not found");
    return sendJson(response, rows.map((row) => formatListMemberRow(row)));
  }

  if (request.method === "DELETE" && listId && sub === "members" && subId) {
    if (!isUuid(listId)) throw new ApiError(404, "List not found");
    const targetUserId = normalizeListMemberUserId(subId);
    if (!targetUserId) throw new ApiError(404, "List member not found");

    const role = await memberRole(listId, userId, poolListQuery);
    if (!role) throw new ApiError(404, "List not found");
    if (role === "owner") {
      if (targetUserId === userId) {
        return sendJson(response, { error: "Owners cannot leave their own list" }, 409);
      }
    } else if (targetUserId !== userId) {
      // Non-owners may only remove themselves (leave); hide everything else.
      throw new ApiError(404, "List member not found");
    }

    const { rows } = await pool.query(
      `delete from list_members
       where list_id = $1 and user_id = $2 and role <> 'owner'
       returning user_id`,
      [listId, targetUserId],
    );
    if (!rows[0]) throw new ApiError(404, "List member not found");
    return sendJson(response, null, 204);
  }

  if (request.method === "GET" && listId && sub === "share-codes" && !subId) {
    const viewerRole = await memberRole(listId, userId, poolListQuery);
    if (viewerRole !== "owner") throw new ApiError(404, "List not found");
    const rows = await shareCodesForOwner(listId, userId, poolListQuery);
    return sendJson(response, rows.map((row) => formatShareCodeRow(row)));
  }

  if (request.method === "DELETE" && listId && sub === "share-codes" && subId) {
    if (!isUuid(listId)) throw new ApiError(404, "List not found");
    const code = normalizeListShareCode(subId);
    if (!code) throw new ApiError(404, "Share code not found");

    const role = await memberRole(listId, userId, poolListQuery);
    if (role !== "owner") throw new ApiError(404, "List not found");

    // Revoking deletes the code; members who already joined keep membership.
    const { rows } = await pool.query(
      "delete from list_share_codes where list_id = $1 and code = $2 returning code",
      [listId, code],
    );
    if (!rows[0]) throw new ApiError(404, "Share code not found");
    return sendJson(response, null, 204);
  }

  if (request.method === "POST" && listId && sub === "items" && !subId) {
    if (!isUuid(listId)) throw new ApiError(404, "List not found");
    let item: ReturnType<typeof normalizeListItemCreate>;
    try {
      item = normalizeListItemCreate(await readJson(request, listBodyMaxBytes));
    } catch (error) {
      if (error instanceof ApiError) throw error;
      const message = error instanceof Error ? error.message : "Invalid list item payload";
      return sendJson(response, { error: message }, 400);
    }

    const client = await pool.connect();
    let transactionFinished = false;
    try {
      await client.query("begin");
      const role = await memberRole(
        listId,
        userId,
        (sql, values) => client.query(sql, [...values] as QueryValue[]),
      );
      if (!role) throw new ApiError(404, "List not found");
      if (role === "viewer") {
        await client.query("rollback");
        transactionFinished = true;
        return sendJson(response, { error: "Viewers cannot add to this list" }, 403);
      }

      const { rows: countRows } = await client.query(
        "select count(*)::int as item_count from list_items where list_id = $1",
        [listId],
      );
      const itemCount = Number(asObject(countRows[0]).item_count);
      if (itemCount >= listMaxItems) {
        throw new ApiError(409, `Lists are limited to ${listMaxItems} items`);
      }

      const { rows } = await client.query(
        `insert into list_items (list_id, added_by, payload, normalized_place_key)
         values ($1, $2, $3, $4)
         returning id::text as id, payload, added_by, normalized_place_key, created_at`,
        [listId, userId, JSON.stringify(item.payload), item.normalizedPlaceKey],
      );
      await client.query("update lists set updated_at = now() where id = $1", [listId]);
      let coSaverUserIds: string[] = [userId];
      if (item.normalizedPlaceKey) {
        const { rows: overlapRows } = await client.query(
          `select distinct added_by
           from list_items
           where list_id = $1 and normalized_place_key = $2 and added_by is not null
           order by added_by`,
          [listId, item.normalizedPlaceKey],
        );
        coSaverUserIds = overlapRows
          .map((row) => (typeof row.added_by === "string" ? row.added_by : ""))
          .filter(Boolean);
      }
      const responseBody = formatListItemRow(asObject(rows[0]), {
        normalizedPlaceKey: item.normalizedPlaceKey,
        overlapCount: coSaverUserIds.length,
        coSaverUserIds,
        isOverlapping: coSaverUserIds.length >= 2,
        voteCount: 0,
        viewerVoted: false,
      });
      await client.query("commit");
      transactionFinished = true;
      return sendJson(response, responseBody, 201);
    } catch (error) {
      if (!transactionFinished) await rollbackQuietly(client);
      throw error;
    } finally {
      client.release();
    }
  }

  if (request.method === "DELETE" && listId && sub === "items" && subId) {
    if (!isUuid(listId)) throw new ApiError(404, "List not found");
    const itemId = normalizeListItemId(subId);
    if (!itemId) throw new ApiError(404, "List item not found");

    const role = await memberRole(listId, userId, poolListQuery);
    if (!role) return sendJson(response, { error: "Not a member of this list" }, 403);

    const { rows: existing } = await pool.query(
      "select id::text as id, added_by from list_items where id = $1 and list_id = $2 limit 1",
      [itemId, listId],
    );
    if (!existing[0]) throw new ApiError(404, "List item not found");

    const itemAddedBy = typeof existing[0].added_by === "string" ? existing[0].added_by : null;
    if (!canDeleteListItem({ viewerRole: role, viewerUserId: userId, itemAddedBy })) {
      return sendJson(response, { error: "Only the list owner or item author can delete this item" }, 403);
    }

    await pool.query("delete from list_items where id = $1 and list_id = $2", [itemId, listId]);
    await pool.query("update lists set updated_at = now() where id = $1", [listId]);
    return sendJson(response, null, 204);
  }

  if (request.method === "POST" && listId && sub === "clone-to-my-map" && !subId) {
    if (!isUuid(listId)) throw new ApiError(404, "List not found");
    let cloneInput: ReturnType<typeof normalizeListCloneInput>;
    try {
      cloneInput = normalizeListCloneInput(await readJson(request, listBodyMaxBytes));
    } catch (error) {
      if (error instanceof ApiError) throw error;
      const message = error instanceof Error ? error.message : "Invalid clone payload";
      return sendJson(response, { error: message }, 400);
    }

    const role = await memberRole(listId, userId, poolListQuery);
    if (!role) return sendJson(response, { error: "Not a member of this list" }, 403);

    const { rows: itemRows } = cloneInput.itemIds
      ? await pool.query(
          `select
             li.id::text as id,
             li.payload,
             src.provider_place_id as source_provider_place_id,
             src.provider_map_url as source_provider_map_url
           from list_items li
           left join places src
             on src.user_id = li.added_by
            and (li.payload->>'sourceID') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
            and src.id = (li.payload->>'sourceID')::uuid
           where li.list_id = $1 and li.id = any($2::uuid[])
           order by li.created_at, li.id`,
          [listId, cloneInput.itemIds],
        )
      : await pool.query(
          `select
             li.id::text as id,
             li.payload,
             src.provider_place_id as source_provider_place_id,
             src.provider_map_url as source_provider_map_url
           from list_items li
           left join places src
             on src.user_id = li.added_by
            and (li.payload->>'sourceID') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
            and src.id = (li.payload->>'sourceID')::uuid
           where li.list_id = $1
           order by li.created_at, li.id`,
          [listId],
        );

    const candidates = itemRows
      .map((row) => listItemPayloadToPlaceCandidate(row.payload, {
        sourceProviderPlaceId: typeof row.source_provider_place_id === "string" ? row.source_provider_place_id : null,
        sourceProviderMapUrl: typeof row.source_provider_map_url === "string" ? row.source_provider_map_url : null,
      }))
      .filter((place): place is JsonBody => place !== null);
    if (candidates.length === 0) {
      return sendJson(response, { error: "No valid places to clone from list" }, 400);
    }
    return await saveClipListPlaces(
      response,
      userId,
      candidates,
      { listId },
      { parkOverCap: true, listId },
    );
  }

  if (request.method === "POST" && listId && sub === "share-codes" && !subId) {
    if (!isUuid(listId)) throw new ApiError(404, "List not found");
    let create: ReturnType<typeof normalizeShareCodeCreate>;
    try {
      create = normalizeShareCodeCreate(await readJson(request, listBodyMaxBytes));
    } catch (error) {
      if (error instanceof ApiError) throw error;
      const message = error instanceof Error ? error.message : "Invalid share code payload";
      return sendJson(response, { error: message }, 400);
    }

    const role = await memberRole(listId, userId, poolListQuery);
    if (role !== "owner") throw new ApiError(404, "List not found");

    const code = await uniqueListShareCode();
    const { rows } = await pool.query(
      `insert into list_share_codes (list_id, code, role, created_by)
       values ($1, $2, $3, $4)
       returning code, role, expires_at`,
      [listId, code, create.role, userId],
    );
    const row = formatDates(asObject(rows[0]));
    return sendJson(response, {
      code: row.code,
      role: row.role,
      url: listShareURL(String(row.code)),
      expires_at: row.expires_at ?? null,
    }, 201);
  }

  return sendJson(response, { error: "Unsupported lists route" }, 405);
}

async function handleListJoins(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported list joins route" }, 405);
  }

  let join: ReturnType<typeof normalizeListJoin>;
  try {
    join = normalizeListJoin(await readJson(request, listBodyMaxBytes));
  } catch (error) {
    if (error instanceof ApiError) throw error;
    const message = error instanceof Error ? error.message : "Invalid list join payload";
    return sendJson(response, { error: message }, 400);
  }

  const { rows } = await pool.query(
    `select
       list_id::text as list_id,
       role,
       expires_at,
       (expires_at is null or expires_at > now()) as active
     from list_share_codes
     where code = $1
     limit 1`,
    [join.code],
  );
  if (!rows[0]) throw new ApiError(404, "List link not found");
  const shareCode = asObject(rows[0]);
  if (shareCode.active !== true) throw new ApiError(410, "List link expired");

  const listId = String(shareCode.list_id);
  await pool.query(
    `insert into list_members (list_id, user_id, role)
     values ($1, $2, $3)
     on conflict (list_id, user_id) do update set role = case
       when list_members.role = 'owner' then 'owner'
       when excluded.role = 'editor' then 'editor'
       else list_members.role
     end`,
    [listId, userId, shareCode.role],
  );

  const row = await listForMember(listId, userId, poolListQuery);
  if (!row) throw new ApiError(404, "List not found");
  return sendJson(response, formatListRow(row));
}

async function handleMyReferral(
  request: IncomingMessage,
  response: ServerResponse,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") {
    return sendJson(response, { error: "Unsupported referral route" }, 405);
  }
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("Vary", "Authorization");

  const { rows } = await pool.query("select referral_code from profiles where id = $1", [userId]);
  let code = stringValue(rows[0]?.referral_code);

  for (let attempt = 0; attempt < 6 && !code; attempt += 1) {
    const candidate = randomBytes(6).toString("base64url");
    try {
      // Idempotent mint: never overwrite an existing code, even under
      // concurrent requests — the null-guarded update loses harmlessly.
      await pool.query(
        "update profiles set referral_code = $2 where id = $1 and referral_code is null",
        [userId, candidate],
      );
    } catch (error) {
      if (isUniqueViolationError(error)) continue;
      throw error;
    }
    const { rows: refreshed } = await pool.query(
      "select referral_code from profiles where id = $1",
      [userId],
    );
    code = stringValue(refreshed[0]?.referral_code);
  }
  if (!code) throw new ApiError(500, "Could not allocate referral code");

  return sendJson(response, { code, url: referralShareURL(code) });
}

async function uniqueListShareCode(): Promise<string> {
  for (let attempt = 0; attempt < 6; attempt += 1) {
    const code = randomBytes(6).toString("base64url");
    const { rows } = await pool.query("select code from list_share_codes where code = $1", [code]);
    if (!rows[0]) return code;
  }
  throw new ApiError(500, "Could not allocate share code");
}

function isUniqueViolationError(error: unknown): boolean {
  return Boolean(error) && typeof error === "object" && (error as { code?: unknown }).code === "23505";
}

async function handleWorkflows(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
  userId: string,
): Promise<void> {
  if (segments[0] !== "place-recovery") {
    return sendJson(response, { error: "Unsupported workflows route" }, 405);
  }

  const kind = segments[1];
  const id = segments[2];
  const action = segments[3];

  if (kind === "work-orders") {
    if (request.method === "GET" && !id) {
      const { rows } = await pool.query(
        `select *
         from work_orders
         where user_id = $1 and workflow_id = $2
         order by created_at desc
         limit 100`,
        [userId, placeRecoveryWorkflowId],
      );
      return sendJson(response, rows.map((row) => formatDates(row)));
    }

    if (request.method === "POST" && !id) {
      const workOrder = normalizePlaceRecoveryWorkOrderCreate(await readJson(request));
      const client = await pool.connect();
      try {
        const row = await createPlaceRecoveryWorkOrder(client, userId, workOrder);
        return sendJson(response, formatDates(row), 201);
      } finally {
        client.release();
      }
    }

    return sendJson(response, { error: "Unsupported work order route" }, 405);
  }

  if (kind === "clearing-blocks") {
    if (request.method === "GET" && id) {
      const block = await clearingBlockForUser(id, userId);
      const { rows: items } = await pool.query(
        `select receipt_id, receipt_hash, merkle_proof, position, created_at
         from clearing_block_items
         where block_id = $1
         order by position asc`,
        [id],
      );
      return sendJson(response, {
        block: formatDates(block),
        items: items.map((row) => formatDates(row)),
      });
    }

    if (request.method === "GET" && !id) {
      const { rows } = await pool.query(
        `select *
         from clearing_blocks
         where user_id = $1 and chain_namespace = $2
         order by block_number desc
         limit 100`,
        [userId, placeRecoveryWorkflowId],
      );
      return sendJson(response, rows.map((row) => formatDates(row)));
    }

    if (request.method === "POST" && !id) {
      const created = await createClearingBlockForPendingReceipts(userId, await readJson(request));
      return sendJson(response, created, created.created ? 201 : 200);
    }

    return sendJson(response, { error: "Unsupported clearing block route" }, 405);
  }

  if (kind === "reputation") {
    if (request.method === "GET" && id === "summary") {
      const { rows } = await pool.query(
        `select
           workflow_version,
           source_type,
           operator_id,
           model_provenance_bucket,
           policy_version,
           run_count,
           operational_success_count,
           technical_failure_count,
           confirmed_count,
           edited_count,
           rejected_count,
           source_only_count,
           refund_count,
           median_latency_ms,
           user_decision_coverage,
           operational_success_rate,
           confirmation_rate,
           edit_rate,
           rejection_rate,
           technical_failure_rate,
           created_at
         from workflow_reputation_snapshots
         where requester_id = $1 and workflow_id = $2 and is_current = true
         order by source_type, operator_id, model_provenance_bucket`,
        [userId, placeRecoveryWorkflowId],
      );
      return sendJson(response, rows.map((row) => formatDates(asObject(row))));
    }
    return sendJson(response, { error: "Unsupported reputation route" }, 405);
  }

  if (kind !== "runs") {
    return sendJson(response, { error: "Unsupported workflows route" }, 405);
  }

  const runId = id;

  if (request.method === "GET" && runId === "summary") {
    const { rows } = await pool.query(
      `select
         count(*)::int as total_runs,
         count(*) filter (where source_url ilike '%instagram.com/reel%')::int as instagram_reels,
         count(*) filter (where source_url is not null)::int as source_url_runs,
         count(*) filter (where exists (
           select 1 from workflow_receipts wr
           where wr.run_id = workflow_runs.id and wr.receipt_type = 'analysis' and wr.is_current = true
         ))::int as runs_with_current_analysis_receipt,
         count(*) filter (where exists (
           select 1 from workflow_receipts wr
           where wr.run_id = workflow_runs.id and wr.receipt_type = 'decision'
         ))::int as runs_with_decision_receipt,
         count(*) filter (where result_type = 'technical_failure')::int as technical_failure_runs,
         count(*) filter (where credit_settlement = 'pending')::int as unsettled_runs,
         count(*) filter (where status = 'completed')::int as completed_runs,
         count(*) filter (where status = 'failed')::int as failed_runs,
         count(*) filter (where status = 'needs_review')::int as needs_review_runs
       from workflow_runs
       where user_id = $1 and workflow_id = $2`,
      [userId, placeRecoveryWorkflowId],
    );
    const { rows: receiptRows } = await pool.query(
      `with receipt_counts as (
         select
           count(*)::int as total_receipts,
           count(*) filter (where receipt_type = 'analysis')::int as analysis_receipts,
           count(*) filter (where receipt_type = 'decision')::int as decision_receipts,
           count(*) filter (where user_feedback_action is not null)::int as user_feedback_receipts
         from workflow_receipts wr
         join workflow_runs r on r.id = wr.run_id
         where r.user_id = $1 and wr.workflow_id = $2
       ), conflicts as (
         select count(*)::int as analysis_receipt_duplicates_or_conflicts
         from (
           select wr.run_id, wr.attempt_no
           from workflow_receipts wr
           join workflow_runs r on r.id = wr.run_id
           where r.user_id = $1 and wr.workflow_id = $2 and wr.receipt_type = 'analysis'
           group by wr.run_id, wr.attempt_no
           having count(*) filter (where wr.is_current) > 1 or count(distinct wr.output_hash) > 1
         ) grouped
       ), coverage as (
         select coalesce(
           count(*) filter (where r.result_type <> 'technical_failure' and exists (
             select 1 from workflow_receipts wr
             where wr.run_id = r.id
               and wr.receipt_type = 'decision'
               and wr.is_current = true
               and wr.attempt_no = r.current_attempt_no
           ))::double precision
           / nullif(count(*) filter (where r.result_type <> 'technical_failure'), 0),
           0
         ) as user_decision_coverage
         from workflow_runs r
         where r.user_id = $1 and r.workflow_id = $2
       )
       select * from receipt_counts cross join conflicts cross join coverage`,
      [userId, placeRecoveryWorkflowId],
    );
    return sendJson(response, {
      runs: asObject(rows[0]),
      receipts: asObject(receiptRows[0]),
    });
  }

  if (request.method === "GET" && !runId) {
    const { rows } = await pool.query(
      `select *
       from workflow_runs
       where user_id = $1 and workflow_id = $2
       order by created_at desc
       limit 100`,
      [userId, placeRecoveryWorkflowId],
    );
    return sendJson(response, rows.map((row) => formatDates(row)));
  }

  if (request.method === "POST" && !runId) {
    const body = await readJson(request);
    const run = normalizePlaceRecoveryRunCreate(body);
    const workOrder = normalizePlaceRecoveryWorkOrderCreate({
      ...body,
      source_url: run.sourceUrl,
      source_type: run.sourceType,
      credit_reserved: run.creditReserved,
    });
    const client = await pool.connect();
    try {
      await client.query("begin");
      const workOrderId = run.workOrderId
        ? await ensureWorkOrderOwner(run.workOrderId, userId, client)
        : String((await createPlaceRecoveryWorkOrder(client, userId, workOrder)).id);
      const insert = buildInsert("workflow_runs", {
        work_order_id: workOrderId,
        workflow_id: run.workflowId,
        listing_id: run.listingId,
        user_id: userId,
        source_url: run.sourceUrl ?? null,
        source_type: run.sourceType,
        status: "queued",
        current_attempt_no: 1,
        credit_reserved: run.creditReserved,
        credit_settlement: "pending",
      }, workflowRunFields);
      const { rows } = await client.query(`${insert.sql} returning *`, insert.values);
      const created = asObject(rows[0]);
      await client.query("update work_orders set status = 'running' where id = $1 and user_id = $2", [workOrderId, userId]);
      await insertCreditLedger(client, {
        run_id: String(created.id),
        user_id: userId,
        attempt_no: 1,
        settlement_key: "reserve",
        delta: -run.creditReserved,
        reason: "reserve",
        settlement: "pending",
      });
      await client.query("commit");
      return sendJson(response, formatDates(created), 201);
    } catch (error) {
      await client.query("rollback");
      throw error;
    } finally {
      client.release();
    }
  }

  if (!runId) return sendJson(response, { error: "Workflow run is required" }, 400);
  if (!isUuid(runId)) return sendJson(response, { error: "Workflow run id must be a UUID" }, 400);
  await ensureWorkflowRunOwner(runId, userId);

  if (request.method === "GET" && action === "receipts") {
    const { rows } = await pool.query(
      `select
         wr.id,
         wr.run_id,
         wr.workflow_id,
         wr.workflow_version,
         wr.receipt_type,
         wr.attempt_no,
         wr.result_revision,
         wr.supersedes_receipt_id,
         wr.is_current,
         wr.failure_code,
         wr.failed_step,
         wr.retryable,
         wr.job_id,
         wr.agent_id,
         wr.operator_id,
         wr.model_provenance_bucket,
         wr.input_hash,
         wr.output_hash,
         wr.latency_ms,
         wr.user_feedback_action,
         wr.verdict,
         wr.settlement,
         wr.evaluator_summary,
         wr.evidence_refs,
         wr.candidate_refs,
         wr.receipt_hash,
         wr.anchor_status,
         wr.created_at
       from workflow_receipts wr
       join workflow_runs r on r.id = wr.run_id
       where wr.run_id = $1
         and r.user_id = $2
         and wr.workflow_id = $3
       order by wr.attempt_no asc, wr.created_at asc, wr.id asc`,
      [runId, userId, placeRecoveryWorkflowId],
    );
    return sendJson(response, rows.map(workflowReceiptResponse));
  }

  if (request.method === "POST" && action === "result") {
    const result = normalizePlaceRecoveryWorkerResult(await readJson(request));
    const recorded = await recordPlaceRecoveryResult(runId, userId, result);
    return sendJson(response, recorded, recorded.created ? 201 : 200);
  }

  if (request.method === "POST" && action === "decision") {
    const decision = normalizeUserDecision(await readJson(request), runId);
    const recorded = await recordPlaceRecoveryDecision(runId, userId, decision);
    return sendJson(response, recorded, recorded.created ? 201 : 200);
  }

  return sendJson(response, { error: "Unsupported workflow run route" }, 405);
}

async function handleSocialSignals(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method !== "GET") return sendJson(response, { error: "Unsupported social signals route" }, 405);

  const lens = parseLens(url.searchParams.get("lens"), "forYou");
  const limit = clampLimit(url.searchParams.get("limit"));
  const signals: JsonBody[] = [];

  try {
    if (lens === "forYou" || lens === "friends") {
      signals.push(...await friendSignalPlaces(userId, limit));
    }
    if (lens === "forYou" || lens === "trending") {
      signals.push(...await trendingSignalPlaces(userId, limit));
    }
    if (lens === "forYou") {
      signals.push(...await communityRecommendationPlaces(userId, limit));
    }
  } catch (error) {
    if (isMissingRelationError(error)) {
      console.warn("Social signal schema is missing; returning empty signals until migrations run.");
      return sendJson(response, []);
    }
    throw error;
  }

  const seenPlaceIds = new Set<unknown>();
  const uniqueSignals = signals.filter((signal) => {
    const id = signal.id;
    if (seenPlaceIds.has(id)) return false;
    seenPlaceIds.add(id);
    return true;
  });
  return sendJson(response, uniqueSignals.slice(0, limit));
}

async function handleReferrals(
  request: IncomingMessage,
  response: ServerResponse,
  referralCode: string | undefined,
  url: URL,
): Promise<void> {
  if (request.method !== "GET") return sendJson(response, { error: "Unsupported referrals route" }, 405);

  const code = referralCode ?? url.searchParams.get("code") ?? undefined;
  const handle = url.searchParams.get("handle") ?? undefined;
  const profile = await referralProfile(code, handle);
  const profileId = stringValue(profile.id);
  if (!profileId) throw new ApiError(404, "Referral profile not found");
  const featuredPlaces = await referralFeaturedPlaces(profileId, stringValue(profile.referral_code) ?? code ?? "");

  return sendJson(response, {
    referrerId: profileId,
    handle: stringValue(profile.handle) ?? "",
    displayName: displayName(profile),
    referralCode: stringValue(profile.referral_code) ?? "",
    lens: "friends",
    avatarUrl: profile.avatar_url ?? null,
    trustedGuideCount: profile.trusted_guide_count ?? 0,
    featuredPlaces,
  });
}

async function handleMemory(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
  url: URL,
  userId: string,
): Promise<void> {
  const [kind, id] = segments;

  if (kind === "duplicate-audit" && request.method === "GET") {
    const { rows } = await pool.query("select pc.*, c.source_url from place_candidates pc join captures c on c.id=pc.capture_id where c.user_id=$1 order by pc.created_at, pc.id", [userId]);
    const places = await pool.query("select id, name, address, latitude, longitude from places where user_id=$1", [userId]);
    return sendJson(response, { groups: duplicateCandidateGroups(rows, places.rows) });
  }
  if (kind === "captures" && id && segments[2] === "search-recovery") {
    return await handleCaptureSearchRecovery(request, response, id, userId);
  }
  if (kind === "captures") return await handleMemoryCaptures(request, response, id, userId);
  if (kind === "candidates") return await handleMemoryCandidates(request, response, id, url, userId);
  if (kind === "decisions") return await handleMemoryDecisions(request, response, url, userId);
  if (kind === "recommendations") return await handleMemoryRecommendations(request, response, id, userId);

  return sendJson(response, { error: "Unsupported memory route" }, 405);
}

async function handleCaptureSearchRecovery(
  request: IncomingMessage,
  response: ServerResponse,
  captureId: string,
  userId: string,
): Promise<void> {
  if (request.method !== "POST") {
    return sendJson(response, { error: "Unsupported capture search recovery route" }, 405);
  }

  await ensureCaptureOwner(captureId, userId);
  const body = await readJson(request);
  const requestedQueries = stringArray(body.queries);
  const maxQueries = typeof body.max_queries === "number" ? Math.max(1, Math.min(6, body.max_queries)) : undefined;
  if (body.workflow_run_id !== undefined && typeof body.workflow_run_id !== "string") {
    return sendJson(response, { error: "workflow_run_id must be a string" }, 400);
  }
  const workflowRunId = stringValue(body.workflow_run_id);
  if (workflowRunId) await ensureWorkflowRunOwner(workflowRunId, userId);

  const { rows } = await pool.query("select *, md5(jsonb_build_array(source_url,raw_text,source_resolution->'captured_text_v1')::text) as intelligence_stamp from captures where id = $1 and user_id = $2", [captureId, userId]);
  const capture = asObject(rows[0]);

  if(body.include_media_evidence !== undefined && typeof body.include_media_evidence !== "boolean") throw new ApiError(400,"include_media_evidence must be a boolean");
  const requestedAnalysis=requestAnalysisId(request,body);
  if (body.explicit_retry !== undefined && typeof body.explicit_retry !== "boolean") throw new ApiError(400, "explicit_retry must be a boolean");
  if (body.explicit_retry === true && !requestedAnalysis) throw new ApiError(400, "explicit_retry requires an analysis ID");
  if(requestedAnalysis) await analysisUsageStore.owner(userId,requestedAnalysis);
  const input={sourceUrl:stringValue(capture.source_url),rawText:stringValue(capture.raw_text),semanticSourceText:capturedSourceTexts(capture).join("\n\n") || null,title:stringValue(capture.title),suggestedSearchQueries:requestedQueries,maxQueries,includeMediaEvidence:body.include_media_evidence !== false,semanticAnalysisVersion:"grounded-caption-v2",videoAnalysisVersion:process.env.SAVE_ENABLE_VIDEO_VENUE_ANALYSIS === "true" ? "frames-v1" : null};
  const result=await runAnalysisRecovery(pool,userId,captureId,{...input,workflowRunId,...(body.explicit_retry === true ? { retryAnalysisId: requestedAnalysis } : {})},async()=>{
    const aid=requestedAnalysis ?? await analysisUsageStore.start(userId,randomUUID(),false);
    let completed=false;
    let investigatingVersion:string|undefined;
    try {
      return await withAnalysisUsage(analysisUsageStore,userId,aid,async()=>{
        const investigating=await pool.query("update captures set status='investigating' where id=$1 and user_id=$2 returning updated_at::text as version",[captureId,userId]);
        if(!investigating.rows[0]) throw new ApiError(404,"Capture not found");
        investigatingVersion=investigating.rows[0].version;
        const intelligence = new LinkPlaceIntelligence(pool).extractionCache(userId,captureId,input.sourceUrl,String(capture.intelligence_stamp));
        let extractionCacheHits = 0, correctionsApplied = 0;
        const recovery=await runSourceSearchRecovery(input,undefined,undefined,{
          persistedSourceResolution:capture.source_resolution,includeMediaEvidence:input.includeMediaEvidence,
          semanticAnalyzer: async (source, context) => {
            const layeredCache = composeLayeredExtractionCache({
              ownerCache: intelligence.cache,
              publicCache: publicUrlExtractionCache,
              provenance: context?.provenance ?? { kind: "owner_private" },
            });
            const semantic = await analyzeSocialCaption(source, {
              cache: layeredCache,
              search: costOptimizedPlaceSearch,
              onCacheUsage: event => { if (event.status === "hit") extractionCacheHits += 1; },
            });
            if (semantic.status === "analysis_pending") return semantic;
            const feedback = await intelligence.feedback(semantic).catch(() => ({result:semantic,applied:0}));
            correctionsApplied += feedback.applied;
            return { ...feedback.result, extractionKey:intelligence.key() };
          },
        });
        const client=await pool.connect();
        const createdCandidates:JsonBody[]=[];
        const persistedSuccessorIds:string[]=[];
        const supersededCandidateIds:string[]=[];
        let effectiveWorkflowRunId = workflowRunId;
        const sourceResolution=recovery.sourceResolution ? sourceResolutionResponseBody(recovery.sourceResolution) : null;
        try {
          await client.query("begin");
          await client.query("set local statement_timeout='10s'");
          await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
          const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
          const originalRun = workflowRunId ? await lockedWorkflowRun(client, workflowRunId, userId) : undefined;
          await client.query("select id from captures where id=$1 and user_id=$2 for update",[captureId,userId]);
          const assignedRuns = new Set<string>();
          for(const candidate of recovery.candidates) {
            const workflow = await captureRecoveryWorkflow(client, userId, capture, originalRun, candidate, body.explicit_retry === true, assignedRuns, recovery.errors.length === 0 && recovery.candidates.every(candidate => sameCandidateIdentity(candidate, candidate)));
            const candidateBody = sourceSearchCandidateBody(candidate,captureId,workflow.runId);
            const terminal = workflow.existing.find(row => ["saved", "confirmed", "rejected"].includes(String(row.status)) && sameCandidateIdentity(row, candidateBody));
            if (terminal) candidateBody.workflow_run_id = terminal.workflow_run_id ?? null;
            const prepared = await prepareCandidate(client, candidateBody);
            const insert=buildInsert("place_candidates",prepared.body,placeCandidateFields);
            const row = prepared.existing ?? (await client.query(`${insert.sql} returning *`,insert.values)).rows[0];
            if (!prepared.existing) await intelligence.bindCandidate(client,String(row.id),recovery.semanticInputKey);
            if (["review", "needs_more_evidence", "saved", "confirmed"].includes(row.status)) persistedSuccessorIds.push(String(row.id));
            if (["review", "needs_more_evidence", "source_only"].includes(row.status)) {
              if (row.workflow_run_id) assignedRuns.add(String(row.workflow_run_id));
              if (!createdCandidates.some(candidate => candidate.id === row.id)) createdCandidates.push(formatPlaceCandidate(row));
            }
            if (workflow.resultAttemptNo && workflow.runId) {
              if (!["review", "needs_more_evidence"].includes(row.status)) throw new WorkflowConflictError("Recovery candidate changed; refresh saved places before retrying");
              await recordPlaceRecoveryResult(workflow.runId, userId, normalizePlaceRecoveryWorkerResult({
                result_type: "review_candidate", evidence_tier: "weak",
                attempt_no: workflow.resultAttemptNo, explicit_retry: true,
                candidate_refs: [row.id], evidence_refs: [captureId, row.id],
                idempotency_key: `source-retry:${aid}`, operator_id: "save-backend",
                permission_snapshot: { scopes: ["place_recovery.explicit_retry"] },
              }), client);
            }
          }
          if (createdCandidates.length) {
            const runIds = new Set(createdCandidates.map(candidate => stringValue(candidate.workflow_run_id)));
            effectiveWorkflowRunId = runIds.size === 1 ? [...runIds][0] : undefined;
          }
          if (recovery.candidates.length && recovery.errors.length === 0) supersededCandidateIds.push(...await supersedeSourceOnlyCandidates(client, captureId, body.explicit_retry === true ? persistedSuccessorIds : undefined));
          if (recovery.semanticStatus === "no_place_evidence" && recovery.errors.length === 0) await completeEmptySourceAnalysis(client, captureId, workflowRunId);
          await client.query("insert into analysis_captures(analysis_id,capture_id,user_id) values($1,$2,$3) on conflict do nothing",[aid,captureId,userId]);
          await client.query("update captures set status='review',source_resolution=case when $3::jsonb is null then source_resolution else coalesce(source_resolution,'{}'::jsonb) || $3::jsonb end,updated_at=now() where id=$1 and user_id=$2",[captureId,userId,sourceResolution?JSON.stringify(sourceResolution):null]);
          await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
          await client.query("commit");
        } catch(error) { await client.query("rollback"); throw error; } finally { client.release(); }
        if(!requestedAnalysis) await analysisUsageStore.finish(userId,aid,recovery.receipt.failureReason?.kind === "provider_failure" ? "failed" : recovery.candidates.length ? "review_candidate":"source_only",[captureId]);
        completed=true;
        return {source_intelligence:{extraction_cache_hits:extractionCacheHits,corrections_applied:correctionsApplied},capture_id:captureId,analysis_id:aid,workflow_run_id:effectiveWorkflowRunId ?? null,queries:recovery.queries,search_results:recovery.searchResults,created_candidates:createdCandidates,superseded_candidate_ids:supersededCandidateIds,media_evidence:recovery.mediaEvidence,source_resolution:sourceResolution,errors:recovery.errors,receipt:recovery.receipt};
      });
    } finally {
      if(!completed && investigatingVersion) {
        // Restore only this attempt's state; a newer recovery or user edit wins.
        const priorStatus=capture.status === "investigating" ? "review" : capture.status;
        await pool.query("update captures set status=$3 where id=$1 and user_id=$2 and status='investigating' and updated_at=$4::timestamptz",[captureId,userId,priorStatus,investigatingVersion]).catch(()=>{});
      }
      if(!completed && !requestedAnalysis) await analysisUsageStore.finish(userId,aid,"failed",[captureId]).catch(()=>{});
    }
  });
  if(result.reused && requestedAnalysis) {
    await analysisUsageStore.owner(userId,requestedAnalysis);
    await pool.query("insert into analysis_captures(analysis_id,capture_id,user_id) values($1,$2,$3) on conflict do nothing",[requestedAnalysis,captureId,userId]);
    result.reused_from_analysis_id=result.analysis_id;
    result.analysis_id=requestedAnalysis;
  }
  if(result.reused && Array.isArray(result.created_candidates)) {
    // A cached recovery must never resurrect a removed, rejected or confirmed candidate.
    const ids=result.created_candidates.map(row=>asObject(row).id).filter((id):id is string=>typeof id==="string");
    const current=await pool.query("select c.* from place_candidates c join captures s on s.id=c.capture_id where c.capture_id=$1 and s.user_id=$2 and c.id=any($3::uuid[]) and c.status in ('review','needs_more_evidence','source_only')",[captureId,userId,ids]);
    result.created_candidates=current.rows.map(formatPlaceCandidate);
  }
  return sendJson(response,result);
}

// The prior run is locked before its capture. Settled user decisions remain
// immutable; each actionable venue gets its own independently settleable run.
async function captureRecoveryWorkflow(
  client: PoolClient, userId: string, capture: JsonBody, original: JsonBody | undefined,
  candidate: SourceSearchCandidate, explicitRetry: boolean, assignedRuns: Set<string>, completeBatchIdentity: boolean,
): Promise<{ runId?: string; resultAttemptNo?: number; existing: JsonBody[] }> {
  const { rows } = await client.query(
    `select pc.*, wr.status as run_status, wr.credit_settlement as run_settlement,
       wr.result_candidate_refs as run_candidate_refs,
       exists(select 1 from workflow_receipts receipt where receipt.run_id=wr.id
         and receipt.receipt_type='analysis' and receipt.is_current) as has_receipt
     from place_candidates pc left join workflow_runs wr on wr.id=pc.workflow_run_id and wr.user_id=$2
     where pc.capture_id=$1 order by pc.created_at, pc.id`, [capture.id, userId]);
  const unchanged = { runId: original ? String(original.id) : undefined, existing: rows };
  if (!original || (!explicitRetry && original.credit_settlement === "pending" && !["completed", "failed"].includes(String(original.status)))) return unchanged;
  if (rows.some(row => ["saved", "confirmed", "rejected"].includes(row.status) && sameCandidateIdentity(row, candidate))) return unchanged;
  if (!explicitRetry) throw new WorkflowConflictError("A settled workflow requires an explicit source retry");
  if (!rows.some(row => row.workflow_run_id === original.id)) throw new WorkflowConflictError("Workflow does not belong to this capture");
  const compatible = rows.find(row =>
    ["review", "needs_more_evidence"].includes(row.status) && row.run_settlement === "pending"
    && row.run_status === "needs_review" && row.has_receipt
    && Array.isArray(row.run_candidate_refs) && row.run_candidate_refs.length === 1 && row.run_candidate_refs[0] === row.id
    && sameCandidateIdentity(row, candidate));
  const reusable = compatible ? String(compatible.workflow_run_id) : undefined;
  if (reusable) {
    const run = await lockedWorkflowRun(client, reusable, userId);
    if (run.credit_settlement === "pending" && run.status === "needs_review") return { ...unchanged, runId: reusable };
    throw new WorkflowConflictError("Recovery candidate changed; refresh the saved place state before retrying");
  }
  if (original.credit_settlement === "pending" && !assignedRuns.has(String(original.id))) {
    const receipt = await currentAnalysisReceipt(client, String(original.id));
    const originalCandidates = rows.filter(row => row.workflow_run_id === original.id);
    // Spend the existing reservation on the first venue through the supported
    // next-attempt transition; keep the earlier source-only receipt as history.
    if ((original.result_type === "source_only_clue" || !receipt)
      && originalCandidates.length > 0 && originalCandidates.every(isGenericSourceOnlyCandidate)
      && completeBatchIdentity && rows.every(row => ["source_only", "rejected"].includes(row.status))) {
      return { ...unchanged, resultAttemptNo: receipt ? Number(receipt.attempt_no) + 1 : Number(original.current_attempt_no) };
    }
  }
  const input = { source_url: capture.source_url ?? undefined, source_type: capture.source_type,
    input_ref: capture.id, credit_reserved: original.credit_reserved,
    budget_policy: { credit_reserved: original.credit_reserved, retry_of_run_id: original.id } };
  const run = normalizePlaceRecoveryRunCreate(input);
  const order = await createPlaceRecoveryWorkOrder(client, userId, normalizePlaceRecoveryWorkOrderCreate(input));
  const insert = buildInsert("workflow_runs", {
    work_order_id: order.id, workflow_id: run.workflowId, listing_id: run.listingId, user_id: userId,
    source_url: run.sourceUrl ?? null, source_type: run.sourceType, status: "queued",
    current_attempt_no: 1, credit_reserved: run.creditReserved, credit_settlement: "pending",
  }, workflowRunFields);
  const created = (await client.query(`${insert.sql} returning *`, insert.values)).rows[0];
  await client.query("update work_orders set status='running' where id=$1 and user_id=$2", [order.id, userId]);
  await insertCreditLedger(client, { run_id: created.id, user_id: userId, attempt_no: 1,
    settlement_key: "reserve", delta: -run.creditReserved, reason: "reserve", settlement: "pending" });
  return { runId: String(created.id), resultAttemptNo: 1, existing: rows };
}

async function handleMemoryCaptures(
  request: IncomingMessage,
  response: ServerResponse,
  captureId: string | undefined,
  userId: string,
): Promise<void> {
  if (request.method === "GET" && !captureId) {
    const { rows } = await pool.query(
      "select * from captures where user_id = $1 order by created_at desc",
      [userId],
    );
    return sendJson(response, rows.map(formatCapture));
  }

  if (request.method === "GET" && captureId) {
    const { rows } = await pool.query(
      "select * from captures where id = $1 and user_id = $2",
      [captureId, userId],
    );
    if (!rows[0]) return sendJson(response, { error: "Capture not found" }, 404);
    return sendJson(response, formatCapture(rows[0]));
  }

  if (request.method === "POST" && !captureId) {
    const body = withOwner(await readJson(request), userId);
    const aid=requestAnalysisId(request,body);
    const insert = buildInsert("captures", body, [...captureFields, "user_id"]);
    const client = await pool.connect();
    try {
      await client.query("begin");
      await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
      const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
      if(aid) await analysisUsageStore.owner(userId,aid,client);
      const reused = await reuseCapture(client, userId, body);
      const rows = reused ? [reused] : (await client.query(`${insert.sql} returning *`, insert.values)).rows;
      if (!reused) rows[0] = await recordCapturedSourceText(client, rows[0], body.raw_text);
      if(aid) await client.query("insert into analysis_captures(analysis_id,capture_id,user_id) values($1,$2,$3) on conflict do nothing",[aid,rows[0].id,userId]);
      await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
      await client.query("commit");
      return sendJson(response, formatCapture(rows[0]), 201);
    } catch(error) { await client.query("rollback"); throw error; }
    finally { client.release(); }
  }

  if (request.method === "PATCH" && captureId) {
    const body = writableFields(await readJson(request), ["id", "user_id", "created_at", "updated_at"]);
    const update = buildUpdate("captures", body, captureFields);
    if (!update) return sendJson(response, { error: "No writable fields" }, 400);

    const values = [...update.values, captureId, userId];
    const { rows } = await pool.query(
      `${update.sql} where id = $${values.length - 1} and user_id = $${values.length} returning *`,
      values,
    );
    if (!rows[0]) return sendJson(response, { error: "Capture not found" }, 404);
    return sendJson(response, formatCapture(rows[0]));
  }

  return sendJson(response, { error: "Unsupported memory captures route" }, 405);
}

async function handleMemoryCandidates(
  request: IncomingMessage,
  response: ServerResponse,
  candidateId: string | undefined,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method === "GET" && !candidateId) {
    const captureId = url.searchParams.get("capture_id");
    const where = captureId
      ? "where c.user_id = $1 and pc.capture_id = $2"
      : "where c.user_id = $1";
    const values = captureId ? [userId, captureId] : [userId];
    const { rows } = await pool.query(
      `select pc.*
       from place_candidates pc
       join captures c on c.id = pc.capture_id
       ${where}
       order by pc.created_at desc`,
      values,
    );
    return sendJson(response, rows.map(formatPlaceCandidate));
  }

  if (request.method === "POST" && !candidateId) {
    const body = await readJson(request);
    const captureId = typeof body.capture_id === "string" ? body.capture_id : undefined;
    if (!captureId) return sendJson(response, { error: "capture_id is required" }, 400);
    await ensureCaptureOwner(captureId, userId);
    if (body.workflow_run_id !== undefined && typeof body.workflow_run_id !== "string") {
      return sendJson(response, { error: "workflow_run_id must be a string" }, 400);
    }
    if (body.workflow_run_id) await ensureWorkflowRunOwner(body.workflow_run_id, userId);
    await ensureOwnedPlaceReference(body.place_id, userId);

    const client = await pool.connect();
    try {
      await client.query("begin");
      await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
      const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
      const prepared = await prepareCandidate(client, body);
      const insert = buildInsert("place_candidates", prepared.body, placeCandidateFields);
      const row = prepared.existing ?? (await client.query(`${insert.sql} returning *`, insert.values)).rows[0];
      await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
      await client.query("commit");
      return sendJson(response, formatPlaceCandidate(row), prepared.existing ? 200 : 201);
    } catch (error) { await client.query("rollback"); throw error; }
    finally { client.release(); }
  }

  if (request.method === "PATCH" && candidateId) {
    const body = writableFields(await readJson(request), ["id", "capture_id", "created_at", "updated_at"]);
    if (body.evidence !== undefined) body.evidence = externalCandidateEvidence(body.evidence);
    await ensureOwnedPlaceReference(body.place_id, userId);
    const update = buildUpdate("place_candidates", body, placeCandidateFields);
    if (!update) return sendJson(response, { error: "No writable fields" }, 400);

    const values = [...update.values, candidateId, userId];
    const client = await pool.connect();
    try {
      await client.query("begin");
      await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
      const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
      await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [`candidate-decision:${userId}`]);
      const { rows } = await client.query(
        `${update.sql}
         from captures c
         where place_candidates.capture_id = c.id
           and place_candidates.id = $${values.length - 1}
           and c.user_id = $${values.length}
         returning place_candidates.*`, values,
      );
      if (!rows[0]) throw new ApiError(404, "Candidate not found");
      if (body.status === "saved" || body.status === "confirmed") await reconcileSavedCandidates(client, userId, candidateId);
      await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
      await client.query("commit");
      return sendJson(response, formatPlaceCandidate(rows[0]));
    } catch (error) { await client.query("rollback"); throw error; }
    finally { client.release(); }
  }

  return sendJson(response, { error: "Unsupported memory candidates route" }, 405);
}

async function handleMemoryDecisions(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method === "GET") {
    const candidateId = url.searchParams.get("candidate_id");
    const where = candidateId
      ? "where c.user_id = $1 and ad.candidate_id = $2"
      : "where c.user_id = $1";
    const values = candidateId ? [userId, candidateId] : [userId];
    const { rows } = await pool.query(
      `select ad.*
       from agent_decisions ad
       join place_candidates pc on pc.id = ad.candidate_id
       join captures c on c.id = pc.capture_id
       ${where}
       order by ad.created_at desc`,
      values,
    );
    return sendJson(response, rows.map(formatAgentDecision));
  }

  if (request.method === "POST") {
    const body = await readJson(request);
    const candidateId = typeof body.candidate_id === "string" ? body.candidate_id : undefined;
    if (!candidateId) return sendJson(response, { error: "candidate_id is required" }, 400);
    await ensureCandidateOwner(candidateId, userId);

    const insert = buildInsert("agent_decisions", body, agentDecisionFields);
    const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
    return sendJson(response, formatAgentDecision(rows[0]), 201);
  }

  return sendJson(response, { error: "Unsupported memory decisions route" }, 405);
}

async function handleMemoryRecommendations(
  request: IncomingMessage,
  response: ServerResponse,
  recommendationSetId: string | undefined,
  userId: string,
): Promise<void> {
  if (request.method === "GET" && !recommendationSetId) {
    const sets = await recommendationSetsForUser(userId);
    return sendJson(response, sets);
  }

  if (request.method === "GET" && recommendationSetId) {
    const sets = await recommendationSetsForUser(userId, recommendationSetId);
    if (!sets[0]) return sendJson(response, { error: "Recommendation not found" }, 404);
    return sendJson(response, sets[0]);
  }

  if (request.method === "POST" && !recommendationSetId) {
    const body = await readJson(request);
    const items = Array.isArray(body.items) ? body.items.map(asObject) : [];
    await ensureOwnedCaptureReference(body.capture_id, userId);
    await ensureOwnedCandidateReferences(items.map((item) => item.place_candidate_id), userId);
    await ensureOwnedPlaceReferences(items.map((item) => item.place_id), userId);

    const client = await pool.connect();
    try {
      await client.query("begin");
      const setBody = withOwner(writableFields(body, ["items"]), userId);
      const setInsert = buildInsert("recommendation_sets", setBody, [...recommendationSetFields, "user_id"]);
      const { rows: setRows } = await client.query(`${setInsert.sql} returning *`, setInsert.values);
      const recommendationSet = setRows[0] as { id: string };

      const itemRows: JsonBody[] = [];
      for (const item of items) {
        const itemBody = { ...writableFields(item, ["recommendation_set_id", "created_at"]), recommendation_set_id: recommendationSet.id };
        const itemInsert = buildInsert("recommendation_items", itemBody, recommendationItemFields);
        const { rows } = await client.query(`${itemInsert.sql} returning *`, itemInsert.values);
        itemRows.push(asObject(rows[0]));
      }

      await client.query("commit");
      return sendJson(response, assembleRecommendationSets(setRows, itemRows)[0], 201);
    } catch (error) {
      await client.query("rollback");
      throw error;
    } finally {
      client.release();
    }
  }

  if (request.method === "PATCH" && recommendationSetId) {
    const body = writableFields(await readJson(request), ["id", "user_id", "items", "created_at", "updated_at"]);
    await ensureOwnedCaptureReference(body.capture_id, userId);
    const update = buildUpdate("recommendation_sets", body, recommendationSetFields);
    if (!update) return sendJson(response, { error: "No writable fields" }, 400);

    const values = [...update.values, recommendationSetId, userId];
    const { rows } = await pool.query(
      `${update.sql} where id = $${values.length - 1} and user_id = $${values.length} returning *`,
      values,
    );
    if (!rows[0]) return sendJson(response, { error: "Recommendation not found" }, 404);

    const sets = await recommendationSetsForUser(userId, recommendationSetId);
    return sendJson(response, sets[0]);
  }

  return sendJson(response, { error: "Unsupported memory recommendations route" }, 405);
}

async function handleAgents(
  request: IncomingMessage,
  response: ServerResponse,
  segments: string[],
  url: URL,
  userId: string,
): Promise<void> {
  const [kind] = segments;

  if (kind === "capabilities") return await handleAgentCapabilities(request, response);
  if (kind === "tool-calls") return await handleAgentToolCalls(request, response, url, userId);

  return sendJson(response, { error: "Unsupported agents route" }, 405);
}

async function handleAgentCapabilities(
  request: IncomingMessage,
  response: ServerResponse,
): Promise<void> {
  if (request.method !== "GET") return sendJson(response, { error: "Unsupported agent capabilities route" }, 405);

  const { rows } = await pool.query(
    "select * from agent_capabilities where enabled = true order by agent_family, vertical, action",
  );
  return sendJson(response, rows.map(formatAgentCapability));
}

async function handleAgentToolCalls(
  request: IncomingMessage,
  response: ServerResponse,
  url: URL,
  userId: string,
): Promise<void> {
  if (request.method === "GET") {
    const capabilityId = url.searchParams.get("capability_id");
    const recommendationSetId = url.searchParams.get("recommendation_set_id");
    const filters = ["user_id = $1"];
    const values: QueryValue[] = [userId];

    if (capabilityId) {
      values.push(capabilityId);
      filters.push(`capability_id = $${values.length}`);
    }

    if (recommendationSetId) {
      values.push(recommendationSetId);
      filters.push(`recommendation_set_id = $${values.length}`);
    }

    const { rows } = await pool.query(
      `select * from agent_tool_calls where ${filters.join(" and ")} order by created_at desc`,
      values,
    );
    return sendJson(response, rows.map(formatAgentToolCall));
  }

  if (request.method === "POST") {
    const body = await readJson(request);
    const capabilityId = typeof body.capability_id === "string" ? body.capability_id : undefined;
    if (!capabilityId) return sendJson(response, { error: "capability_id is required" }, 400);
    await ensureCapabilityEnabled(capabilityId);
    await ensureOwnedCaptureReference(body.capture_id, userId);
    await ensureOwnedRecommendationSetReference(body.recommendation_set_id, userId);

    const callBody = withOwner(body, userId);
    const insert = buildInsert("agent_tool_calls", callBody, [...agentToolCallFields, "user_id"]);
    const { rows } = await pool.query(`${insert.sql} returning *`, insert.values);
    return sendJson(response, formatAgentToolCall(rows[0]), 201);
  }

  return sendJson(response, { error: "Unsupported agent tool calls route" }, 405);
}

async function resolveFollowTarget(followRequest: ReturnType<typeof normalizeFollowRequest>): Promise<JsonBody> {
  if (followRequest.followingId) {
    const { rows } = await pool.query("select * from profiles where id = $1", [followRequest.followingId]);
    if (!rows[0]) throw new ApiError(404, "Profile not found");
    return asObject(rows[0]);
  }

  if (followRequest.handle) {
    const { rows } = await pool.query("select * from profiles where lower(handle) = lower($1)", [followRequest.handle]);
    if (!rows[0]) throw new ApiError(404, "Profile not found");
    return asObject(rows[0]);
  }

  if (followRequest.referralCode) {
    const { rows } = await pool.query("select * from profiles where referral_code = $1", [followRequest.referralCode]);
    if (!rows[0]) throw new ApiError(404, "Profile not found");
    return asObject(rows[0]);
  }

  throw new ApiError(400, "following_id, handle, or referral_code is required");
}

async function referralProfile(code: string | undefined, handle: string | undefined): Promise<JsonBody> {
  if (!code && !handle) throw new ApiError(400, "code or handle is required");

  const filters: string[] = [];
  const values: QueryValue[] = [];
  if (code) {
    values.push(code);
    filters.push(`referral_code = $${values.length}`);
  }
  if (handle) {
    values.push(handle.replace(/^@+/, ""));
    filters.push(`lower(handle) = lower($${values.length})`);
  }

  const { rows } = await pool.query(`select * from profiles where ${filters.join(" or ")} limit 1`, values);
  if (!rows[0]) throw new ApiError(404, "Referral profile not found");
  return asObject(rows[0]);
}

async function friendSignalPlaces(userId: string, limit: number): Promise<JsonBody[]> {
  const { rows } = await pool.query(
    `select
       p.*,
       pv.visibility as social_visibility,
       pv.published_at as social_published_at,
       f.lens as follow_lens,
       actor.id as actor_id,
       actor.display_name as actor_display_name,
       actor.handle as actor_handle,
       actor.referral_code as actor_referral_code
     from follows f
     join profiles actor on actor.id = f.following_id
     join places p on p.user_id = f.following_id
     join place_visibility pv on pv.place_id = p.id
     where f.follower_id = $1
       and p.user_id <> $1
       and pv.allow_friend_signal = true
       and pv.visibility in ('friends', 'public_link', 'public_guide')
       -- Ratings use the revocable Friends projection and save endpoint only.
       -- The legacy save path persists attribution in the recipient's recommender.
       and not exists (select 1 from friend_restaurant_ratings r where r.place_id = p.id)
     order by p.created_at desc
     limit $2`,
    [userId, limit],
  );

  return rows.map((row) => {
    const value = asObject(row);
    const actorName = displayName({
      display_name: value.actor_display_name,
      handle: value.actor_handle,
    });
    return formatSocialPlace(value, {
      kind: "friend_saved",
      lens: parseLens(value.follow_lens, "friends"),
      friendNames: actorName ? [actorName] : [],
      friendCount: 1,
      saveCount: 1,
      trendingRank: null,
      categoryRank: null,
      sourceLabel: actorName,
      referrerId: stringValue(value.actor_id) ?? null,
      referralCode: stringValue(value.actor_referral_code) ?? null,
    });
  });
}

async function trendingSignalPlaces(userId: string, limit: number): Promise<JsonBody[]> {
  const { rows } = await pool.query(
    `select
       p.*,
       pv.visibility as social_visibility,
       pv.published_at as social_published_at,
       pss.lens as signal_lens,
       pss.friend_count,
       pss.save_count,
       pss.category_rank,
       pss.source_label,
       pss.referrer_id,
       pss.referral_code
     from place_social_signals pss
     join places p on p.id = pss.place_id
     join place_visibility pv on pv.place_id = p.id
     where (pss.viewer_user_id = $1 or pss.viewer_user_id is null)
       and pss.signal_type = 'trending'
       and p.user_id <> $1
       and pv.allow_trending_signal = true
       and pv.visibility in ('public_link', 'public_guide')
     order by pss.trending_score desc, pss.created_at desc
     limit $2`,
    [userId, limit],
  );

  return rows.map((row, index) => {
    const value = asObject(row);
    const categoryRank = numberValue(value.category_rank) ?? index + 1;
    return formatSocialPlace(value, {
      kind: "trending",
      lens: parseLens(value.signal_lens, "trending"),
      friendNames: [],
      friendCount: numberValue(value.friend_count) ?? 0,
      saveCount: numberValue(value.save_count) ?? 0,
      trendingRank: categoryRank,
      categoryRank,
      sourceLabel: stringValue(value.source_label) ?? "Trending in Savvy",
      referrerId: stringValue(value.referrer_id) ?? null,
      referralCode: stringValue(value.referral_code) ?? null,
    });
  });
}

async function communityRecommendationPlaces(userId: string, limit: number): Promise<JsonBody[]> {
  const { rows } = await pool.query(
    `select
       p.*,
       pv.visibility as social_visibility,
       pv.published_at as social_published_at,
       owner.display_name as owner_display_name,
       owner.handle as owner_handle
     from places p
     join place_visibility pv on pv.place_id = p.id
     join profiles owner on owner.id = p.user_id
     where pv.visibility = 'public_guide'
       and pv.allow_trending_signal = true
       and p.user_id <> $1
     order by pv.published_at desc nulls last, p.created_at desc
     limit $2`,
    [userId, limit],
  );

  return rows.map((row) => {
    const value = asObject(row);
    const ownerName = displayName({
      display_name: value.owner_display_name,
      handle: value.owner_handle,
    });
    return formatSocialPlace(
      publicRecommendationRow(value),
      communityRecommendationSignal(ownerName, stringValue(value.user_id) ?? null),
    );
  });
}

async function referralFeaturedPlaces(referrerId: string, referralCode: string): Promise<JsonBody[]> {
  const { rows } = await pool.query(
    `select
       p.*,
       pv.visibility as social_visibility,
       pv.published_at as social_published_at,
       owner.display_name as owner_display_name,
       owner.handle as owner_handle
     from places p
     join place_visibility pv on pv.place_id = p.id
     join profiles owner on owner.id = p.user_id
     where p.user_id = $1
       and pv.allow_friend_signal = true
       and pv.visibility in ('public_link', 'public_guide')
     order by p.created_at desc
     limit 6`,
    [referrerId],
  );

  return rows.map((row) => {
    const value = asObject(row);
    const ownerName = displayName({
      display_name: value.owner_display_name,
      handle: value.owner_handle,
    });
    return formatSocialPlace(value, {
      kind: "referral_guide",
      lens: "friends",
      friendNames: [],
      friendCount: 0,
      saveCount: 0,
      trendingRank: null,
      categoryRank: null,
      sourceLabel: ownerName,
      referrerId,
      referralCode,
    });
  });
}

function formatSocialPlace(row: JsonBody, socialSignal: JsonBody): JsonBody {
  return {
    ...formatDates(pickFields(row, [
      "id", "user_id", "name", "address", "latitude", "longitude", "google_place_id",
      "category", "coordinate_system", "location_provider", "provider_place_id",
      "provider_map_url", "google_rating", "google_price_level", "opening_hours",
    ])),
    // Social venue metadata is not the author's private memory. Owner-entered
    // stars are exposed only through the explicitly shared Friends projection.
    status: "wantToGo",
    source_platform: "other",
    created_at: row.social_published_at ?? "1970-01-01T00:00:00Z",
    visibility: stringValue(row.social_visibility) ?? "private",
    social_signal: socialSignal,
  };
}

function formatFollow(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatPublicProfile(row: JsonBody): JsonBody {
  return {
    id: row.id,
    handle: row.handle ?? null,
    display_name: displayName(row),
    avatar_url: row.avatar_url ?? null,
    referral_code: row.referral_code ?? null,
  };
}

function displayName(row: JsonBody): string {
  return stringValue(row.display_name) ?? stringValue(row.handle) ?? "Savvy User";
}

function numberValue(value: unknown): number | undefined {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  return undefined;
}

function clampLimit(value: string | null): number {
  const parsed = value ? Number(value) : 40;
  if (!Number.isFinite(parsed)) return 40;
  return Math.max(1, Math.min(100, Math.trunc(parsed)));
}

function isMissingRelationError(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const value = error as { code?: unknown; message?: unknown };
  return value.code === "42P01" ||
    (typeof value.message === "string" && value.message.includes("does not exist"));
}

function sourceSearchCandidateBody(candidate: SourceSearchCandidate, captureId: string, workflowRunId?: string): JsonBody {
  return buildSourceSearchCandidatePersistenceBody(candidate, captureId, workflowRunId);
}

function stringArray(value: unknown): string[] | undefined {
  if (!Array.isArray(value)) return undefined;
  return value
    .filter((item): item is string => typeof item === "string")
    .map((item) => item.trim())
    .filter(Boolean);
}

function stringValue(value: unknown): string | undefined {
  return typeof value === "string" && value.trim() ? value : undefined;
}

async function ensureCaptureOwner(captureId: string, userId: string): Promise<void> {
  const { rows } = await pool.query("select id from captures where id = $1 and user_id = $2", [captureId, userId]);
  if (!rows[0]) throw new ApiError(404, "Capture not found");
}

async function ensureCandidateOwner(candidateId: string, userId: string): Promise<void> {
  const { rows } = await pool.query(
    `select pc.id
     from place_candidates pc
     join captures c on c.id = pc.capture_id
     where pc.id = $1 and c.user_id = $2`,
    [candidateId, userId],
  );
  if (!rows[0]) throw new ApiError(404, "Candidate not found");
}

async function ownedPlaceForAnalysis(placeId: unknown, userId: string): Promise<JsonBody> {
  if (typeof placeId !== "string") throw new ApiError(400, "place_id must be a string");

  const { rows } = await pool.query(
    "select * from places where id = $1 and user_id = $2 limit 1",
    [placeId, userId],
  );
  if (!rows[0]) throw new ApiError(404, "Place not found");
  return asObject(rows[0]);
}

async function ensureOwnedPlaceReference(placeId: unknown, userId: string): Promise<void> {
  if (placeId === undefined || placeId === null) return;
  if (typeof placeId !== "string") throw new ApiError(400, "place_id must be a string");

  const { rows } = await pool.query("select id from places where id = $1 and user_id = $2", [placeId, userId]);
  if (!rows[0]) throw new ApiError(404, "Place not found");
}

async function ensureOwnedPlaceReferences(placeIds: readonly unknown[], userId: string): Promise<void> {
  const uniqueIds = new Set<string>();
  for (const placeId of placeIds) {
    if (placeId === undefined || placeId === null) continue;
    if (typeof placeId !== "string") throw new ApiError(400, "place_id must be a string");
    uniqueIds.add(placeId.trim().toLowerCase());
  }
  if (uniqueIds.size === 0) return;
  const ids = [...uniqueIds];
  const { rows } = await pool.query(
    "select id from places where user_id = $1 and id = any($2::uuid[])",
    [userId, ids],
  );
  if (rows.length !== ids.length) throw new ApiError(404, "Place not found");
}

async function ensureOwnedCaptureReference(captureId: unknown, userId: string): Promise<void> {
  if (captureId === undefined || captureId === null) return;
  if (typeof captureId !== "string") throw new ApiError(400, "capture_id must be a string");
  await ensureCaptureOwner(captureId, userId);
}

async function ensureOwnedCandidateReferences(candidateIds: readonly unknown[], userId: string): Promise<void> {
  const uniqueIds = new Set<string>();
  for (const candidateId of candidateIds) {
    if (candidateId === undefined || candidateId === null) continue;
    if (typeof candidateId !== "string") throw new ApiError(400, "place_candidate_id must be a string");
    uniqueIds.add(candidateId.trim().toLowerCase());
  }
  if (uniqueIds.size === 0) return;
  const ids = [...uniqueIds];
  const { rows } = await pool.query(
    `select pc.id
     from place_candidates pc
     join captures c on c.id = pc.capture_id
     where c.user_id = $1 and pc.id = any($2::uuid[])`,
    [userId, ids],
  );
  if (rows.length !== ids.length) throw new ApiError(404, "Candidate not found");
}

async function ensureOwnedRecommendationSetReference(recommendationSetId: unknown, userId: string): Promise<void> {
  if (recommendationSetId === undefined || recommendationSetId === null) return;
  if (typeof recommendationSetId !== "string") throw new ApiError(400, "recommendation_set_id must be a string");

  const { rows } = await pool.query("select id from recommendation_sets where id = $1 and user_id = $2", [
    recommendationSetId,
    userId,
  ]);
  if (!rows[0]) throw new ApiError(404, "Recommendation not found");
}

async function createPlaceRecoveryWorkOrder(
  client: PoolClient,
  userId: string,
  workOrder: ReturnType<typeof normalizePlaceRecoveryWorkOrderCreate>,
): Promise<JsonBody> {
  const insert = buildInsert("work_orders", {
    workflow_id: workOrder.workflowId,
    listing_id: workOrder.listingId,
    user_id: userId,
    intent: workOrder.intent,
    input_type: workOrder.inputType,
    input_ref: workOrder.inputRef ?? null,
    source_url: workOrder.sourceUrl ?? null,
    evaluator_policy_id: workOrder.evaluatorPolicyId,
    settlement_mode: workOrder.settlementMode,
    budget_policy: workOrder.budgetPolicy,
    status: "queued",
  }, workOrderFields);
  const { rows } = await client.query(`${insert.sql} returning *`, insert.values);
  return asObject(rows[0]);
}

async function ensureWorkOrderOwner(workOrderId: string, userId: string, client?: PoolClient): Promise<string> {
  const db = client ?? pool;
  const { rows } = await db.query("select id from work_orders where id = $1 and user_id = $2", [workOrderId, userId]);
  if (!rows[0]) throw new ApiError(404, "Work order not found");
  return workOrderId;
}

async function ensureWorkflowRunOwner(runId: string, userId: string): Promise<void> {
  const { rows } = await pool.query("select id from workflow_runs where id = $1 and user_id = $2", [runId, userId]);
  if (!rows[0]) throw new ApiError(404, "Workflow run not found");
}

async function recordPlaceRecoveryResult(
  runId: string,
  userId: string,
  result: PlaceRecoveryWorkerResult,
  transactionClient?: PoolClient,
): Promise<JsonBody & { created: boolean }> {
  const client = transactionClient ?? await pool.connect();
  try {
    if (!transactionClient) await client.query("begin");
    const run = await lockedWorkflowRun(client, runId, userId);
    const currentAttemptNo = Number(run.current_attempt_no ?? 1);
    const attemptNo = result.attemptNo ?? currentAttemptNo;
    const safeResult: PlaceRecoveryWorkerResult = {
      ...result,
      evidenceRefs: safeOpaqueRefs(result.evidenceRefs),
      candidateRefs: safeOpaqueRefs(result.candidateRefs),
      toolTraceRefs: safeOpaqueRefs(result.toolTraceRefs),
      modelProvenance: safeModelProvenance(result.modelProvenance),
      jobId: result.jobId ?? `run:${runId}:attempt:${attemptNo}`,
    };
    await validateResultCandidateRefs(client, runId, userId, safeResult);

    const output = safeResultProjection(safeResult);
    const outputHash = sha256CanonicalJson(output);
    const idempotencyKey = result.idempotencyKey
      ?? `result:${sha256CanonicalJson({ runId, attemptNo, resultRevision: result.resultRevision, outputHash })}`;

    const { rows: replayRows } = await client.query(
      `select *
       from workflow_receipts
       where run_id = $1 and receipt_type = 'analysis' and idempotency_key = $2
       limit 1`,
      [runId, idempotencyKey],
    );
    if (replayRows[0]) {
      const replay = asObject(replayRows[0]);
      const replayAttemptNo = result.attemptNo ?? Number(replay.attempt_no);
      if (stringValue(replay.output_hash) !== outputHash
        || Number(replay.attempt_no) !== replayAttemptNo
        || Number(replay.result_revision) !== result.resultRevision
      ) {
        throw new WorkflowConflictError("Result idempotency key was already used with different identity or output");
      }
      if (!transactionClient) await client.query("commit");
      return {
        created: false,
        run: formatDates(run),
        receipt: workflowReceiptResponse(replay),
      };
    }

    const currentReceipt = await currentAnalysisReceipt(client, runId);
    const plan = planResultTransition({
      currentAttemptNo,
      currentCreditSettlement: parseCreditSettlement(run.credit_settlement),
      requestedAttemptNo: result.attemptNo,
      resultRevision: result.resultRevision,
      idempotencyKey,
      outputHash,
      explicitRetry: result.explicitRetry,
      currentReceipt: currentReceipt ? {
        id: String(currentReceipt.id),
        attemptNo: Number(currentReceipt.attempt_no),
        resultRevision: Number(currentReceipt.result_revision),
        idempotencyKey: String(currentReceipt.idempotency_key),
        outputHash: String(currentReceipt.output_hash),
      } : undefined,
    });
    if (plan.kind === "idempotent") {
      const { rows } = await client.query("select * from workflow_receipts where id = $1", [plan.receiptId]);
      if (!transactionClient) await client.query("commit");
      return { created: false, run: formatDates(run), receipt: workflowReceiptResponse(rows[0]) };
    }

    if (plan.supersedeCurrent && plan.supersedesReceiptId) {
      await client.query(
        "update workflow_receipts set is_current = false where id = $1 and run_id = $2 and receipt_type = 'analysis'",
        [plan.supersedesReceiptId, runId],
      );
    }

    const status = safeResult.technicalFailure ? "failed" : "needs_review";
    await persistWorkflowResultSteps(client, runId, plan.attemptNo, safeResult, outputHash);
    const { rows: updatedRows } = await client.query(
      `update workflow_runs
       set status = $1,
           current_attempt_no = $2,
           result_type = $3,
           confidence = $4,
           evidence_tier = $5,
           result_evidence_refs = $6,
           result_candidate_refs = $7,
           credit_settlement = $8,
           completed_at = case when $1 = 'failed' then now() else null end
       where id = $9 and user_id = $10
       returning *`,
      [
        status,
        plan.attemptNo,
        safeResult.resultType,
        safeResult.confidence,
        safeResult.evidenceTier,
        safeResult.evidenceRefs,
        safeResult.candidateRefs,
        safeResult.technicalFailure ? "refunded" : "pending",
        runId,
        userId,
      ],
    );
    let updatedRun = asObject(updatedRows[0]);
    const receiptDraft = analysisReceiptForResult(safeResult);
    const receiptBody = workflowReceiptBody(runId, receiptDraft, {
      run: updatedRun,
      userId,
      output,
      attemptNo: plan.attemptNo,
      resultRevision: plan.resultRevision,
      idempotencyKey,
      supersedesReceiptId: plan.supersedesReceiptId,
      isCurrent: true,
      outputHash,
      decisionId: undefined,
    });
    const receiptInsert = buildInsert("workflow_receipts", receiptBody, workflowReceiptFields);
    const { rows: receiptRows } = await client.query(`${receiptInsert.sql} returning *`, receiptInsert.values);
    const receipt = asObject(receiptRows[0]);

    if (safeResult.technicalFailure) {
      await insertCreditLedger(client, {
        run_id: runId,
        user_id: userId,
        attempt_no: plan.attemptNo,
        settlement_key: `technical_failure:${plan.attemptNo}`,
        delta: Number(updatedRun.credit_reserved ?? 1),
        reason: "technical_failure",
        settlement: "refunded",
      });
    }

    const { rows: finalRows } = await client.query(
      `update workflow_runs
       set receipt_id = $1
       where id = $2 and user_id = $3
       returning *`,
      [receipt.id, runId, userId],
    );
    updatedRun = asObject(finalRows[0] ?? updatedRun);
    if (updatedRun.work_order_id) {
      await client.query(
        "update work_orders set status = $1 where id = $2 and user_id = $3",
        [status, updatedRun.work_order_id, userId],
      );
    }
    await upsertWorkflowStep(client, {
      runId,
      attemptNo: plan.attemptNo,
      stepKey: "write_analysis_receipt",
      status: "succeeded",
      inputHash: String(receipt.input_hash),
      outputHash: String(receipt.output_hash),
    });
    await refreshWorkflowReputationSnapshot(client, userId, updatedRun, receipt);

    if (!transactionClient) await client.query("commit");
    return {
      created: true,
      run: formatDates(updatedRun),
      receipt: workflowReceiptResponse(receipt),
    };
  } catch (error) {
    if (!transactionClient) await client.query("rollback");
    throw error;
  } finally {
    if (!transactionClient) client.release();
  }
}

async function lockedWorkflowRun(client: PoolClient, runId: string, userId: string): Promise<JsonBody> {
  const { rows } = await client.query(
    "select * from workflow_runs where id = $1 and user_id = $2 for update",
    [runId, userId],
  );
  if (!rows[0]) throw new ApiError(404, "Workflow run not found");
  return asObject(rows[0]);
}

async function currentAnalysisReceipt(client: PoolClient, runId: string): Promise<JsonBody | undefined> {
  const { rows } = await client.query(
    `select *
     from workflow_receipts
     where run_id = $1 and receipt_type = 'analysis' and is_current = true
     order by attempt_no desc, created_at desc, id desc
     limit 1
     for update`,
    [runId],
  );
  return rows[0] ? asObject(rows[0]) : undefined;
}

async function validateResultCandidateRefs(
  client: PoolClient,
  runId: string,
  userId: string,
  result: PlaceRecoveryWorkerResult,
): Promise<void> {
  if (result.resultType === "review_candidate" && result.candidateRefs.length === 0) {
    throw new WorkflowContractError("review_candidate requires an owned candidate reference");
  }
  if (!result.candidateRefs.length) return;
  if (result.candidateRefs.some((ref) => !isUuid(ref))) {
    throw new WorkflowContractError("candidate_refs must contain UUIDs owned by this run");
  }
  const { rows } = await client.query(
    `select pc.id
     from place_candidates pc
     join captures c on c.id = pc.capture_id
     where pc.id = any($1::uuid[])
       and pc.workflow_run_id = $2
       and c.user_id = $3`,
    [result.candidateRefs, runId, userId],
  );
  if (rows.length !== new Set(result.candidateRefs).size) {
    throw new ApiError(404, "Workflow candidate not found");
  }
}

function safeResultProjection(result: PlaceRecoveryWorkerResult): JsonBody {
  return {
    resultType: result.resultType,
    evidenceTier: result.evidenceTier,
    confidence: result.confidence,
    missingFields: result.missingFields,
    evidenceRefs: result.evidenceRefs,
    candidateRefs: result.candidateRefs,
    technicalFailure: result.technicalFailure,
    failureCode: result.failureCode ?? null,
    failedStep: result.failedStep ?? null,
    retryable: result.retryable ?? null,
    jobId: result.jobId ?? null,
    agentId: result.agentId,
    operatorId: result.operatorId ?? "save-client",
    permissionSnapshot: result.permissionSnapshot,
    toolTraceRefs: result.toolTraceRefs,
    latencyMs: result.latencyMs ?? null,
    costEstimate: result.costEstimate ?? null,
    modelProvenance: result.modelProvenance,
  };
}

function workflowReceiptResponse(value: unknown): JsonBody {
  const receipt = asObject(value);
  return formatDates({
    id: receipt.id,
    run_id: receipt.run_id,
    workflow_id: receipt.workflow_id,
    workflow_version: receipt.workflow_version,
    receipt_type: receipt.receipt_type,
    attempt_no: receipt.attempt_no,
    result_revision: receipt.result_revision,
    supersedes_receipt_id: receipt.supersedes_receipt_id,
    is_current: receipt.is_current,
    failure_code: receipt.failure_code,
    failed_step: receipt.failed_step,
    retryable: receipt.retryable,
    decision_id: receipt.decision_id,
    job_id: safeOpaqueRefs([receipt.job_id], 1)[0] ?? null,
    agent_id: receipt.agent_id,
    operator_id: receipt.operator_id,
    model_provenance_bucket: receipt.model_provenance_bucket,
    input_hash: receipt.input_hash,
    output_hash: receipt.output_hash,
    latency_ms: receipt.latency_ms,
    user_feedback_action: receipt.user_feedback_action,
    verdict: receipt.verdict,
    settlement: receipt.settlement,
    evaluator_summary: receipt.evaluator_summary,
    evidence_refs: safeOpaqueRefs(receipt.evidence_refs),
    candidate_refs: safeOpaqueRefs(receipt.candidate_refs),
    receipt_hash: receipt.receipt_hash,
    anchor_status: receipt.anchor_status,
    created_at: receipt.created_at,
  });
}

function safeModelProvenance(value: JsonBody): JsonBody {
  return {
    claimedProvider: boundedSafeDimension(value.claimedProvider, 80),
    claimedModel: boundedSafeDimension(value.claimedModel, 120),
    observedProvider: null,
    observedModel: null,
    attestationLevel: "self_claim",
    fallbackUsed: typeof value.fallbackUsed === "boolean" ? value.fallbackUsed : "unknown",
    usage: asOptionalObject(value.usage),
    evidenceRefs: safeOpaqueRefs(value.evidenceRefs, 16),
  };
}

function modelProvenanceBucket(value: JsonBody): string {
  const provider = boundedSafeDimension(value.claimedProvider, 40);
  const providerBucket = ["openai", "google", "anthropic", "xai", "apple", "none", "unknown"].includes(provider)
    ? provider
    : "other";
  const model = boundedSafeDimension(value.claimedModel, 80);
  const modelBucket = model === "none" || model === "no-model"
    ? "no-model"
    : model.includes("gemini")
      ? "gemini"
      : model.includes("claude")
        ? "claude"
        : model.includes("gpt") || /^o[1-9]/.test(model)
          ? "openai-model"
          : model.includes("grok")
            ? "grok"
            : model === "unknown"
              ? "unknown"
              : "other";
  return `self-claim-${providerBucket}-${modelBucket}`;
}

function boundedSafeDimension(value: unknown, maxLength: number): string {
  if (typeof value !== "string") return "unknown";
  const safe = value.trim().toLowerCase().replace(/[^a-z0-9._-]+/g, "-").replace(/^-+|-+$/g, "");
  return safe.slice(0, maxLength) || "unknown";
}

function asOptionalObject(value: unknown): JsonBody | null {
  return value && typeof value === "object" && !Array.isArray(value) ? value as JsonBody : null;
}

function isUuid(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

async function recordPlaceRecoveryDecision(
  runId: string,
  userId: string,
  decisionInput: UserDecisionInput,
): Promise<JsonBody & { created: boolean }> {
  const client = await pool.connect();
  try {
    await client.query("begin");
    await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [userId]);
    const savedPlaceCountBefore = await savedPlaceGrowthSnapshot(client, userId);
    let run = await lockedWorkflowRun(client, runId, userId);
    let currentReceipt = await currentAnalysisReceipt(client, runId);
    if (!currentReceipt) {
      const recovered = await recoverMissingAnalysisReceipt(
        client, run, userId, decisionInput.candidateId,
        (result) => recordPlaceRecoveryResult(runId, userId, result, client),
      );
      if (recovered) {
        run = await lockedWorkflowRun(client, runId, userId);
        currentReceipt = await currentAnalysisReceipt(client, runId);
      }
    }
    if (!currentReceipt) throw new WorkflowConflictError("A current analysis receipt is required before a decision");
    if (run.result_type === "technical_failure") {
      throw new WorkflowConflictError("Technical failures are refunded automatically and do not accept user decisions");
    }

    const currentAttemptNo = Number(run.current_attempt_no ?? 1);
    const receiptAttemptNo = Number(currentReceipt.attempt_no ?? 1);
    const attemptNo = decisionInput.attemptNo ?? currentAttemptNo;
    const inferredCandidateId = (stringArray(run.result_candidate_refs) ?? []).find(isUuid);
    const candidateId = decisionInput.candidateId ?? inferredCandidateId;
    const editedPlaceId = stringValue(decisionInput.editedPayload.place_id);
    const finalPlaceId = decisionInput.finalPlaceId ?? (editedPlaceId && isUuid(editedPlaceId) ? editedPlaceId : undefined);
    const decision: UserDecisionInput = { ...decisionInput, attemptNo, candidateId, finalPlaceId };

    const finalPlaceHash = sha256CanonicalJson(decision.finalPlace ?? null);
    const fingerprint = sha256CanonicalJson({
      runId,
      attemptNo,
      action: decision.action,
      candidateId: candidateId ?? null,
      finalPlaceId: finalPlaceId ?? null,
      reasonCode: decision.reasonCode ?? null,
      editedPayloadHash: sha256CanonicalJson(decision.editedPayload),
      finalPlaceHash,
    });
    const idempotencyKey = decision.idempotencyKey ?? `decision:${fingerprint}`;

    const { rows: existingRows } = await client.query(
      `select ud.*, wr.id as receipt_id
       from user_decisions ud
       left join workflow_receipts wr on wr.decision_id = ud.id
       where ud.run_id = $1
         and ud.user_id = $2
         and (ud.idempotency_key = $3 or ($4::uuid is not null and ud.id = $4::uuid))`,
      [runId, userId, idempotencyKey, decision.decisionId ?? null],
    );
    if (existingRows.length > 1) {
      throw new WorkflowConflictError("Decision id and idempotency key refer to different decisions");
    }
    const existing = existingRows[0] ? asObject(existingRows[0]) : undefined;
    if (!existing
      && decision.decisionId === undefined
      && decisionInput.idempotencyKey === undefined
      && finalPlaceId === undefined
      && decision.finalPlace === undefined
      && isPendingInvestigateReplay({
        action: decision.action,
        currentAttemptNo,
        currentAnalysisAttemptNo: receiptAttemptNo,
      })) {
      const { rows: pendingReplayRows } = await client.query(
        `select ud.*, wr.id as receipt_id
         from user_decisions ud
         join workflow_receipts wr on wr.decision_id = ud.id
         where ud.run_id = $1
           and ud.user_id = $2
           and ud.attempt_no = $3
           and ud.action = 'investigate_more'
           and ud.candidate_id is not distinct from $4::uuid
           and ud.reason_code is not distinct from $5
           and ud.edited_payload = $6::jsonb
           and ud.reason is not distinct from $7
         order by ud.created_at desc, ud.id desc
         limit 1`,
        [
          runId,
          userId,
          receiptAttemptNo,
          candidateId ?? null,
          decision.reasonCode ?? null,
          decision.editedPayload,
          decision.reason ?? null,
        ],
      );
      if (pendingReplayRows[0]) {
        const replay = asObject(pendingReplayRows[0]);
        const { rows: receiptRows } = await client.query(
          "select * from workflow_receipts where id = $1",
          [replay.receipt_id],
        );
        await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
        await client.query("commit");
        return {
          created: false,
          run: formatDates(run),
          receipt: workflowReceiptResponse(receiptRows[0]),
        };
      }
    }
    const plan = planDecisionTransition({
      currentAttemptNo,
      currentCreditSettlement: parseCreditSettlement(run.credit_settlement),
      action: decision.action,
      creditReserved: Number(run.credit_reserved ?? 1),
      idempotencyKey,
      fingerprint,
      existingDecision: existing ? {
        id: String(existing.id),
        receiptId: String(existing.receipt_id),
        idempotencyKey: String(existing.idempotency_key),
        fingerprint: String(existing.after_hash),
      } : undefined,
    });
    if (plan.kind === "idempotent") {
      const { rows: receiptRows } = await client.query("select * from workflow_receipts where id = $1", [plan.receiptId]);
      await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
      await client.query("commit");
      return {
        created: false,
        run: formatDates(run),
        receipt: workflowReceiptResponse(receiptRows[0]),
      };
    }

    // Call site only. The places insert and cap check live inside the helper.
    await insertFinalPlaceForDecision(client, userId, decision);
    await validateDecisionReferences(client, runId, userId, stringValue(run.result_type), decision);
    validateDecisionAttempt({
      action: decision.action,
      requestedAttemptNo: attemptNo,
      currentAttemptNo,
      currentAnalysisAttemptNo: receiptAttemptNo,
      candidateId,
      currentCandidateRefs: stringArray(run.result_candidate_refs) ?? [],
    });

    const result = normalizePlaceRecoveryWorkerResult({
      result_type: run.result_type ?? "source_only_clue",
      evidence_tier: run.evidence_tier ?? "none",
      confidence: run.confidence ?? 0,
      evidence_refs: run.result_evidence_refs ?? [],
      candidate_refs: run.result_candidate_refs ?? [],
      job_id: currentReceipt.job_id ?? undefined,
      model_provenance: currentReceipt.model_provenance ?? {},
    });
    const receiptDraft = receiptForResult(result, decision);
    const beforeHash = String(currentReceipt.output_hash);
    const decisionBody: JsonBody = {
      id: decision.decisionId,
      run_id: runId,
      user_id: userId,
      attempt_no: attemptNo,
      candidate_id: candidateId ?? null,
      final_place_id: finalPlaceId ?? null,
      action: decision.action,
      edited_payload: decision.editedPayload,
      reason: decision.reason ?? null,
      reason_code: decision.reasonCode ?? null,
      idempotency_key: idempotencyKey,
      before_hash: beforeHash,
      after_hash: fingerprint,
    };
    const decisionInsert = buildInsert("user_decisions", decisionBody, userDecisionFields);
    const { rows: decisionRows } = await client.query(`${decisionInsert.sql} returning *`, decisionInsert.values);
    const decisionRow = asObject(decisionRows[0]);

    await client.query(
      "update workflow_receipts set is_current = false where run_id = $1 and receipt_type = 'decision' and is_current = true",
      [runId],
    );
    const output = {
      action: decision.action,
      candidateId: candidateId ?? null,
      finalPlaceId: finalPlaceId ?? null,
      reasonCode: decision.reasonCode ?? null,
      editedPayloadHash: sha256CanonicalJson(decision.editedPayload),
      finalPlaceHash,
    };
    const outputHash = sha256CanonicalJson(output);
    const receiptBody = workflowReceiptBody(runId, receiptDraft, {
      run,
      userId,
      output,
      attemptNo,
      resultRevision: Number(currentReceipt.result_revision ?? 1),
      idempotencyKey,
      isCurrent: true,
      outputHash,
      decisionId: String(decisionRow.id),
    });
    const receiptInsert = buildInsert("workflow_receipts", receiptBody, workflowReceiptFields);
    const { rows: receiptRows } = await client.query(`${receiptInsert.sql} returning *`, receiptInsert.values);
    const receipt = asObject(receiptRows[0]);

    if (plan.terminal) {
      await insertCreditLedger(client, {
        run_id: runId,
        user_id: userId,
        attempt_no: attemptNo,
        decision_id: decisionRow.id,
        settlement_key: `decision:${decisionRow.id}`,
        delta: plan.refundDelta,
        reason: plan.creditSettlement,
        settlement: plan.creditSettlement,
      });
    }
    await updateDecisionCandidateState(client, userId, decision);
    const { rows: updatedRows } = await client.query(
      `update workflow_runs
       set status = $1,
           current_attempt_no = $2,
           credit_settlement = $3,
           receipt_id = $4,
           completed_at = case when $5 then coalesce(completed_at, now()) else null end
       where id = $6 and user_id = $7
       returning *`,
      [
        plan.nextStatus,
        plan.nextAttemptNo,
        plan.creditSettlement,
        receipt.id,
        plan.terminal,
        runId,
        userId,
      ],
    );
    const updatedRun = asObject(updatedRows[0]);
    if (updatedRun.work_order_id) {
      await client.query(
        "update work_orders set status = $1 where id = $2 and user_id = $3",
        [plan.nextStatus, updatedRun.work_order_id, userId],
      );
    }
    await refreshWorkflowReputationSnapshot(client, userId, updatedRun, currentReceipt);

    await assertSavedPlaceGrowthAllowed(client, userId, savedPlaceCountBefore);
    await client.query("commit");
    return {
      created: true,
      run: formatDates(updatedRun),
      receipt: workflowReceiptResponse(receipt),
    };
  } catch (error) {
    await client.query("rollback");
    throw error;
  } finally {
    client.release();
  }
}

async function insertFinalPlaceForDecision(
  client: PoolClient,
  userId: string,
  decision: UserDecisionInput,
): Promise<void> {
  if (!decision.finalPlace) return;
  if (!decision.finalPlaceId || stringValue(decision.finalPlace.id) !== decision.finalPlaceId) {
    throw new WorkflowContractError("final_place.id must match final_place_id");
  }
  if (!["confirm", "edit", "wrong_place", "wrong_city", "wrong_branch"].includes(decision.action)) {
    throw new WorkflowContractError("final_place is only accepted for a newly saved or corrected place");
  }
  if (!stringValue(decision.finalPlace.name)
    || typeof decision.finalPlace.address !== "string"
    || numberValue(decision.finalPlace.latitude) === undefined
    || numberValue(decision.finalPlace.longitude) === undefined
  ) {
    throw new WorkflowContractError("final_place requires name, address, latitude, and longitude");
  }

  // recordPlaceRecoveryDecision already owns the raw-user lock, acquired
  // before the workflow/candidate row locks and held through the final guard.
  const existing = await client.query(
    "select id from places where id = $1 and user_id = $2",
    [decision.finalPlaceId, userId],
  );
  if (existing.rows[0]) {
    throw new WorkflowConflictError("final_place.id already exists; use an existing-place decision without final_place");
  }
  await assertNewSavedPlaceAllowed(client, userId, decision.finalPlace);

  const body = withOwner(pickFields(sanitizePlaceWorkflowBody(decision.finalPlace), placeFields), userId);
  const insert = buildInsert("places", body, [...placeFields, "user_id"]);
  const { rows } = await client.query(`${insert.sql} on conflict (id) do nothing returning id`, insert.values);
  if (!rows[0]) throw new WorkflowConflictError("final_place.id already exists; use an existing-place decision without final_place");
}

async function validateDecisionReferences(
  client: PoolClient,
  runId: string,
  userId: string,
  resultType: string | undefined,
  decision: UserDecisionInput,
): Promise<void> {
  if (decision.candidateId) {
    const { rows } = await client.query(
      `select pc.id, pc.evidence
       from place_candidates pc
       join captures c on c.id = pc.capture_id
       where pc.id = $1 and pc.workflow_run_id = $2 and c.user_id = $3`,
      [decision.candidateId, runId, userId],
    );
    if (!rows[0]) throw new ApiError(404, "Workflow candidate not found");
    if (supersededCandidateID(rows[0])) throw new WorkflowConflictError("This source clue has been superseded; decide on its recovered candidates");
  }
  if (decision.finalPlaceId) {
    const { rows } = await client.query("select id from places where id = $1 and user_id = $2", [decision.finalPlaceId, userId]);
    if (!rows[0]) throw new ApiError(404, "Final place not found");
  }
  if (["edit", "wrong_place", "wrong_city", "wrong_branch", "merge_existing"].includes(decision.action)
    && !decision.finalPlaceId
  ) {
    throw new WorkflowContractError(`${decision.action} requires a final_place_id owned by the requester`);
  }
  if (decision.action === "confirm" && !decision.candidateId && !decision.finalPlaceId) {
    throw new WorkflowContractError("confirm requires an owned candidate or final_place_id");
  }
  if (resultType === "source_only_clue" && decision.action === "confirm" && !decision.finalPlaceId) {
    throw new WorkflowContractError("source-only results require source_only or a resolved final_place_id");
  }
}

async function updateDecisionCandidateState(
  client: PoolClient,
  userId: string,
  decision: UserDecisionInput,
): Promise<void> {
  if (!decision.candidateId) return;
  await client.query("select pg_advisory_xact_lock(hashtextextended($1, 0))", [`candidate-decision:${userId}`]);
  const status = decision.action === "reject"
    ? "rejected"
    : decision.action === "source_only"
      ? "source_only"
      : decision.action === "needs_more_evidence" || decision.action === "investigate_more"
      ? "needs_more_evidence"
      : decision.finalPlaceId
        ? "saved"
        : "confirmed";
  await client.query(
    `update place_candidates pc
     set status = $1,
         place_id = coalesce($2, pc.place_id),
         updated_at = now()
     from captures c
     where pc.capture_id = c.id and pc.id = $3 and c.user_id = $4`,
    [status, decision.finalPlaceId ?? null, decision.candidateId, userId],
  );
  if (status === "saved" || status === "confirmed") await reconcileSavedCandidates(client, userId, decision.candidateId);
}

async function persistWorkflowResultSteps(
  client: PoolClient,
  runId: string,
  attemptNo: number,
  result: PlaceRecoveryWorkerResult,
  outputHash: string,
): Promise<void> {
  const requiredSteps = [
    "validate_input",
    "fetch_or_resolve_source",
    "extract_or_recover_candidate",
    "resolve_place_identity",
    "persist_result",
  ] as const;
  const failedStepKey = result.failedStep ? workflowStepKeyForFailure(result.failedStep) : undefined;
  const failedIndex = failedStepKey ? requiredSteps.indexOf(failedStepKey as typeof requiredSteps[number]) : -1;

  for (const [index, stepKey] of requiredSteps.entries()) {
    const status = result.technicalFailure
      ? failedIndex === -1 || index < failedIndex
        ? "succeeded"
        : index === failedIndex
          ? "failed"
          : "skipped"
      : result.resultType === "source_only_clue" && stepKey === "resolve_place_identity"
        ? "skipped"
        : "succeeded";
    await upsertWorkflowStep(client, {
      runId,
      attemptNo,
      stepKey,
      status,
      errorCode: status === "failed" ? result.failureCode : undefined,
      outputHash,
      metadata: status === "failed" ? { retryable: result.retryable === true } : undefined,
    });
  }
  if (result.technicalFailure && result.failureCode && failedStepKey && failedIndex === -1) {
    await upsertWorkflowStep(client, {
      runId,
      attemptNo,
      stepKey: failedStepKey,
      status: "failed",
      errorCode: result.failureCode,
      outputHash,
      metadata: { retryable: result.retryable === true },
    });
  }
}

function workflowStepKeyForFailure(failedStep: string): string {
  if (failedStep === "validate_input") return "validate_input";
  if (failedStep === "fetch_source") return "fetch_or_resolve_source";
  if (["extract_source", "classify_source", "recover_candidate"].includes(failedStep)) {
    return "extract_or_recover_candidate";
  }
  if (failedStep === "resolve_map_identity") return "resolve_place_identity";
  if (failedStep === "persist_candidate") return "persist_result";
  return failedStep === "settle_credit" ? "settle_credit" : "write_receipt";
}

async function upsertWorkflowStep(client: PoolClient, input: {
  runId: string;
  attemptNo: number;
  stepKey: string;
  status: "succeeded" | "failed" | "skipped";
  inputHash?: string;
  outputHash?: string;
  errorCode?: string;
  metadata?: JsonBody;
}): Promise<void> {
  await client.query(
    `insert into workflow_steps (
       run_id, attempt_no, step_key, status, input, output, error,
       error_code, input_hash, output_hash, metadata, completed_at
     )
     values ($1, $2, $3, $4, '{}'::jsonb, '{}'::jsonb, null, $5, $6, $7, $8::jsonb, now())
     on conflict (run_id, attempt_no, step_key) do update set
       status = excluded.status,
       error_code = excluded.error_code,
       input_hash = excluded.input_hash,
       output_hash = excluded.output_hash,
       metadata = excluded.metadata,
       completed_at = excluded.completed_at`,
    [
      input.runId,
      input.attemptNo,
      input.stepKey,
      input.status,
      input.errorCode ?? null,
      input.inputHash ?? null,
      input.outputHash ?? null,
      JSON.stringify(input.metadata ?? {}),
    ],
  );
}

async function refreshWorkflowReputationSnapshot(
  client: PoolClient,
  userId: string,
  run: JsonBody,
  analysisReceipt: JsonBody,
): Promise<void> {
  const sourceType = boundedSafeDimension(run.source_type, 80);
  const operatorId = boundedSafeDimension(analysisReceipt.operator_id, 80);
  const provenanceBucket = boundedSafeDimension(analysisReceipt.model_provenance_bucket, 120);
  const subjectKey = [
    userId,
    placeRecoveryWorkflowId,
    placeRecoveryWorkflowVersion,
    sourceType,
    operatorId,
    provenanceBucket,
  ].join("|");
  await client.query("select pg_advisory_xact_lock(hashtext($1))", [subjectKey]);

  const { rows } = await client.query(
    `select
       r.id as run_id,
       r.result_type = 'technical_failure' as technical_failure,
       r.credit_settlement,
       ar.latency_ms,
       dr.user_feedback_action as decision_action
     from workflow_runs r
     join lateral (
       select wr.*
       from workflow_receipts wr
       where wr.run_id = r.id and wr.receipt_type = 'analysis' and wr.is_current = true
       order by wr.attempt_no desc, wr.created_at desc
       limit 1
     ) ar on true
     left join lateral (
       select wr.user_feedback_action
       from workflow_receipts wr
       where wr.run_id = r.id
         and wr.receipt_type = 'decision'
         and wr.is_current = true
         and wr.attempt_no = ar.attempt_no
       order by wr.created_at desc
       limit 1
     ) dr on true
     where r.user_id = $1
       and r.workflow_id = $2
       and ar.workflow_version = $3
       and r.source_type = $4
       and ar.operator_id = $5
       and ar.model_provenance_bucket = $6`,
    [
      userId,
      placeRecoveryWorkflowId,
      placeRecoveryWorkflowVersion,
      sourceType,
      operatorId,
      provenanceBucket,
    ],
  );
  const outcomes = rows.map((row) => {
    const value = asObject(row);
    const action = stringValue(value.decision_action);
    return {
      runId: String(value.run_id),
      isCurrent: true,
      settled: parseCreditSettlement(value.credit_settlement) !== "pending",
      technicalFailure: value.technical_failure === true,
      decisionAction: action && isUserDecisionAction(action) ? action : undefined,
      creditSettlement: parseCreditSettlement(value.credit_settlement),
      latencyMs: value.latency_ms === null || value.latency_ms === undefined ? undefined : Number(value.latency_ms),
    };
  });
  const counters = reconcileReputation(outcomes);

  await client.query(
    `update workflow_reputation_snapshots
     set is_current = false
     where requester_id = $1
       and workflow_id = $2
       and workflow_version = $3
       and source_type = $4
       and operator_id = $5
       and model_provenance_bucket = $6
       and policy_version = 'v0'
       and is_current = true`,
    [userId, placeRecoveryWorkflowId, placeRecoveryWorkflowVersion, sourceType, operatorId, provenanceBucket],
  );
  const snapshotInsert = buildInsert("workflow_reputation_snapshots", {
    requester_id: userId,
    listing_id: String(run.listing_id),
    workflow_id: placeRecoveryWorkflowId,
    workflow_version: placeRecoveryWorkflowVersion,
    source_type: sourceType,
    operator_id: operatorId,
    model_provenance_bucket: provenanceBucket,
    policy_version: "v0",
    is_current: true,
    run_count: counters.runCount,
    operational_success_count: counters.operationalSuccessCount,
    technical_failure_count: counters.technicalFailureCount,
    confirmed_count: counters.confirmedCount,
    edited_count: counters.editedCount,
    rejected_count: counters.rejectedCount,
    source_only_count: counters.sourceOnlyCount,
    refund_count: counters.refundCount,
    median_latency_ms: counters.medianLatencyMs,
    user_decision_coverage: counters.userDecisionCoverage,
    operational_success_rate: counters.operationalSuccessRate,
    confirmation_rate: counters.confirmationRate,
    edit_rate: counters.editRate,
    rejection_rate: counters.rejectionRate,
    technical_failure_rate: counters.technicalFailureRate,
    pass_count: counters.confirmedCount,
    partial_count: counters.editedCount + counters.sourceOnlyCount,
    fail_count: counters.technicalFailureCount + counters.rejectedCount,
    confirmed_save_count: counters.confirmedCount,
    user_rejection_count: counters.rejectedCount,
    hallucination_report_count: 0,
  }, workflowReputationSnapshotFields);
  await client.query(snapshotInsert.sql, snapshotInsert.values);
}

function parseCreditSettlement(value: unknown): "pending" | "consumed" | "refunded" | "partial" {
  return value === "consumed" || value === "refunded" || value === "partial" ? value : "pending";
}

function isUserDecisionAction(value: string): value is UserDecisionInput["action"] {
  return [
    "confirm", "edit", "reject", "source_only", "wrong_place", "wrong_city",
    "wrong_branch", "merge_existing", "needs_more_evidence", "investigate_more",
  ].includes(value);
}

async function clearingBlockForUser(blockId: string, userId: string): Promise<JsonBody> {
  const { rows } = await pool.query(
    "select * from clearing_blocks where id = $1 and user_id = $2",
    [blockId, userId],
  );
  if (!rows[0]) throw new ApiError(404, "Clearing block not found");
  return asObject(rows[0]);
}

async function createClearingBlockForPendingReceipts(userId: string, body: JsonBody): Promise<JsonBody> {
  const limit = boundedClearingBlockLimit(body.limit);
  const client = await pool.connect();
  try {
    await client.query("begin");
    await client.query("select pg_advisory_xact_lock(hashtext($1))", [`${placeRecoveryWorkflowId}:${userId}:clearing`]);
    const { rows: receiptRows } = await client.query(
      `select wr.id, wr.receipt_hash
       from workflow_receipts wr
       join workflow_runs r on r.id = wr.run_id
       where r.user_id = $1
         and wr.workflow_id = $2
         and wr.requester_id = $1
         and wr.is_current = true
         and wr.attempt_no = r.current_attempt_no
         and wr.receipt_hash is not null
         and wr.privacy_validated = true
         and wr.anchor_status = 'offchain'
         and (
           wr.settlement in ('credit_consumed', 'credit_refunded', 'partial')
           or (wr.receipt_type = 'analysis' and wr.settlement = 'manual_review')
         )
         and not exists (
           select 1
           from workflow_receipts superseding
           where superseding.supersedes_receipt_id = wr.id
             and superseding.is_current = true
         )
         and not exists (
           select 1 from clearing_block_items cbi where cbi.receipt_id = wr.id
         )
       order by wr.created_at asc, wr.id asc
       limit $3
       for update of wr skip locked`,
      [userId, placeRecoveryWorkflowId, limit],
    );

    if (!receiptRows.length) {
      await client.query("commit");
      return { created: false, pending_receipt_count: 0 };
    }

    const { rows: previousRows } = await client.query(
      `select block_number, block_hash
       from clearing_blocks
       where user_id = $1 and chain_namespace = $2
       order by block_number desc
       limit 1
       for update`,
      [userId, placeRecoveryWorkflowId],
    );
    const previous = previousRows[0] ? asObject(previousRows[0]) : {};
    const blockNumber = Number(previous.block_number ?? 0) + 1;
    const previousBlockHash = stringValue(previous.block_hash);
    const receipts = receiptRows.map((row) => {
      const receipt = asObject(row);
      return {
        id: String(receipt.id),
        receiptHash: String(receipt.receipt_hash),
      };
    });
    const draft = buildClearingBlockDraft({
      chainNamespace: placeRecoveryWorkflowId,
      blockNumber,
      previousBlockHash,
      receipts,
    });

    const blockInsert = buildInsert("clearing_blocks", {
      chain_namespace: draft.chainNamespace,
      user_id: userId,
      block_number: draft.blockNumber,
      previous_block_hash: draft.previousBlockHash ?? null,
      merkle_root: draft.merkleRoot,
      receipt_count: draft.receiptCount,
      block_hash: draft.blockHash,
      signer_agent_id: "save-backend",
      anchor_status: "offchain",
      anchor_chain: null,
      anchor_tx_hash: null,
    }, clearingBlockFields);
    const { rows: blockRows } = await client.query(`${blockInsert.sql} returning *`, blockInsert.values);
    const block = asObject(blockRows[0]);

    const items: JsonBody[] = [];
    for (const [position, receipt] of receipts.entries()) {
      const itemInsert = buildInsert("clearing_block_items", {
        block_id: block.id,
        receipt_id: receipt.id,
        receipt_hash: receipt.receiptHash,
        merkle_proof: [],
        position,
      }, clearingBlockItemFields);
      const { rows } = await client.query(`${itemInsert.sql} returning *`, itemInsert.values);
      items.push(asObject(rows[0]));
    }

    await client.query(
      "update workflow_receipts set anchor_status = 'batch_anchored' where id = any($1::uuid[])",
      [receipts.map((receipt) => receipt.id)],
    );
    await client.query("commit");
    return {
      created: true,
      block: formatDates(block),
      items: items.map((item) => formatDates(item)),
    };
  } catch (error) {
    await client.query("rollback");
    throw error;
  } finally {
    client.release();
  }
}

function boundedClearingBlockLimit(value: unknown): number {
  if (typeof value !== "number" || !Number.isInteger(value)) return 50;
  return Math.max(1, Math.min(100, value));
}

async function uniqueShareCode(): Promise<string> {
  for (let attempt = 0; attempt < 6; attempt += 1) {
    const code = randomBytes(6).toString("base64url");
    const { rows } = await pool.query("select code from shared_place_links where code = $1", [code]);
    if (!rows[0]) return code;
  }
  throw new ApiError(500, "Could not allocate share code");
}

async function insertCreditLedger(client: PoolClient, body: JsonBody): Promise<void> {
  const insert = buildInsert("credit_ledger", body, creditLedgerFields);
  await client.query(insert.sql, insert.values);
}

function workflowReceiptBody(runId: string, receipt: {
  receiptType: string;
  workflowVersion: string;
  jobId?: string;
  agentId: string;
  operatorId?: string;
  permissionSnapshot: JsonBody;
  toolTraceRefs: string[];
  latencyMs?: number;
  costEstimate?: JsonBody;
  failureReason?: string;
  failureCode?: string;
  failedStep?: string;
  retryable?: boolean;
  userFeedbackAction?: string;
  qualityDelta: number;
  reputationDelta: number;
  modelProvenance: JsonBody;
  verdict: string;
  settlement: string;
  evaluatorSummary: string;
  evidenceRefs: string[];
  candidateRefs: string[];
}, context: {
  run: JsonBody;
  userId: string;
  output: unknown;
  attemptNo: number;
  resultRevision: number;
  idempotencyKey: string;
  supersedesReceiptId?: string;
  isCurrent: boolean;
  outputHash: string;
  decisionId?: string;
}): JsonBody {
  const inputHash = sha256CanonicalJson({
    sourceUrl: context.run?.source_url ?? null,
    sourceType: context.run?.source_type ?? null,
    workOrderId: context.run?.work_order_id ?? null,
  });
  const modelProvenance = safeModelProvenance(receipt.modelProvenance);
  const envelope: JsonBody = {
    run_id: runId,
    workflow_id: placeRecoveryWorkflowId,
    workflow_version: receipt.workflowVersion,
    operator_id: receipt.operatorId ?? receipt.agentId,
    requester_id: context.userId,
    receipt_type: receipt.receiptType,
    attempt_no: context.attemptNo,
    result_revision: context.resultRevision,
    idempotency_key: context.idempotencyKey,
    supersedes_receipt_id: context.supersedesReceiptId ?? null,
    is_current: context.isCurrent,
    failure_code: receipt.failureCode ?? null,
    failed_step: receipt.failedStep ?? null,
    retryable: receipt.retryable ?? null,
    decision_id: context.decisionId ?? null,
    job_id: receipt.jobId ?? null,
    agent_id: receipt.agentId,
    model_provenance: modelProvenance,
    model_provenance_bucket: modelProvenanceBucket(modelProvenance),
    input_hash: inputHash,
    output_hash: context.outputHash,
    permission_snapshot: receipt.permissionSnapshot,
    tool_trace_refs: safeOpaqueRefs(receipt.toolTraceRefs),
    latency_ms: receipt.latencyMs ?? null,
    cost_estimate: receipt.costEstimate ?? null,
    failure_reason: receipt.failureCode ?? null,
    user_feedback_action: receipt.userFeedbackAction ?? null,
    quality_delta: receipt.qualityDelta,
    reputation_delta: receipt.reputationDelta,
    verdict: receipt.verdict,
    settlement: receipt.settlement,
    evaluator_summary: receipt.evaluatorSummary,
    evidence_refs: safeOpaqueRefs(receipt.evidenceRefs),
    candidate_refs: safeOpaqueRefs(receipt.candidateRefs),
    anchor_status: "offchain",
    private_url: null,
    privacy_validated: true,
  };
  return {
    ...envelope,
    receipt_hash: sha256ImmutableWorkflowReceipt(envelope),
  };
}

async function ensureCapabilityEnabled(capabilityId: string): Promise<void> {
  const { rows } = await pool.query("select id from agent_capabilities where id = $1 and enabled = true", [
    capabilityId,
  ]);
  if (!rows[0]) throw new ApiError(404, "Capability not found");
}

async function ensureProfile(userId: string): Promise<void> {
  await pool.query(
    `insert into profiles (id, display_name)
     values ($1, 'Savvy User')
     on conflict (id) do nothing`,
    [userId],
  );
}

async function lockProfileSubject(client: PoolClient, privySubject: string): Promise<void> {
  await client.query(
    "select pg_advisory_xact_lock(hashtext($1))",
    [`save-profile-subject:v0:${privySubject}`],
  );
}

async function lookupAppleLinkedPrivySubject(token: string): Promise<string> {
  const identity = await verifiedAppleIdentity(token);
  if (!privyUserProvisioner) {
    throw new ApiError(503, "Apple identity linking unavailable");
  }
  try {
    const privyUser = await privyUserProvisioner.findUserForApple(identity.subject);
    if (!privyUser?.id) {
      throw new ApiError(404, "Apple identity is not linked");
    }
    return privyUser.id;
  } catch (error) {
    if (error instanceof PrivyUserProvisioningError) {
      throw new ApiError(error.status, error.message);
    }
    throw error;
  }
}

async function verifiedAppleLinkedPrivySubject(token: string): Promise<string> {
  const identity = await verifiedAppleIdentity(token);
  if (!privyUserProvisioner) {
    throw new ApiError(503, "Apple identity linking unavailable");
  }
  try {
    const privyUser = await privyUserProvisioner.ensureUserForApple(identity.subject);
    if (!privyUser.id) {
      throw new ApiError(502, "Apple identity linking unavailable");
    }
    return privyUser.id;
  } catch (error) {
    if (error instanceof PrivyUserProvisioningError) {
      throw new ApiError(error.status, error.message);
    }
    throw error;
  }
}

async function verifiedPrivyAccessSubject(token: string): Promise<string> {
  let appleIssuer = false;
  try {
    appleIssuer = decodeJwt(token).iss === APPLE_IDENTITY_ISSUER;
  } catch {
    appleIssuer = false;
  }
  if (appleIssuer) {
    throw new ApiError(401, "Privy bearer token required");
  }
  return await verifiedPrivySubject(token);
}

async function verifiedBearerPrivySubject(token: string): Promise<string> {
  let appleIssuer = false;
  try {
    appleIssuer = decodeJwt(token).iss === APPLE_IDENTITY_ISSUER;
  } catch {
    appleIssuer = false;
  }
  if (appleIssuer) {
    try {
      return await verifiedAppleLinkedPrivySubject(token);
    } catch (error) {
      if (error instanceof AppleIdentityTokenError) {
        throw new ApiError(401, error.message);
      }
      throw error;
    }
  }
  return await verifiedPrivySubject(token);
}

async function resolveUserIdentity(
  request: IncomingMessage,
): Promise<{ userId: string; ownerSubject: string }> {
  const header = request.headers.authorization ?? "";
  const token = header.match(/^Bearer\s+(.+)$/i)?.[1];
  if (token) {
    const privySubject = await verifiedBearerPrivySubject(token);
    const userId = await profileIdForPrivySubject(privySubject);
    return { userId, ownerSubject: privySubject };
  }

  const guestToken = request.headers["x-save-guest-token"] ?? request.headers["x-wanderly-guest-token"];
  const normalizedGuestToken = Array.isArray(guestToken) ? guestToken[0] : guestToken;
  if (typeof normalizedGuestToken === "string") {
    const guestUserId = userIdFromGuestSessionToken(normalizedGuestToken, guestSessionSecret);
    if (guestUserId) return { userId: guestUserId, ownerSubject: guestUserId };
  }

  throw new ApiError(401, "Missing bearer token or guest session");
}

async function resolveUserId(request: IncomingMessage): Promise<string> {
  return (await resolveUserIdentity(request)).userId;
}

async function profileIdForPrivySubject(privySubject: string): Promise<string> {
  const client = await pool.connect();
  let transactionStarted = false;
  let transactionFinished = false;
  try {
    await client.query("begin");
    transactionStarted = true;
    await lockProfileSubject(client, privySubject);

    const resolution = await resolveProfileSubject(
      privySubject,
      (sql, values) => client.query(sql, [...values] as QueryValue[]),
    );
    if (resolution.conflictingRawBinding) {
      throw new ApiError(409, "Account profile binding conflict");
    }

    await client.query(
      `insert into profiles (id, display_name)
       values ($1, 'Savvy User')
       on conflict (id) do nothing`,
      [resolution.profileId],
    );
    await client.query("commit");
    transactionFinished = true;
    return resolution.profileId;
  } catch (error) {
    if (transactionStarted && !transactionFinished) {
      try {
        await client.query("rollback");
      } catch {
        // Preserve the original failure; this client is released below.
      }
    }
    throw error;
  } finally {
    client.release();
  }
}

async function verifiedPrivySubject(token: string): Promise<string> {
  const key = await verificationKey();
  let payload: JWTPayload;
  try {
    ({ payload } = await jwtVerify(token, key, {
      issuer: "privy.io",
      audience: privyAppId,
    }));
  } catch (error) {
    if (error instanceof ApiError) throw error;
    throw new ApiError(401, "Invalid bearer token");
  }

  return subjectFromPayload(payload);
}

function subjectFromPayload(payload: JWTPayload): string {
  if (typeof payload.sub !== "string" || payload.sub.length === 0) {
    throw new ApiError(401, "Invalid Privy subject");
  }
  return payload.sub;
}

async function verificationKey(): Promise<KeyLike> {
  verificationKeyPromise ??= importVerificationKey();
  return verificationKeyPromise;
}

async function importVerificationKey(): Promise<KeyLike> {
  const pem = normalizePem(privyVerificationKey);
  try {
    return await importSPKI(pem, "ES256");
  } catch {
    return await importSPKI(pem, "EdDSA");
  }
}

function normalizePem(key: string): string {
  const value = key.replace(/\\n/g, "\n").trim();
  if (value.includes("BEGIN PUBLIC KEY")) return value;
  return `-----BEGIN PUBLIC KEY-----\n${value}\n-----END PUBLIC KEY-----`;
}

async function readRawBody(request: IncomingMessage, maxBytes = defaultJsonBodyMaxBytes): Promise<Buffer> {
  const chunks: Buffer[] = [];
  let byteLength = 0;
  for await (const chunk of request) {
    const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    byteLength += buffer.byteLength;
    if (byteLength > maxBytes) throw new ApiError(413, "JSON payload is too large");
    chunks.push(buffer);
  }
  return Buffer.concat(chunks);
}

async function readJson(request: IncomingMessage, maxBytes = defaultJsonBodyMaxBytes): Promise<JsonBody> {
  const raw = (await readRawBody(request, maxBytes)).toString("utf8").trim();
  if (!raw) return {};
  return asObject(JSON.parse(raw));
}

async function boundedResponseBuffer(response: Response, maxBytes: number): Promise<Uint8Array> {
  const length = Number(response.headers.get("content-length") ?? "0");
  if (length > maxBytes) throw new ApiError(502, "Upstream response is too large");
  if (!response.body) return new Uint8Array();

  const chunks: Uint8Array[] = [];
  let byteLength = 0;
  const reader = response.body.getReader();
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    byteLength += value.byteLength;
    if (byteLength > maxBytes) {
      await reader.cancel();
      throw new ApiError(502, "Upstream response is too large");
    }
    chunks.push(value);
  }

  const data = new Uint8Array(byteLength);
  let offset = 0;
  for (const chunk of chunks) {
    data.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return data;
}

function asObject(value: unknown): JsonBody {
  if (value && typeof value === "object" && !Array.isArray(value)) {
    return value as JsonBody;
  }
  throw new ApiError(400, "Expected JSON object");
}

function withOwner(body: JsonBody, userId: string): JsonBody {
  return { ...writableFields(body), user_id: userId };
}

function writableFields(body: JsonBody, omit: string[] = []): JsonBody {
  const blocked = new Set(["user_id", ...omit]);
  return Object.fromEntries(Object.entries(body).filter(([key]) => !blocked.has(key)));
}

function pickFields<T extends readonly string[]>(body: JsonBody, allowed: T): JsonBody {
  const allowedSet = new Set<string>(allowed);
  return Object.fromEntries(Object.entries(body).filter(([key]) => allowedSet.has(key)));
}

function buildInsert(table: string, body: JsonBody, allowed: readonly string[]): { sql: string; values: QueryValue[] } {
  const columns = Object.keys(pickFields(body, allowed)).filter((column) => body[column] !== undefined);
  if (columns.length === 0) throw new ApiError(400, "No writable fields");

  const values = columns.map((column) => queryValue(column, body[column]));
  const params = columns.map((_, index) => `$${index + 1}`);
  return {
    sql: `insert into ${table} (${columns.join(", ")}) values (${params.join(", ")})`,
    values,
  };
}

function buildUpdate(
  table: string,
  body: JsonBody,
  allowed: readonly string[],
): { sql: string; values: QueryValue[] } | undefined {
  const columns = Object.keys(pickFields(body, allowed)).filter((column) => body[column] !== undefined);
  if (columns.length === 0) return undefined;

  const values = columns.map((column) => queryValue(column, body[column]));
  const assignments = columns.map((column, index) => `${column} = $${index + 1}`);
  return {
    sql: `update ${table} set ${assignments.join(", ")}`,
    values,
  };
}

function queryValue(column: string, value: unknown): QueryValue {
  if (jsonbFields.has(column) && value !== null && value !== undefined) {
    return JSON.stringify(value);
  }
  return value as QueryValue;
}

function tripsSelect(whereClause: string, orderClause = ""): string {
  return `
    select
      t.*,
      coalesce(
        json_agg(ts order by ts.day, ts.order_index) filter (where ts.id is not null),
        '[]'::json
      ) as trip_stops
    from trips t
    left join trip_stops ts on ts.trip_id = t.id
    ${whereClause}
    group by t.id
    ${orderClause}
  `;
}

async function recommendationSetsForUser(userId: string, recommendationSetId?: string): Promise<JsonBody[]> {
  const values = recommendationSetId ? [userId, recommendationSetId] : [userId];
  const where = recommendationSetId ? "where user_id = $1 and id = $2" : "where user_id = $1";
  const { rows: setRows } = await pool.query(
    `select * from recommendation_sets ${where} order by created_at desc`,
    values,
  );
  if (setRows.length === 0) return [];

  const setIds = setRows.map((row) => (row as { id: string }).id);
  const { rows: itemRows } = await pool.query(
    "select * from recommendation_items where recommendation_set_id = any($1::uuid[]) order by rank, created_at",
    [setIds],
  );

  return assembleRecommendationSets(setRows, itemRows);
}

function assembleRecommendationSets(setRows: JsonBody[], itemRows: JsonBody[]): JsonBody[] {
  const itemsBySetId = new Map<string, JsonBody[]>();
  for (const row of itemRows) {
    const item = formatRecommendationItem(row);
    const setId = String(item.recommendation_set_id);
    const items = itemsBySetId.get(setId) ?? [];
    items.push(item);
    itemsBySetId.set(setId, items);
  }

  return setRows.map((row) => {
    const set = formatRecommendationSet(row);
    return {
      ...set,
      items: itemsBySetId.get(String(set.id)) ?? [],
    };
  });
}

function sendJson(response: ServerResponse, body: unknown, status = 200): void {
  response.writeHead(status, {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "authorization, content-type, x-save-guest-token, x-wanderly-guest-token",
    "Access-Control-Allow-Methods": "GET, POST, PATCH, DELETE, OPTIONS",
    "Content-Type": "application/json",
  });
  response.end(status === 204 ? undefined : JSON.stringify(body));
}

function formatPlace(row: JsonBody): JsonBody {
  const { origin_shared_place_link_id: _originSharedPlaceLinkId, ...publicPlace } = row;
  return formatDates(publicPlace);
}

function formatTrip(row: JsonBody): JsonBody {
  return formatDates({
    ...row,
    trip_stops: Array.isArray(row.trip_stops)
      ? row.trip_stops.map((stop) => formatDates(asObject(stop)))
      : [],
  });
}

function formatProfile(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatCapture(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatPlaceCandidate(row: JsonBody): JsonBody {
  return formatDates({ ...row, superseded_by_candidate_id: supersededCandidateID(row) ?? null, superseded_by_candidate_ids: supersededCandidateIDs(row) });
}

function formatAgentDecision(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatAgentCapability(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatAgentToolCall(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatRecommendationSet(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatRecommendationItem(row: JsonBody): JsonBody {
  return formatDates(row);
}

function formatDates(row: JsonBody): JsonBody {
  return Object.fromEntries(
    Object.entries(row).map(([key, value]) => {
      if (value instanceof Date) return [key, toIsoSeconds(value)];
      return [key, value];
    }),
  );
}

function toIsoSeconds(date: Date): string {
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}

function requireEnv(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Missing ${name}`);
  return value;
}

function databaseSSLConfig(url: string): undefined | { rejectUnauthorized: boolean; ca?: string } {
  const sslMode = process.env.PGSSLMODE?.trim().toLowerCase();
  if (sslMode === "disable") return undefined;
  let hostname = "";
  try {
    hostname = new URL(url).hostname.toLowerCase();
  } catch {
    hostname = "";
  }
  if (hostname === "localhost" || hostname === "127.0.0.1" || hostname.endsWith(".railway.internal")) {
    return undefined;
  }
  if (sslMode === "no-verify") return { rejectUnauthorized: false };
  const ca = process.env.DATABASE_CA_CERT?.replace(/\\n/g, "\n");
  return ca ? { rejectUnauthorized: true, ca } : { rejectUnauthorized: true };
}

class ApiError extends Error {
  constructor(public readonly status: number, message: string) {
    super(message);
  }
}
