export const FREE_DAILY_AI_LIMIT = 10;
export const DAILY_AI_QUOTA_MAX_TRACKED_USERS = 20_000;

export type AIQuotaTier = "free" | "pro";
export type DailyAIQuotaStorage = "db" | "memory";

export type DailyAIQuotaQueryable = {
  query(sql: string, values?: readonly unknown[]): Promise<{ rows: Array<Record<string, unknown>> }>;
};

export type DailyAIQuotaDecision =
  | {
      allowed: true;
      tier: "pro";
      limit: null;
      used: 0;
      remaining: null;
      resetAt: string;
      dayKey: string;
    }
  | {
      allowed: true;
      tier: "free";
      limit: number;
      used: number;
      remaining: number;
      resetAt: string;
      dayKey: string;
      storage: DailyAIQuotaStorage;
    }
  | {
      allowed: false;
      tier: "free";
      limit: number;
      used: number;
      remaining: 0;
      resetAt: string;
      retryAfterSeconds: number;
      dayKey: string;
      storage: DailyAIQuotaStorage;
    };

export type DailyAILimitExceededBody = {
  code: "daily_ai_limit_reached";
  error: string;
  limit: number;
  used: number;
  resetAt: string;
};

export class DailyAIQuotaUnavailableError extends Error {
  readonly status = 503;
  readonly code = "daily_ai_quota_unavailable" as const;

  constructor(message = "Daily AI quota service is temporarily unavailable") {
    super(message);
    this.name = "DailyAIQuotaUnavailableError";
  }
}

function isUndefinedTableError(error: unknown): boolean {
  return typeof error === "object"
    && error !== null
    && (error as { code?: unknown }).code === "42P01";
}

export type DailyAIQuotaStoreOptions = {
  pool?: DailyAIQuotaQueryable;
  freeLimit?: number;
  maxTrackedUsers?: number;
  now?: () => number;
};

function utcDayWindow(nowMs: number): { dayKey: string; resetAtMs: number; resetAt: string } {
  const date = new Date(nowMs);
  const year = date.getUTCFullYear();
  const month = date.getUTCMonth();
  const day = date.getUTCDate();
  const dayKey = `${year}-${String(month + 1).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
  const resetAtMs = Date.UTC(year, month, day + 1, 0, 0, 0, 0);
  return { dayKey, resetAtMs, resetAt: new Date(resetAtMs).toISOString() };
}

type UserDayCounter = {
  dayKey: string;
  used: number;
};

export class DailyAIQuotaStore {
  readonly freeLimit: number;
  private readonly pool?: DailyAIQuotaQueryable;
  private readonly maxTrackedUsers: number;
  private readonly now: () => number;
  private readonly counters = new Map<string, UserDayCounter>();

  constructor(options: DailyAIQuotaStoreOptions = {}) {
    this.pool = options.pool;
    this.freeLimit = options.freeLimit ?? FREE_DAILY_AI_LIMIT;
    this.maxTrackedUsers = options.maxTrackedUsers ?? DAILY_AI_QUOTA_MAX_TRACKED_USERS;
    this.now = options.now ?? Date.now;
  }

  async consume(userId: string, tier: AIQuotaTier, bonusLimit = 0): Promise<DailyAIQuotaDecision> {
    const nowMs = this.now();
    const { dayKey, resetAtMs, resetAt } = utcDayWindow(nowMs);
    const effectiveLimit = this.freeLimit + Math.max(0, Math.trunc(bonusLimit));

    if (tier === "pro") {
      return {
        allowed: true,
        tier: "pro",
        limit: null,
        used: 0,
        remaining: null,
        resetAt,
        dayKey,
      };
    }

    if (this.pool) {
      try {
        const { rows } = await this.pool.query(
          `insert into daily_ai_quota_usage (user_id, utc_day, used_count, updated_at)
           values ($1, $2::date, 1, now())
           on conflict (user_id, utc_day) do update
             set used_count = daily_ai_quota_usage.used_count + 1,
                 updated_at = now()
             where daily_ai_quota_usage.used_count < $3
           returning used_count`,
          [userId, dayKey, effectiveLimit],
        );
        if (rows.length > 0) {
          const used = Math.max(1, Number(rows[0]?.used_count ?? 1));
          return {
            allowed: true,
            tier: "free",
            limit: effectiveLimit,
            used,
            remaining: Math.max(0, effectiveLimit - used),
            resetAt,
            dayKey,
            storage: "db",
          };
        }
        const retryAfterSeconds = Math.max(1, Math.ceil((resetAtMs - nowMs) / 1_000));
        return {
          allowed: false,
          tier: "free",
          limit: effectiveLimit,
          used: effectiveLimit,
          remaining: 0,
          resetAt,
          retryAfterSeconds,
          dayKey,
          storage: "db",
        };
      } catch (error) {
        // Fall back to the bounded in-memory counter ONLY when the migration
        // table is absent (PostgreSQL 42P01). Transient DB outages MUST fail
        // closed (503) rather than granting a fresh 10/10 per-replica bucket.
        if (!isUndefinedTableError(error)) {
          throw new DailyAIQuotaUnavailableError();
        }
      }
    }

    return this.consumeInMemory(userId, nowMs, dayKey, resetAtMs, resetAt, effectiveLimit);
  }

  /// Refund a consumed slot on the exact storage backend that reserved it
  /// (`"db"` refunds Postgres only; `"memory"` refunds the in-memory counter
  /// only) so transient DB outages/recoveries never corrupt persisted counts.
  async refund(
    userId: string,
    dayKey: string,
    storage: DailyAIQuotaStorage = this.pool ? "db" : "memory",
  ): Promise<DailyAIQuotaDecision> {
    const nowMs = this.now();
    const { resetAt } = utcDayWindow(nowMs);

    if (storage === "db") {
      if (this.pool) {
        try {
          const { rows } = await this.pool.query(
            `update daily_ai_quota_usage
             set used_count = greatest(used_count - 1, 0),
                 updated_at = now()
             where user_id = $1 and utc_day = $2::date
             returning used_count`,
            [userId, dayKey],
          );
          const used = rows.length > 0 ? Math.max(0, Number(rows[0]?.used_count ?? 0)) : 0;
          return {
            allowed: true,
            tier: "free",
            limit: this.freeLimit,
            used,
            remaining: Math.max(0, this.freeLimit - used),
            resetAt,
            dayKey,
            storage: "db",
          };
        } catch {
          // Do not mutate the in-memory fallback map for a DB reservation.
        }
      }
      return {
        allowed: true,
        tier: "free",
        limit: this.freeLimit,
        used: 0,
        remaining: this.freeLimit,
        resetAt,
        dayKey,
        storage: "db",
      };
    }

    const existing = this.counters.get(userId);
    let nextUsed = 0;
    if (existing && existing.dayKey === dayKey) {
      if (existing.used <= 1) {
        this.counters.delete(userId);
        nextUsed = 0;
      } else {
        existing.used -= 1;
        nextUsed = existing.used;
      }
    }
    return {
      allowed: true,
      tier: "free",
      limit: this.freeLimit,
      used: nextUsed,
      remaining: Math.max(0, this.freeLimit - nextUsed),
      resetAt,
      dayKey,
      storage: "memory",
    };
  }

  get trackedUserCount(): number {
    return this.counters.size;
  }

  private consumeInMemory(
    userId: string,
    nowMs: number,
    dayKey: string,
    resetAtMs: number,
    resetAt: string,
    effectiveLimit: number = this.freeLimit,
  ): DailyAIQuotaDecision {
    const existing = this.counters.get(userId);
    const currentUsed = existing && existing.dayKey === dayKey ? existing.used : 0;

    if (currentUsed >= effectiveLimit) {
      const retryAfterSeconds = Math.max(1, Math.ceil((resetAtMs - nowMs) / 1_000));
      return {
        allowed: false,
        tier: "free",
        limit: effectiveLimit,
        used: currentUsed,
        remaining: 0,
        resetAt,
        retryAfterSeconds,
        dayKey,
        storage: "memory",
      };
    }

    if (!existing) {
      this.evictIfFull(dayKey);
    } else {
      this.counters.delete(userId);
    }

    const nextUsed = currentUsed + 1;
    this.counters.set(userId, { dayKey, used: nextUsed });

    return {
      allowed: true,
      tier: "free",
      limit: effectiveLimit,
      used: nextUsed,
      remaining: Math.max(0, effectiveLimit - nextUsed),
      resetAt,
      dayKey,
      storage: "memory",
    };
  }

  private evictIfFull(currentDayKey: string): void {
    if (this.counters.size < this.maxTrackedUsers) return;
    for (const [key, entry] of this.counters) {
      if (entry.dayKey !== currentDayKey) {
        this.counters.delete(key);
      }
    }
    while (this.counters.size >= this.maxTrackedUsers) {
      const oldestKey = this.counters.keys().next().value;
      if (oldestKey === undefined) break;
      this.counters.delete(oldestKey);
    }
  }
}

export function dailyAILimitExceededBody(
  decision: Extract<DailyAIQuotaDecision, { allowed: false }>,
): DailyAILimitExceededBody {
  return {
    code: "daily_ai_limit_reached",
    error: `Daily free Savvy AI limit reached (${decision.limit}/day). Upgrade to Savvy Pro for unlimited AI.`,
    limit: decision.limit,
    used: decision.used,
    resetAt: decision.resetAt,
  };
}

export function applyDailyAIQuotaHeaders(
  response: { setHeader(name: string, value: string): unknown },
  decision: DailyAIQuotaDecision,
): void {
  response.setHeader("X-Savvy-AI-Tier", decision.tier);
  if (decision.tier === "pro") {
    response.setHeader("X-Savvy-AI-Limit", "unlimited");
    response.setHeader("X-Savvy-AI-Remaining", "unlimited");
  } else {
    response.setHeader("X-Savvy-AI-Limit", String(decision.limit));
    response.setHeader("X-Savvy-AI-Remaining", String(decision.remaining));
  }
}
