import { createHash } from "node:crypto";
import type { Pool } from "pg";
import { FREE_DAILY_AI_LIMIT } from "./aiQuota.js";
import { freeSavedPlaceLimit } from "./savedPlaceLimit.js";

export const REFERRAL_MAX_INVITES = 5;
export const REFERRAL_BONUS_PLACES_PER_INVITE = 10;
export const REFERRAL_BONUS_DAILY_AI_PER_INVITE = 2;
export const REFERRAL_REDEEMER_BONUS_PLACES = 10;
export const REFERRAL_REDEEMER_BONUS_DAILY_AI = 2;

const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const CODE_LENGTH = 6;
const CODE_PREFIX = "SAVVY-";

type Queryable = Pick<Pool, "query">;

export type ReferralBonus = {
  invitedCount: number;
  creditedInvites: number;
  hasRedeemed: boolean;
  bonusPlaces: number;
  bonusDailyAI: number;
};

export type ReferralSummary = ReferralBonus & {
  code: string;
  maxInvites: number;
  effectiveFreePlaceLimit: number;
  effectiveFreeDailyAILimit: number;
  perInvitePlaces: number;
  perInviteDailyAI: number;
};

export type ReferralRedeemErrorCode =
  | "invalid_code"
  | "self_referral"
  | "already_redeemed"
  | "referral_unavailable";

export class ReferralRedeemError extends Error {
  constructor(
    readonly status: number,
    readonly code: ReferralRedeemErrorCode,
    message: string,
  ) {
    super(message);
    this.name = "ReferralRedeemError";
  }
}

export function isReferralSchemaUnavailable(error: unknown): boolean {
  const code = (error as { code?: unknown } | null)?.code;
  return code === "42P01" || code === "42703";
}

export function normalizeReferralCode(raw: string): string {
  const trimmed = raw.trim().toUpperCase().replace(/\s+/g, "");
  if (!trimmed) return "";
  if (trimmed.startsWith(CODE_PREFIX)) return trimmed;
  if (/^[A-Z2-9]{6}$/.test(trimmed)) return `${CODE_PREFIX}${trimmed}`;
  return trimmed;
}

/// Deterministic, human-friendly code (`SAVVY-XXXXXX`, omitting ambiguous 0/O/1/I).
export function deriveReferralCode(userId: string, salt = 0): string {
  const digest = createHash("sha256")
    .update(`com.wanderly.app:referral-code:v1\0${userId}\0${salt}`)
    .digest();
  let chars = "";
  for (let i = 0; i < CODE_LENGTH; i += 1) {
    chars += CODE_ALPHABET[digest[i]! % CODE_ALPHABET.length];
  }
  return `${CODE_PREFIX}${chars}`;
}

export function computeReferralBonus(invitedCount: number, hasRedeemed: boolean): ReferralBonus {
  const safeInvited = Math.max(0, Math.trunc(invitedCount));
  const creditedInvites = Math.min(REFERRAL_MAX_INVITES, safeInvited);
  const bonusPlaces =
    creditedInvites * REFERRAL_BONUS_PLACES_PER_INVITE +
    (hasRedeemed ? REFERRAL_REDEEMER_BONUS_PLACES : 0);
  const bonusDailyAI =
    creditedInvites * REFERRAL_BONUS_DAILY_AI_PER_INVITE +
    (hasRedeemed ? REFERRAL_REDEEMER_BONUS_DAILY_AI : 0);
  return {
    invitedCount: safeInvited,
    creditedInvites,
    hasRedeemed,
    bonusPlaces,
    bonusDailyAI,
  };
}

export const ZERO_REFERRAL_BONUS: ReferralBonus = computeReferralBonus(0, false);

export async function ensureReferralCodeForUser(db: Queryable, userId: string): Promise<string> {
  const existing = await db.query<{ code: string }>(
    "select code from referral_codes where user_id = $1",
    [userId],
  );
  if (existing.rows[0]?.code) return existing.rows[0].code;

  for (let salt = 0; salt < 5; salt += 1) {
    const candidate = deriveReferralCode(userId, salt);
    const inserted = await db.query<{ code: string }>(
      `insert into referral_codes (user_id, code)
       values ($1, $2)
       on conflict do nothing
       returning code`,
      [userId, candidate],
    );
    if (inserted.rows[0]?.code) return inserted.rows[0].code;
    const retryExisting = await db.query<{ code: string }>(
      "select code from referral_codes where user_id = $1",
      [userId],
    );
    if (retryExisting.rows[0]?.code) return retryExisting.rows[0].code;
  }
  throw new ReferralRedeemError(503, "referral_unavailable", "Unable to assign referral code");
}

export async function referralBonusForUser(db: Queryable, userId: string): Promise<ReferralBonus> {
  try {
    const { rows } = await db.query<{ invited_count: number | string; has_redeemed: boolean }>(
      `select
         (select count(*)::int from referral_redemptions where inviter_user_id = $1) as invited_count,
         exists(select 1 from referral_redemptions where redeemer_user_id = $1) as has_redeemed`,
      [userId],
    );
    const row = rows[0];
    return computeReferralBonus(Number(row?.invited_count ?? 0), Boolean(row?.has_redeemed));
  } catch (error) {
    if (isReferralSchemaUnavailable(error)) {
      return ZERO_REFERRAL_BONUS;
    }
    throw error;
  }
}

export async function getReferralSummaryForUser(db: Queryable, userId: string): Promise<ReferralSummary> {
  const [code, bonus] = await Promise.all([
    ensureReferralCodeForUser(db, userId),
    referralBonusForUser(db, userId),
  ]);
  return {
    code,
    ...bonus,
    maxInvites: REFERRAL_MAX_INVITES,
    effectiveFreePlaceLimit: freeSavedPlaceLimit + bonus.bonusPlaces,
    effectiveFreeDailyAILimit: FREE_DAILY_AI_LIMIT + bonus.bonusDailyAI,
    perInvitePlaces: REFERRAL_BONUS_PLACES_PER_INVITE,
    perInviteDailyAI: REFERRAL_BONUS_DAILY_AI_PER_INVITE,
  };
}

export async function redeemReferralCode(
  db: Queryable,
  redeemerUserId: string,
  rawCode: string,
): Promise<ReferralSummary> {
  const normalized = normalizeReferralCode(rawCode);
  if (!normalized) {
    throw new ReferralRedeemError(400, "invalid_code", "Please enter a valid referral code.");
  }

  const lookup = await db.query<{ user_id: string; code: string }>(
    "select user_id, code from referral_codes where code = $1",
    [normalized],
  );
  const inviter = lookup.rows[0];
  if (!inviter) {
    throw new ReferralRedeemError(404, "invalid_code", "Referral code not found.");
  }
  if (inviter.user_id === redeemerUserId) {
    throw new ReferralRedeemError(400, "self_referral", "You cannot redeem your own referral code.");
  }

  const inserted = await db.query<{ redeemer_user_id: string }>(
    `insert into referral_redemptions (redeemer_user_id, inviter_user_id, code)
     values ($1, $2, $3)
     on conflict (redeemer_user_id) do nothing
     returning redeemer_user_id`,
    [redeemerUserId, inviter.user_id, inviter.code],
  );
  if (inserted.rows.length === 0) {
    throw new ReferralRedeemError(409, "already_redeemed", "You have already redeemed a referral code.");
  }

  return getReferralSummaryForUser(db, redeemerUserId);
}

export async function deleteReferralDataForUser(db: Queryable, userId: string): Promise<void> {
  try {
    await db.query(
      "delete from referral_redemptions where redeemer_user_id = $1 or inviter_user_id = $1",
      [userId],
    );
    await db.query("delete from referral_codes where user_id = $1", [userId]);
  } catch (error) {
    if (isReferralSchemaUnavailable(error)) {
      return;
    }
    throw error;
  }
}
