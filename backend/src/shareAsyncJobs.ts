import { createHash, randomUUID } from "node:crypto";
import {
  AnalysisControlError,
  withAnalysisUsage,
  type AnalysisUsageStore,
} from "./analysisUsage.js";
import {
  buildShareJobReadyNotification,
  shareJobReviewDeepLink,
  type ApnsNotifier,
  type DevicePushTokenStore,
} from "./apnsNotifier.js";
import {
  composeLayeredExtractionCache,
  type PublicUrlExtractionCache,
} from "./publicUrlExtractionCache.js";
import { analyzeSocialCaption } from "./socialSemanticExtraction.js";
import { runSourceSearchRecovery, type SourceSearchOutput } from "./sourceSearchWorker.js";
import {
  shareAnalysisMatchesAsyncInput,
  shareExtensionAnalysisResponse,
} from "./shareExtensionSessions.js";

export const SHARE_ASYNC_JOB_STATUSES = [
  "queued",
  "processing",
  "ready_for_review",
  "failed",
] as const;

export type ShareAsyncJobStatus = (typeof SHARE_ASYNC_JOB_STATUSES)[number];

export const SHARE_ASYNC_JOB_DEFAULT_TIMEOUT_MS = 45_000;
export const SHARE_ASYNC_JOB_DEFAULT_LEASE_MS = 60_000;
export const SHARE_ASYNC_JOB_DEFAULT_RECOVERY_INTERVAL_MS = 30_000;
export const SHARE_ASYNC_JOB_DEFAULT_RECOVERY_BATCH_SIZE = 10;
export const SHARE_ASYNC_JOB_DEDUP_WINDOW_MS = 60_000;
export const SHARE_ASYNC_JOB_MAX_RESULT_BYTES = 256_000;
export const SHARE_ASYNC_JOB_MAX_BODY_BYTES = 65_536;

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const IDEMPOTENCY_KEY_PATTERN = /^[A-Za-z0-9_.:-]{1,128}$/;

export const SHARE_ASYNC_SOCIAL_DOMAINS = [
  "instagram.com",
  "threads.net",
  "threads.com",
  "x.com",
  "twitter.com",
  "tiktok.com",
  "youtube.com",
  "youtu.be",
  "xiaohongshu.com",
  "xhslink.com",
  "douyin.com",
  "iesdouyin.com",
  "dpurl.cn",
  "dianping.com",
  "meituan.com",
  "ele.me",
] as const;

const ALLOWED_CREATE_KEYS = new Set([
  "source_url",
  "sourceUrl",
  "caption",
  "ocr_text",
  "ocrText",
  "idempotency_key",
  "idempotencyKey",
  "foreground_analysis_id",
  "foregroundAnalysisId",
]);

export class ShareAsyncJobError extends Error {
  constructor(
    readonly status: number,
    message: string,
    readonly code?: string,
  ) {
    super(message);
  }
}

export class ShareAsyncJobTimeoutError extends Error {
  readonly code = "timeout" as const;
  constructor(timeoutMs: number) {
    super(`Share async extraction timed out after ${timeoutMs}ms`);
  }
}

export type ShareAsyncJobCreateInput = {
  sourceUrl: string;
  caption?: string;
  ocrText?: string;
  idempotencyKey?: string;
  foregroundAnalysisId?: string;
};

export type ShareAsyncJobRecord = {
  id: string;
  userId: string;
  ownerSubject: string | null;
  sourceUrl: string;
  caption: string | null;
  ocrText: string | null;
  idempotencyKey: string | null;
  requestHash: string;
  status: ShareAsyncJobStatus;
  resultPayload: Record<string, unknown> | null;
  placeCount: number;
  errorCode: string | null;
  leaseExpiresAt: string | null;
  createdAt: string | null;
  updatedAt: string | null;
};

export type ShareAsyncJobEnqueueResult = {
  job: ShareAsyncJobRecord;
  deduped: boolean;
};

export type ShareAsyncExtractionExecutor = (input: {
  jobId: string;
  userId: string;
  ownerSubject?: string;
  sourceUrl: string;
  caption?: string;
  ocrText?: string;
  foregroundAnalysisId?: string;
  idempotencyKey?: string;
  signal: AbortSignal;
}) => Promise<Record<string, unknown>>;

export type ShareAsyncForegroundReuseResult =
  | { kind: "reused"; payload: Record<string, unknown> }
  | { kind: "none"; reuseAnalysisId?: string };

export type ShareAsyncForegroundReuser = (input: {
  jobId: string;
  userId: string;
  ownerSubject?: string;
  sourceUrl: string;
  caption?: string;
  ocrText?: string;
  foregroundAnalysisId?: string;
  idempotencyKey?: string;
  signal: AbortSignal;
}) => Promise<ShareAsyncForegroundReuseResult>;

export type InFlightForegroundShareAnalysis = {
  userId: string;
  sessionId: string;
  analysisId: string;
  requestHash: string;
  sourceUrl: string;
  caption?: string;
  ocrText?: string;
  promise: Promise<Record<string, unknown>>;
};

type QueryResult = { rows: Array<Record<string, unknown>>; rowCount?: number | null };
type Queryable = { query(sql: string, values?: unknown[]): Promise<QueryResult> };

export function shareAsyncJobRequestHash(input: {
  sourceUrl: string;
  caption?: string;
  ocrText?: string;
}): string {
  return createHash("sha256")
    .update(
      JSON.stringify({
        source_url: input.sourceUrl,
        caption: input.caption ?? null,
        ...(input.ocrText === undefined ? {} : { ocr_text: input.ocrText }),
      }),
      "utf8",
    )
    .digest("hex");
}

export function normalizeShareAsyncJobCreateInput(
  body: Record<string, unknown>,
  headerIdempotencyKey?: string | string[],
): ShareAsyncJobCreateInput {
  for (const key of Object.keys(body)) {
    if (!ALLOWED_CREATE_KEYS.has(key)) {
      throw new ShareAsyncJobError(400, `Unsupported field: ${key}`);
    }
  }

  if (
    body.source_url !== undefined
    && body.sourceUrl !== undefined
    && body.source_url !== body.sourceUrl
  ) {
    throw new ShareAsyncJobError(400, "Conflicting source_url fields");
  }
  const rawSourceUrl = body.source_url ?? body.sourceUrl;
  if (
    typeof rawSourceUrl !== "string"
    || Buffer.byteLength(rawSourceUrl, "utf8") > 4_096
    || /[\u0000-\u001f\u007f]/.test(rawSourceUrl)
  ) {
    throw new ShareAsyncJobError(400, "Invalid source_url");
  }
  let parsedUrl: URL;
  try {
    parsedUrl = new URL(rawSourceUrl.trim());
  } catch {
    throw new ShareAsyncJobError(400, "Invalid source_url");
  }
  const host = parsedUrl.hostname.toLowerCase().replace(/^www\./, "");
  const supportedHost = SHARE_ASYNC_SOCIAL_DOMAINS.some(
    (domain) => host === domain || host.endsWith(`.${domain}`),
  );
  if (
    parsedUrl.protocol !== "https:"
    || parsedUrl.username
    || parsedUrl.password
    || parsedUrl.port
    || !supportedHost
  ) {
    throw new ShareAsyncJobError(400, "Unsupported social source_url");
  }
  parsedUrl.hostname = host === "twitter.com" ? "x.com" : host;

  const caption = body.caption;
  if (
    caption !== undefined
    && caption !== null
    && (
      typeof caption !== "string"
      || caption.length > 20_000
      || Buffer.byteLength(caption, "utf8") > 64_000
      || /\u0000/.test(caption)
    )
  ) {
    throw new ShareAsyncJobError(400, "Invalid caption");
  }

  if (
    body.ocr_text !== undefined
    && body.ocrText !== undefined
    && body.ocr_text !== body.ocrText
  ) {
    throw new ShareAsyncJobError(400, "Conflicting ocr_text fields");
  }
  const ocrText = body.ocr_text ?? body.ocrText;
  if (
    ocrText !== undefined
    && ocrText !== null
    && (
      typeof ocrText !== "string"
      || ocrText.length > 20_000
      || Buffer.byteLength(ocrText, "utf8") > 64_000
      || /\u0000/.test(ocrText)
    )
  ) {
    throw new ShareAsyncJobError(400, "Invalid ocr_text");
  }

  if (Array.isArray(headerIdempotencyKey)) {
    throw new ShareAsyncJobError(400, "Duplicate Idempotency-Key header");
  }
  if (
    body.idempotency_key !== undefined
    && body.idempotencyKey !== undefined
    && body.idempotency_key !== body.idempotencyKey
  ) {
    throw new ShareAsyncJobError(400, "Conflicting idempotency_key fields");
  }
  const bodyKey = body.idempotency_key ?? body.idempotencyKey;
  if (bodyKey !== undefined && bodyKey !== null && typeof bodyKey !== "string") {
    throw new ShareAsyncJobError(400, "Invalid idempotency_key");
  }
  const trimmedHeaderKey = typeof headerIdempotencyKey === "string" ? headerIdempotencyKey.trim() : "";
  const trimmedBodyKey = typeof bodyKey === "string" ? bodyKey.trim() : "";
  if (trimmedHeaderKey && trimmedBodyKey && trimmedHeaderKey !== trimmedBodyKey) {
    throw new ShareAsyncJobError(400, "Conflicting idempotency_key between header and body");
  }
  const idempotencyKey = trimmedHeaderKey || trimmedBodyKey || undefined;
  if (idempotencyKey !== undefined && !IDEMPOTENCY_KEY_PATTERN.test(idempotencyKey)) {
    throw new ShareAsyncJobError(400, "Invalid idempotency_key format");
  }

  if (
    body.foreground_analysis_id !== undefined
    && body.foregroundAnalysisId !== undefined
    && body.foreground_analysis_id !== body.foregroundAnalysisId
  ) {
    throw new ShareAsyncJobError(400, "Conflicting foreground_analysis_id fields");
  }
  const rawForegroundId = body.foreground_analysis_id ?? body.foregroundAnalysisId;
  let foregroundAnalysisId: string | undefined;
  if (rawForegroundId !== undefined && rawForegroundId !== null) {
    if (typeof rawForegroundId !== "string" || !UUID_PATTERN.test(rawForegroundId.trim())) {
      throw new ShareAsyncJobError(400, "Invalid foreground_analysis_id");
    }
    foregroundAnalysisId = rawForegroundId.trim().toLowerCase();
  }

  return {
    sourceUrl: parsedUrl.href,
    ...(typeof caption === "string" ? { caption } : {}),
    ...(typeof ocrText === "string" ? { ocrText } : {}),
    ...(idempotencyKey !== undefined ? { idempotencyKey } : {}),
    ...(foregroundAnalysisId !== undefined ? { foregroundAnalysisId } : {}),
  };
}

export function isShareAsyncJobRecoverable(
  job: Pick<ShareAsyncJobRecord, "status" | "leaseExpiresAt">,
  now: Date = new Date(),
): boolean {
  if (job.status === "queued") return true;
  if (job.status !== "processing") return false;
  if (!job.leaseExpiresAt) return true;
  const expiresMs = Date.parse(job.leaseExpiresAt);
  return !Number.isFinite(expiresMs) || expiresMs <= now.getTime();
}

export class ShareAsyncJobStore {
  constructor(private readonly db: Queryable) {}

  async enqueue(
    userId: string,
    input: ShareAsyncJobCreateInput,
    options: { dedupWindowMs?: number; now?: Date; ownerSubject?: string } = {},
  ): Promise<ShareAsyncJobEnqueueResult> {
    if (!userId.trim()) {
      throw new ShareAsyncJobError(401, "Authenticated user id is required");
    }
    const ownerSubject = options.ownerSubject?.trim() || userId;
    const requestHash = shareAsyncJobRequestHash(input);
    const now = options.now ?? new Date();
    const dedupWindowMs = options.dedupWindowMs ?? SHARE_ASYNC_JOB_DEDUP_WINDOW_MS;

    if (input.idempotencyKey) {
      const inserted = await this.db.query(
        `/* share-async-jobs:enqueue-idempotent */
         insert into share_extension_async_jobs (
           user_id, owner_subject, source_url, caption, ocr_text, idempotency_key, request_hash, status
         )
         values ($1, $2, $3, $4, $5, $6, $7, 'queued')
         on conflict (user_id, idempotency_key) where idempotency_key is not null do nothing
         returning id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
                   request_hash, status, result_payload, place_count, error_code,
                   lease_expires_at, created_at, updated_at`,
        [
          userId,
          ownerSubject,
          input.sourceUrl,
          input.caption ?? null,
          input.ocrText ?? null,
          input.idempotencyKey,
          requestHash,
        ],
      );
      if (inserted.rows[0]) {
        return { job: jobFromRow(inserted.rows[0]), deduped: false };
      }

      const existing = await this.db.query(
        `/* share-async-jobs:lookup-idempotent */
         select id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
                request_hash, status, result_payload, place_count, error_code,
                lease_expires_at, created_at, updated_at
         from share_extension_async_jobs
         where user_id = $1 and idempotency_key = $2
         limit 1`,
        [userId, input.idempotencyKey],
      );
      const row = existing.rows[0];
      if (!row) {
        throw new ShareAsyncJobError(409, "Could not resolve idempotent share job");
      }
      const existingJob = jobFromRow(row);
      if (existingJob.requestHash !== requestHash) {
        throw new ShareAsyncJobError(
          409,
          "idempotency_key was already used for different input",
          "idempotency_conflict",
        );
      }
      return { job: existingJob, deduped: true };
    }

    if (dedupWindowMs > 0) {
      const cutoff = new Date(now.getTime() - dedupWindowMs);
      const recent = await this.db.query(
        `/* share-async-jobs:lookup-recent */
         select id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
                request_hash, status, result_payload, place_count, error_code,
                lease_expires_at, created_at, updated_at
         from share_extension_async_jobs
         where user_id = $1
           and request_hash = $2
           and status in ('queued', 'processing', 'ready_for_review')
           and created_at >= $3
         order by created_at desc
         limit 1`,
        [userId, requestHash, cutoff],
      );
      if (recent.rows[0]) {
        return { job: jobFromRow(recent.rows[0]), deduped: true };
      }
    }

    const inserted = await this.db.query(
      `/* share-async-jobs:enqueue */
       insert into share_extension_async_jobs (
         user_id, owner_subject, source_url, caption, ocr_text, idempotency_key, request_hash, status
       )
       values ($1, $2, $3, $4, $5, null, $6, 'queued')
       returning id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
                 request_hash, status, result_payload, place_count, error_code,
                 lease_expires_at, created_at, updated_at`,
      [userId, ownerSubject, input.sourceUrl, input.caption ?? null, input.ocrText ?? null, requestHash],
    );
    return { job: jobFromRow(inserted.rows[0]), deduped: false };
  }

  async markProcessing(
    jobId: string,
    options: { leaseMs?: number; now?: Date } = {},
  ): Promise<boolean> {
    if (!UUID_PATTERN.test(jobId)) return false;
    const now = options.now ?? new Date();
    const leaseMs = Math.max(1_000, Math.floor(options.leaseMs ?? SHARE_ASYNC_JOB_DEFAULT_LEASE_MS));
    const leaseExpiresAt = new Date(now.getTime() + leaseMs);
    const result = await this.db.query(
      `/* share-async-jobs:mark-processing */
       update share_extension_async_jobs
       set status = 'processing',
           lease_expires_at = $2,
           updated_at = $3
       where id = $1
         and (
           status = 'queued'
           or (status = 'processing' and (lease_expires_at is null or lease_expires_at <= $3))
         )
       returning id::text as id`,
      [jobId, leaseExpiresAt, now],
    );
    return (result.rowCount ?? result.rows.length) > 0;
  }

  async listRecoverableJobs(
    options: { limit?: number; now?: Date } = {},
  ): Promise<ShareAsyncJobRecord[]> {
    const now = options.now ?? new Date();
    const limit = Math.max(1, Math.min(100, Math.floor(options.limit ?? SHARE_ASYNC_JOB_DEFAULT_RECOVERY_BATCH_SIZE)));
    const { rows } = await this.db.query(
      `/* share-async-jobs:list-recoverable */
       select id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
              request_hash, status, result_payload, place_count, error_code,
              lease_expires_at, created_at, updated_at
       from share_extension_async_jobs
       where status = 'queued'
          or (status = 'processing' and (lease_expires_at is null or lease_expires_at <= $1))
       order by created_at asc, id asc
       limit $2`,
      [now, limit],
    );
    return rows.map((row) => jobFromRow(row));
  }

  async markReadyForReview(
    jobId: string,
    payload: Record<string, unknown>,
    placeCount: number,
  ): Promise<ShareAsyncJobRecord | null> {
    if (!UUID_PATTERN.test(jobId)) return null;
    const serialized = JSON.stringify(payload);
    if (!serialized || Buffer.byteLength(serialized, "utf8") > SHARE_ASYNC_JOB_MAX_RESULT_BYTES) {
      throw new ShareAsyncJobError(502, "Async job result payload is too large", "payload_too_large");
    }
    const safeCount = Math.max(0, Math.floor(Number.isFinite(placeCount) ? placeCount : 0));
    const { rows } = await this.db.query(
      `/* share-async-jobs:mark-ready */
       update share_extension_async_jobs
       set status = 'ready_for_review',
           result_payload = $2::jsonb,
           place_count = $3,
           error_code = null,
           lease_expires_at = null,
           updated_at = now()
       where id = $1 and status in ('queued', 'processing')
       returning id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
                 request_hash, status, result_payload, place_count, error_code,
                 lease_expires_at, created_at, updated_at`,
      [jobId, serialized, safeCount],
    );
    return rows[0] ? jobFromRow(rows[0]) : null;
  }

  async markFailed(jobId: string, errorCode: string): Promise<ShareAsyncJobRecord | null> {
    if (!UUID_PATTERN.test(jobId)) return null;
    const boundedCode = errorCode.trim().slice(0, 64) || "extraction_failed";
    const { rows } = await this.db.query(
      `/* share-async-jobs:mark-failed */
       update share_extension_async_jobs
       set status = 'failed',
           error_code = $2,
           lease_expires_at = null,
           updated_at = now()
       where id = $1 and status in ('queued', 'processing')
       returning id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
                 request_hash, status, result_payload, place_count, error_code,
                 lease_expires_at, created_at, updated_at`,
      [jobId, boundedCode],
    );
    return rows[0] ? jobFromRow(rows[0]) : null;
  }

  async getForOwner(jobId: string, userId: string): Promise<ShareAsyncJobRecord | null> {
    if (!userId.trim()) throw new ShareAsyncJobError(401, "Authenticated user id is required");
    if (!UUID_PATTERN.test(jobId)) return null;
    const { rows } = await this.db.query(
      `/* share-async-jobs:get-owner */
       select id::text as id, user_id, owner_subject, source_url, caption, ocr_text, idempotency_key,
              request_hash, status, result_payload, place_count, error_code,
              lease_expires_at, created_at, updated_at
       from share_extension_async_jobs
       where id = $1 and user_id = $2
       limit 1`,
      [jobId, userId],
    );
    return rows[0] ? jobFromRow(rows[0]) : null;
  }
}

function classifyAsyncJobErrorCode(error: unknown): string {
  if (error instanceof ShareAsyncJobTimeoutError) return "timeout";
  if (error instanceof ShareAsyncJobError && error.code) return error.code;
  if (error && typeof error === "object") {
    const maybe = error as { code?: unknown; status?: unknown; name?: unknown };
    if (maybe.name === "AbortError" || maybe.name === "TimeoutError") return "timeout";
    if (typeof maybe.code === "string" && maybe.code.trim()) return maybe.code.trim().slice(0, 64);
    if (maybe.status === 502 || maybe.status === 503) return "provider_failure";
  }
  return "extraction_failed";
}

function runWithTimeout<T>(
  work: (signal: AbortSignal) => Promise<T>,
  timeoutMs: number,
): Promise<T> {
  const controller = new AbortController();
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      controller.abort();
      reject(new ShareAsyncJobTimeoutError(timeoutMs));
    }, timeoutMs);
    Promise.resolve()
      .then(() => work(controller.signal))
      .then(
        (value) => {
          clearTimeout(timer);
          resolve(value);
        },
        (error) => {
          clearTimeout(timer);
          reject(error);
        },
      );
  });
}

export class ShareAsyncJobRunner {
  private readonly inFlight = new Map<string, Promise<void>>();
  private readonly timeoutMs: number;
  private readonly leaseMs: number;
  private readonly recoveryIntervalMs: number;
  private readonly recoveryBatchSize: number;
  private readonly now: () => Date;
  private readonly logger: (event: Record<string, unknown>) => void;
  private recoveryTimer: ReturnType<typeof setInterval> | null = null;
  private recoveryInFlight = false;

  constructor(private readonly deps: {
    store: ShareAsyncJobStore;
    executeExtraction: ShareAsyncExtractionExecutor;
    pushTokenStore?: Pick<DevicePushTokenStore, "listForUser" | "remove">;
    apnsNotifier?: Pick<ApnsNotifier, "send">;
    timeoutMs?: number;
    leaseMs?: number;
    recoveryIntervalMs?: number;
    recoveryBatchSize?: number;
    now?: () => Date;
    logger?: (event: Record<string, unknown>) => void;
  }) {
    this.timeoutMs = deps.timeoutMs ?? SHARE_ASYNC_JOB_DEFAULT_TIMEOUT_MS;
    this.leaseMs = deps.leaseMs ?? Math.max(this.timeoutMs + 15_000, SHARE_ASYNC_JOB_DEFAULT_LEASE_MS);
    this.recoveryIntervalMs = deps.recoveryIntervalMs ?? SHARE_ASYNC_JOB_DEFAULT_RECOVERY_INTERVAL_MS;
    this.recoveryBatchSize = deps.recoveryBatchSize ?? SHARE_ASYNC_JOB_DEFAULT_RECOVERY_BATCH_SIZE;
    this.now = deps.now ?? (() => new Date());
    this.logger = deps.logger ?? ((event) => console.info(JSON.stringify(event)));
  }

  shouldScheduleRecovered(job: ShareAsyncJobRecord): boolean {
    if (this.inFlight.has(job.id)) return false;
    return isShareAsyncJobRecoverable(job, this.now());
  }

  schedule(job: ShareAsyncJobRecord, input?: ShareAsyncJobCreateInput): void {
    if (this.inFlight.has(job.id)) return;
    setImmediate(() => {
      void this.runJob(job, input);
    });
  }

  async runJob(job: ShareAsyncJobRecord, input?: ShareAsyncJobCreateInput): Promise<void> {
    const existing = this.inFlight.get(job.id);
    if (existing) return existing;

    const effectiveInput: ShareAsyncJobCreateInput = {
      sourceUrl: input?.sourceUrl ?? job.sourceUrl,
      ...(input?.caption !== undefined
        ? { caption: input.caption }
        : job.caption !== null
          ? { caption: job.caption }
          : {}),
      ...(input?.ocrText !== undefined
        ? { ocrText: input.ocrText }
        : job.ocrText !== null
          ? { ocrText: job.ocrText }
          : {}),
      ...(input?.idempotencyKey !== undefined
        ? { idempotencyKey: input.idempotencyKey }
        : job.idempotencyKey !== null
          ? { idempotencyKey: job.idempotencyKey }
          : {}),
      ...(input?.foregroundAnalysisId !== undefined
        ? { foregroundAnalysisId: input.foregroundAnalysisId }
        : {}),
    };

    const promise = this.executeInternal(job, effectiveInput).finally(() => {
      this.inFlight.delete(job.id);
    });
    this.inFlight.set(job.id, promise);
    return promise;
  }

  async recoverPendingJobs(
    options: { limit?: number; now?: Date } = {},
  ): Promise<number> {
    if (this.recoveryInFlight) return 0;
    this.recoveryInFlight = true;
    try {
      const now = options.now ?? this.now();
      const limit = options.limit ?? this.recoveryBatchSize;
      const jobs = await this.deps.store.listRecoverableJobs({ limit, now });
      const pending = jobs.filter((job) => !this.inFlight.has(job.id));
      if (pending.length === 0) return 0;
      await Promise.all(pending.map((job) => this.runJob(job)));
      return pending.length;
    } finally {
      this.recoveryInFlight = false;
    }
  }

  startRecoveryLoop(): void {
    if (this.recoveryTimer) return;
    const sweep = () => {
      void this.recoverPendingJobs().catch((error) => {
        this.logger({
          event: "share_async_job_recovery_error",
          reason: error instanceof Error ? error.message : "unknown",
        });
      });
    };
    setImmediate(sweep);
    this.recoveryTimer = setInterval(sweep, this.recoveryIntervalMs);
    this.recoveryTimer.unref?.();
  }

  stopRecoveryLoop(): void {
    if (!this.recoveryTimer) return;
    clearInterval(this.recoveryTimer);
    this.recoveryTimer = null;
  }

  private async executeInternal(
    job: ShareAsyncJobRecord,
    input: ShareAsyncJobCreateInput,
  ): Promise<void> {
    const claimed = await this.deps.store
      .markProcessing(job.id, { leaseMs: this.leaseMs, now: this.now() })
      .catch(() => false);
    if (!claimed) return;

    try {
      const resultPayload = await runWithTimeout(
        (signal) => this.deps.executeExtraction({
          jobId: job.id,
          userId: job.userId,
          ownerSubject: job.ownerSubject ?? job.userId,
          sourceUrl: input.sourceUrl,
          caption: input.caption,
          ocrText: input.ocrText,
          foregroundAnalysisId: input.foregroundAnalysisId,
          idempotencyKey: input.idempotencyKey,
          signal,
        }),
        this.timeoutMs,
      );

      const candidates = Array.isArray(resultPayload.candidates) ? resultPayload.candidates : [];
      const placeCount = candidates.length;
      const updated = await this.deps.store.markReadyForReview(job.id, resultPayload, placeCount);
      if (!updated) return;

      await this.notifyOwnerDevices(updated.userId, updated.id, updated.placeCount);
    } catch (error) {
      const errorCode = classifyAsyncJobErrorCode(error);
      this.logger({
        event: "share_async_job_failed",
        jobId: job.id,
        errorCode,
      });
      await this.deps.store.markFailed(job.id, errorCode).catch((markError) => {
        this.logger({
          event: "share_async_job_mark_failed_error",
          jobId: job.id,
          reason: markError instanceof Error ? markError.message : "unknown",
        });
      });
    }
  }

  private async notifyOwnerDevices(
    userId: string,
    jobId: string,
    placeCount: number,
  ): Promise<void> {
    if (!this.deps.pushTokenStore || !this.deps.apnsNotifier) return;
    let tokens;
    try {
      tokens = await this.deps.pushTokenStore.listForUser(userId);
    } catch (error) {
      this.logger({
        event: "share_async_job_push_lookup_failed",
        jobId,
        reason: error instanceof Error ? error.message : "unknown",
      });
      return;
    }
    if (tokens.length === 0) return;

    const payload = buildShareJobReadyNotification({ jobId, placeCount });
    for (const token of tokens) {
      try {
        const result = await this.deps.apnsNotifier.send({
          deviceToken: token.deviceToken,
          environment: token.environment,
          payload,
        });
        if (result.status === "invalid_token") {
          await this.deps.pushTokenStore.remove(userId, token.deviceToken).catch(() => {});
        }
      } catch (error) {
        this.logger({
          event: "share_async_job_push_error",
          jobId,
          reason: error instanceof Error ? error.message : "unknown",
        });
      }
    }
  }
}

function raceWithAbort<T>(promise: Promise<T>, signal: AbortSignal): Promise<T> {
  if (signal.aborted) {
    return Promise.reject(new ShareAsyncJobError(408, "Share async extraction aborted", "timeout"));
  }
  return new Promise<T>((resolve, reject) => {
    const onAbort = () => {
      reject(new ShareAsyncJobError(408, "Share async extraction aborted", "timeout"));
    };
    signal.addEventListener("abort", onAbort, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", onAbort);
        resolve(value);
      },
      (error) => {
        signal.removeEventListener("abort", onAbort);
        reject(error);
      },
    );
  });
}

export function createForegroundShareAnalysisReuser(deps: {
  inFlight: ReadonlyMap<string, InFlightForegroundShareAnalysis>;
  findOwnerAnalysis: (
    userId: string,
    analysisId: string,
  ) => Promise<{ sessionId: string; requestHash: string; status: string; response: Record<string, unknown> | null } | null>;
}): ShareAsyncForegroundReuser {
  return async ({
    userId,
    sourceUrl,
    caption,
    ocrText,
    foregroundAnalysisId,
    idempotencyKey,
    signal,
  }) => {
    const candidateId = foregroundAnalysisId
      ?? (idempotencyKey && UUID_PATTERN.test(idempotencyKey) ? idempotencyKey.toLowerCase() : undefined);
    if (!candidateId) return { kind: "none" };

    const active = deps.inFlight.get(`${userId}:${candidateId}`);
    if (
      active
      && active.sourceUrl === sourceUrl
      && (active.caption ?? "").trim() === (caption ?? "").trim()
      && (active.ocrText ?? "").trim() === (ocrText ?? "").trim()
    ) {
      const payload = await raceWithAbort(active.promise, signal);
      return { kind: "reused", payload };
    }

    const stored = await deps.findOwnerAnalysis(userId, candidateId);
    if (!stored || !shareAnalysisMatchesAsyncInput(stored.requestHash, { sourceUrl, caption, ocrText })) {
      return { kind: "none" };
    }
    if (stored.status === "completed" && stored.response) {
      return { kind: "reused", payload: stored.response };
    }
    if (stored.status === "failed") {
      throw new ShareAsyncJobError(502, "Foreground share analysis failed", "extraction_failed");
    }
    return { kind: "none", reuseAnalysisId: candidateId };
  };
}

export function createShareAsyncExtractionExecutor(deps: {
  analysisUsageStore: AnalysisUsageStore;
  ownerCacheForUser: (userId: string) => Parameters<typeof composeLayeredExtractionCache>[0]["ownerCache"];
  publicCache: PublicUrlExtractionCache;
  search: NonNullable<Parameters<typeof analyzeSocialCaption>[1]>["search"];
  lookupSavedPlaceIds: (userId: string, verifiedPlaceIds: string[]) => Promise<ReadonlySet<string> | undefined>;
  runRecovery?: typeof runSourceSearchRecovery;
  reuseForegroundAnalysis?: ShareAsyncForegroundReuser;
}): ShareAsyncExtractionExecutor {
  const executeRecovery = deps.runRecovery ?? runSourceSearchRecovery;
  return async ({ jobId, userId, ownerSubject, sourceUrl, caption, ocrText, foregroundAnalysisId, idempotencyKey, signal }) => {
    let reuseAnalysisId: string | undefined;
    if (deps.reuseForegroundAnalysis) {
      const reused = await deps.reuseForegroundAnalysis({
        jobId,
        userId,
        ownerSubject,
        sourceUrl,
        caption,
        ocrText,
        foregroundAnalysisId,
        idempotencyKey,
        signal,
      });
      if (reused.kind === "reused") {
        return reused.payload;
      }
      reuseAnalysisId = reused.reuseAnalysisId;
    }

    let analysisId = reuseAnalysisId ?? jobId;
    let usageStarted = false;
    let usageFinished = false;
    const finishUsage = async (
      outcome: "review_candidate" | "source_only" | "failed" | "cancelled",
      rethrow: boolean,
    ): Promise<void> => {
      if (!usageStarted || usageFinished) return;
      usageFinished = true;
      try {
        await deps.analysisUsageStore.finish(userId, analysisId, outcome, []);
      } catch (error) {
        if (rethrow) throw error;
      }
    };
    const onAbort = () => {
      void finishUsage("cancelled", false);
    };
    signal.addEventListener("abort", onAbort, { once: true });

    try {
      try {
        await deps.analysisUsageStore.start(userId, analysisId, false, false);
      } catch (error) {
        if (error instanceof AnalysisControlError && error.code === "analysis_closed") {
          if (reuseAnalysisId && deps.reuseForegroundAnalysis) {
            const retried = await deps.reuseForegroundAnalysis({
              jobId,
              userId,
              ownerSubject,
              sourceUrl,
              caption,
              ocrText,
              foregroundAnalysisId: reuseAnalysisId,
              idempotencyKey,
              signal,
            });
            if (retried.kind === "reused") {
              return retried.payload;
            }
            throw new ShareAsyncJobError(502, "Foreground share analysis already closed", "extraction_failed");
          }
          analysisId = randomUUID();
          await deps.analysisUsageStore.start(userId, analysisId, false, true);
        } else {
          throw error;
        }
      }
      usageStarted = true;
      if (signal.aborted) {
        await finishUsage("cancelled", false);
        throw new ShareAsyncJobError(408, "Share async extraction aborted", "timeout");
      }

      const ownerCache = deps.ownerCacheForUser(userId);
      const recovery: SourceSearchOutput = await withAnalysisUsage(
        deps.analysisUsageStore,
        userId,
        analysisId,
        () => executeRecovery(
          {
            sourceUrl,
            semanticSourceText: caption,
            ...(ocrText !== undefined ? { ocrText } : {}),
          },
          undefined,
          undefined,
          {
            includeMediaEvidence: true,
            semanticAnalyzer: (source, context) => analyzeSocialCaption(source, {
              cache: composeLayeredExtractionCache({
                ownerCache,
                publicCache: deps.publicCache,
                provenance: context?.provenance ?? { kind: "owner_private" },
              }),
              search: deps.search,
            }),
          },
        ),
      );
      const providerFailed = recovery.receipt.failureReason?.kind === "provider_failure";
      await finishUsage(
        providerFailed ? "failed" : recovery.candidates.length > 0 ? "review_candidate" : "source_only",
        true,
      );

      const verifiedPlaceIds = [...new Set(
        recovery.candidates
          .filter((candidate) => candidate.quickFacts?.needsBranchConfirmation !== true)
          .map((candidate) => candidate.placeId?.trim() || candidate.googlePlaceId?.trim())
          .filter((value): value is string => Boolean(value)),
      )];
      const savedPlaceIds = verifiedPlaceIds.length > 0
        ? await deps.lookupSavedPlaceIds(userId, verifiedPlaceIds).catch(() => undefined)
        : undefined;
      // Async Share Extension jobs land candidates as ready_for_review only;
      // explicit user confirmation in the app is required before writing to places.
      const responseSubject = ownerSubject?.trim() || userId;
      return shareExtensionAnalysisResponse(responseSubject, recovery, { savedPlaceIds });
    } catch (error) {
      await finishUsage(signal.aborted ? "cancelled" : "failed", false);
      throw error;
    } finally {
      signal.removeEventListener("abort", onAbort);
    }
  };
}

export function formatShareAsyncJobAccepted(
  job: ShareAsyncJobRecord,
  deduped = false,
): Record<string, unknown> {
  return {
    jobId: job.id,
    status: job.status,
    ...(deduped ? { deduped: true } : {}),
  };
}

export function formatShareAsyncJobDetail(job: ShareAsyncJobRecord): Record<string, unknown> {
  const payload = job.resultPayload;
  const candidates = payload && Array.isArray(payload.candidates) ? payload.candidates : [];
  return {
    jobId: job.id,
    status: job.status,
    sourceUrl: job.sourceUrl,
    caption: job.caption,
    placeCount: job.placeCount,
    candidates,
    receipt: payload?.receipt ?? null,
    ...(payload?.semanticStatus !== undefined ? { semanticStatus: payload.semanticStatus } : {}),
    ...(payload?.quickFacts !== undefined ? { quickFacts: payload.quickFacts } : {}),
    ...(payload?.suggestedActions !== undefined ? { suggestedActions: payload.suggestedActions } : {}),
    resultPayload: payload,
    errorCode: job.errorCode,
    deepLink: shareJobReviewDeepLink(job.id),
    createdAt: job.createdAt,
    updatedAt: job.updatedAt,
  };
}

function jobFromRow(row: Record<string, unknown> | undefined): ShareAsyncJobRecord {
  if (
    !row
    || typeof row.id !== "string"
    || typeof row.user_id !== "string"
    || typeof row.source_url !== "string"
    || typeof row.request_hash !== "string"
    || typeof row.status !== "string"
    || !SHARE_ASYNC_JOB_STATUSES.includes(row.status as ShareAsyncJobStatus)
  ) {
    throw new Error("Invalid share_extension_async_jobs row");
  }
  const resultPayload = row.result_payload
    && typeof row.result_payload === "object"
    && !Array.isArray(row.result_payload)
    ? (row.result_payload as Record<string, unknown>)
    : null;
  const placeCount = typeof row.place_count === "number" && Number.isFinite(row.place_count)
    ? Math.max(0, Math.trunc(row.place_count))
    : 0;
  return {
    id: row.id,
    userId: row.user_id,
    ownerSubject: typeof row.owner_subject === "string" && row.owner_subject.trim()
      ? row.owner_subject.trim()
      : null,
    sourceUrl: row.source_url,
    caption: typeof row.caption === "string" ? row.caption : null,
    ocrText: typeof row.ocr_text === "string" ? row.ocr_text : null,
    idempotencyKey: typeof row.idempotency_key === "string" ? row.idempotency_key : null,
    requestHash: row.request_hash,
    status: row.status as ShareAsyncJobStatus,
    resultPayload,
    placeCount,
    errorCode: typeof row.error_code === "string" ? row.error_code : null,
    leaseExpiresAt: isoTimestamp(row.lease_expires_at),
    createdAt: isoTimestamp(row.created_at),
    updatedAt: isoTimestamp(row.updated_at),
  };
}

function isoTimestamp(value: unknown): string | null {
  const date = value instanceof Date ? value : typeof value === "string" ? new Date(value) : null;
  if (!date || Number.isNaN(date.getTime())) return null;
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}
