import type { IncomingMessage, ServerResponse } from "node:http";

export const FUNNEL_ANALYTICS_MAX_BODY_BYTES = 8 * 1024;
const MAX_PROPERTIES = 24;
const MAX_STRING_VALUE_LEN = 128;

const PAYWALL_TRIGGERS = new Set(["onboarding_offer", "passport", "saved_place_limit", "daily_ai_limit"]);

function normalizePaywallTrigger(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const trigger = value.trim().toLowerCase();
  return PAYWALL_TRIGGERS.has(trigger) ? trigger : undefined;
}

export const ALLOWED_FUNNEL_EVENTS = new Set<string>([
  "app_first_open",
  "onboarding_completed",
  "first_place_saved",
  "paywall_viewed",
  "paywall_dismissed",
  "trial_or_purchase_started",
  "purchase_completed",
  "purchase_failed",
  "restore_completed",
  "session_identified",
  "app_store_cta_click",
  "testflight_cta_click",
]);

export type FunnelPrimitive = string | number | boolean;

export type NormalizedFunnelEvent = {
  event: string;
  distinct_id: string;
  timestamp: string;
  properties: Record<string, FunnelPrimitive>;
};

export type NormalizeFunnelEventResult =
  | { ok: true; value: NormalizedFunnelEvent }
  | { ok: false; error: string };

/**
 * Only opaque anonymous install IDs (`inst_...`), hashed account IDs (`acct_<hex>`),
 * or opaque web visitor IDs (`web_...`) are permitted. Raw user IDs, emails, and
 * arbitrary identifiers are rejected to enforce Savvy's zero-PII telemetry boundary.
 */
const DISTINCT_ID_PATTERN = /^(?:acct_[a-f0-9]{12,64}|inst_[a-zA-Z0-9_-]{8,64}|web_[a-zA-Z0-9_-]{8,64})$/;

type PropertyValidator = (value: unknown) => FunnelPrimitive | undefined;

const boundedString = (pattern: RegExp, maxLen = MAX_STRING_VALUE_LEN): PropertyValidator => (value) => {
  if (typeof value !== "string") return undefined;
  const cleaned = value.replace(/[\r\n]+/g, " ").trim();
  if (cleaned.length === 0 || cleaned.length > maxLen || cleaned.includes("@")) return undefined;
  return pattern.test(cleaned) ? cleaned : undefined;
};

const nonNegativeInt: PropertyValidator = (value) => {
  if (typeof value !== "number" || !Number.isInteger(value) || value < 0 || value > 1_000_000) {
    return undefined;
  }
  return value;
};

const strictBoolean: PropertyValidator = (value) => (typeof value === "boolean" ? value : undefined);

/**
 * Strict allowlist matching Savvy's documented iOS + Web funnel schema
 * (`docs/funnel-attribution-setup.md`). Any unknown property (including PII keys
 * such as `phone_number`, `first_name`, `user_id`, `email`, or secrets) is dropped.
 */
const ALLOWED_PROPERTY_VALIDATORS: Record<string, PropertyValidator> = {
  // Base metadata
  platform: boundedString(/^(?:ios|web|android)$/, 16),
  app_version: boundedString(/^[0-9A-Za-z._-]{1,32}$/, 32),
  build_number: boundedString(/^[0-9A-Za-z._-]{1,32}$/, 32),
  locale: boundedString(/^[A-Za-z0-9_-]{2,24}$/, 24),
  install_id: boundedString(/^inst_[a-zA-Z0-9_-]{8,64}$/, 72),

  // iOS funnel properties
  source: boundedString(/^[a-z0-9_]{1,40}$/, 40),
  source_app: boundedString(/^(?:instagram|threads|xiaohongshu|maps)$/, 24),
  backlog_tier: boundedString(/^(?:under20|twentyToHundred|hundredPlus)$/, 24),
  trigger: normalizePaywallTrigger,
  saved_place_count: nonNegativeInt,
  free_limit: nonNegativeInt,
  product_id: boundedString(/^[a-zA-Z0-9._-]{1,64}$/, 64),
  has_free_trial: strictBoolean,
  is_restore: strictBoolean,
  reason: boundedString(/^[a-z0-9_]{1,48}$/, 48),
  success: strictBoolean,

  // Web CTA attribution properties
  destination: boundedString(/^[a-z0-9_:-]{1,48}$/, 48),
  surface: boundedString(/^[a-zA-Z0-9_.:/-]{1,64}$/, 64),
  page: boundedString(/^[a-zA-Z0-9_./-]{1,120}$/, 120),
  utm_source: boundedString(/^[a-zA-Z0-9_.:-]{1,80}$/, 80),
  utm_medium: boundedString(/^[a-zA-Z0-9_.:-]{1,80}$/, 80),
  utm_campaign: boundedString(/^[a-zA-Z0-9_.:-]{1,80}$/, 80),
  utm_content: boundedString(/^[a-zA-Z0-9_.:-]{1,80}$/, 80),
  utm_term: boundedString(/^[a-zA-Z0-9_.:-]{1,80}$/, 80),
  referrer_host: boundedString(/^[a-zA-Z0-9.-]{1,80}$/, 80),
  apple_ct: boundedString(/^[a-zA-Z0-9_.-]{1,64}$/, 64),
  apple_pt: boundedString(/^[a-zA-Z0-9_.-]{1,64}$/, 64),
};

export function normalizeFunnelEventPayload(
  raw: unknown,
  now: () => Date = () => new Date(),
): NormalizeFunnelEventResult {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return { ok: false, error: "Body must be a JSON object" };
  }
  const obj = raw as Record<string, unknown>;

  const event = typeof obj.event === "string" ? obj.event.trim() : "";
  if (!ALLOWED_FUNNEL_EVENTS.has(event)) {
    return { ok: false, error: "Unsupported funnel event" };
  }

  const distinctId = typeof obj.distinct_id === "string" ? obj.distinct_id.trim() : "";
  if (!DISTINCT_ID_PATTERN.test(distinctId)) {
    return { ok: false, error: "Invalid distinct_id" };
  }

  let timestamp = now().toISOString();
  if (typeof obj.timestamp === "string" && obj.timestamp.trim().length > 0) {
    const parsed = Date.parse(obj.timestamp);
    if (Number.isFinite(parsed)) {
      timestamp = new Date(parsed).toISOString();
    }
  }

  const properties: Record<string, FunnelPrimitive> = {};
  if (obj.properties !== undefined) {
    if (!obj.properties || typeof obj.properties !== "object" || Array.isArray(obj.properties)) {
      return { ok: false, error: "properties must be an object" };
    }
    const rawProps = obj.properties as Record<string, unknown>;
    let count = 0;
    for (const [rawKey, value] of Object.entries(rawProps)) {
      if (count >= MAX_PROPERTIES) break;
      const key = rawKey.toLowerCase() === "trigger" ? "trigger" : rawKey;
      if (key === "trigger" && properties.trigger !== undefined) continue;
      const validator = Object.prototype.hasOwnProperty.call(ALLOWED_PROPERTY_VALIDATORS, key)
        ? ALLOWED_PROPERTY_VALIDATORS[key]
        : undefined;
      if (!validator) continue;
      const validated = validator(value);
      if (validated !== undefined) {
        properties[key] = validated;
        count += 1;
      }
    }
  }

  return {
    ok: true,
    value: {
      event,
      distinct_id: distinctId,
      timestamp,
      properties,
    },
  };
}

export class FunnelAnalyticsRateLimiter {
  private readonly hits = new Map<string, number[]>();

  constructor(
    private readonly maxEventsPerWindow = 120,
    private readonly windowMs = 60_000,
    private readonly nowMs: () => number = () => Date.now(),
  ) {}

  allow(key: string): boolean {
    const now = this.nowMs();
    const cutoff = now - this.windowMs;
    const existing = this.hits.get(key) ?? [];
    const recent = existing.filter((ts) => ts > cutoff);
    if (recent.length >= this.maxEventsPerWindow) {
      this.hits.set(key, recent);
      return false;
    }
    recent.push(now);
    this.hits.set(key, recent);
    if (this.hits.size > 4096) {
      for (const [entryKey, timestamps] of this.hits) {
        if (timestamps.length === 0 || timestamps[timestamps.length - 1]! <= cutoff) {
          this.hits.delete(entryKey);
        }
      }
    }
    return true;
  }
}

export type FunnelAnalyticsLogger = (entry: {
  kind: "savvy_funnel_event";
  received_at: string;
  event: string;
  distinct_id: string;
  timestamp: string;
  properties: Record<string, FunnelPrimitive>;
}) => void;

export type FunnelAnalyticsHandlerOptions = {
  logger?: FunnelAnalyticsLogger;
  rateLimiter?: FunnelAnalyticsRateLimiter;
  now?: () => Date;
  maxBodyBytes?: number;
};

class BodyTooLargeError extends Error {
  constructor() {
    super("Request body too large");
  }
}

async function readBoundedBody(request: IncomingMessage, maxBytes: number): Promise<string> {
  return await new Promise<string>((resolve, reject) => {
    const chunks: Buffer[] = [];
    let total = 0;
    let settled = false;

    request.on("data", (chunk: Buffer | string) => {
      if (settled) return;
      const buf = typeof chunk === "string" ? Buffer.from(chunk, "utf8") : chunk;
      total += buf.byteLength;
      if (total > maxBytes) {
        settled = true;
        reject(new BodyTooLargeError());
        return;
      }
      chunks.push(buf);
    });

    request.on("end", () => {
      if (settled) return;
      settled = true;
      resolve(Buffer.concat(chunks).toString("utf8"));
    });

    request.on("error", (err) => {
      if (settled) return;
      settled = true;
      reject(err);
    });
  });
}

function sendAnalyticsJson(response: ServerResponse, payload: Record<string, unknown>, statusCode: number): void {
  response.statusCode = statusCode;
  response.setHeader("Access-Control-Allow-Origin", "*");
  response.setHeader("Content-Type", "application/json; charset=utf-8");
  response.setHeader("Cache-Control", "no-store");
  response.end(JSON.stringify(payload));
}

function clientIpKey(request: IncomingMessage): string {
  const forwarded = request.headers["x-forwarded-for"];
  const raw = Array.isArray(forwarded) ? forwarded[0] : forwarded;
  if (typeof raw === "string" && raw.trim().length > 0) {
    return raw.split(",")[0]!.trim().slice(0, 64);
  }
  return request.socket?.remoteAddress ?? "unknown";
}

export function createFunnelAnalyticsHandler(options: FunnelAnalyticsHandlerOptions = {}) {
  const logger: FunnelAnalyticsLogger =
    options.logger ?? ((entry) => console.info(JSON.stringify(entry)));
  const rateLimiter = options.rateLimiter ?? new FunnelAnalyticsRateLimiter();
  const now = options.now ?? (() => new Date());
  const maxBodyBytes = options.maxBodyBytes ?? FUNNEL_ANALYTICS_MAX_BODY_BYTES;

  return async function handleFunnelAnalyticsRequest(
    request: IncomingMessage,
    response: ServerResponse,
  ): Promise<void> {
    try {
      if (!rateLimiter.allow(clientIpKey(request))) {
        sendAnalyticsJson(response, { ok: true, accepted: false, reason: "rate_limited" }, 202);
        return;
      }

      let rawText: string;
      try {
        rawText = await readBoundedBody(request, maxBodyBytes);
      } catch (err) {
        if (err instanceof BodyTooLargeError) {
          sendAnalyticsJson(response, { ok: false, error: "Payload too large" }, 413);
          return;
        }
        sendAnalyticsJson(response, { ok: true, accepted: false, reason: "read_error" }, 202);
        return;
      }

      let parsed: unknown;
      try {
        parsed = rawText.trim().length > 0 ? JSON.parse(rawText) : null;
      } catch {
        sendAnalyticsJson(response, { ok: false, error: "Invalid JSON" }, 400);
        return;
      }

      const normalized = normalizeFunnelEventPayload(parsed, now);
      if (!normalized.ok) {
        sendAnalyticsJson(response, { ok: false, error: normalized.error }, 400);
        return;
      }

      try {
        logger({
          kind: "savvy_funnel_event",
          received_at: now().toISOString(),
          ...normalized.value,
        });
      } catch {
        // Fail-open: telemetry logging failure must never fail the request.
      }

      sendAnalyticsJson(response, { ok: true, accepted: true }, 202);
    } catch {
      // Fail-open guarantee.
      if (!response.writableEnded) {
        sendAnalyticsJson(response, { ok: true, accepted: false }, 202);
      }
    }
  };
}
