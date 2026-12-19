import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  REFERRAL_MAX_INVITES,
  computeReferralBonus,
  deleteReferralDataForUser,
  deriveReferralCode,
  getReferralSummaryForUser,
  normalizeReferralCode,
  redeemReferralCode,
  ReferralRedeemError,
} from "./referralRewards.js";
import { planClipListSave } from "./clipListSave.js";

test("deriveReferralCode is deterministic, uppercase, and avoids ambiguous characters", () => {
  const a1 = deriveReferralCode("did:privy:user-alpha");
  const a2 = deriveReferralCode("did:privy:user-alpha");
  const b = deriveReferralCode("did:privy:user-beta");
  assert.equal(a1, a2);
  assert.notEqual(a1, b);
  assert.match(a1, /^SAVVY-[A-HJ-NP-Z2-9]{6}$/);
  assert.equal(normalizeReferralCode(" savvy-ab23cd "), "SAVVY-AB23CD");
  assert.equal(normalizeReferralCode("ab23cd"), "SAVVY-AB23CD");
});

test("computeReferralBonus caps inviter rewards at 5 friends while preserving redeemer bonus", () => {
  const zero = computeReferralBonus(0, false);
  assert.deepEqual(zero, {
    invitedCount: 0,
    creditedInvites: 0,
    hasRedeemed: false,
    bonusPlaces: 0,
    bonusDailyAI: 0,
  });

  const three = computeReferralBonus(3, false);
  assert.equal(three.bonusPlaces, 30);
  assert.equal(three.bonusDailyAI, 6);

  const capped = computeReferralBonus(10, false);
  assert.equal(capped.invitedCount, 10);
  assert.equal(capped.creditedInvites, REFERRAL_MAX_INVITES);
  assert.equal(capped.bonusPlaces, 50);
  assert.equal(capped.bonusDailyAI, 10);

  const redeemerPlusTwo = computeReferralBonus(2, true);
  assert.equal(redeemerPlusTwo.bonusPlaces, 30);
  assert.equal(redeemerPlusTwo.bonusDailyAI, 6);
});

test("redeemReferralCode enforces valid code, no self-referral, one redemption per user, and 5-invite cap", async () => {
  const codes = new Map<string, string>(); // userId -> code
  const redemptions = new Map<string, { inviter: string; code: string }>(); // redeemer -> inviter

  const db = {
    async query(sql: string, params: unknown[] = []) {
      const text = sql.replace(/\s+/g, " ").trim().toLowerCase();
      if (text.startsWith("select code from referral_codes where user_id = $1")) {
        const code = codes.get(String(params[0]));
        return { rows: code ? [{ code }] : [] };
      }
      if (text.startsWith("insert into referral_codes")) {
        const userId = String(params[0]);
        const code = String(params[1]);
        if (codes.has(userId) || [...codes.values()].includes(code)) {
          return { rows: [] };
        }
        codes.set(userId, code);
        return { rows: [{ code }] };
      }
      if (text.startsWith("select user_id, code from referral_codes where code = $1")) {
        const target = String(params[0]);
        for (const [userId, code] of codes.entries()) {
          if (code === target) return { rows: [{ user_id: userId, code }] };
        }
        return { rows: [] };
      }
      if (text.startsWith("insert into referral_redemptions")) {
        const redeemer = String(params[0]);
        const inviter = String(params[1]);
        const code = String(params[2]);
        if (redemptions.has(redeemer)) return { rows: [] };
        redemptions.set(redeemer, { inviter, code });
        return { rows: [{ redeemer_user_id: redeemer }] };
      }
      if (text.includes("from referral_redemptions where inviter_user_id = $1")) {
        const userId = String(params[0]);
        let invited = 0;
        for (const entry of redemptions.values()) {
          if (entry.inviter === userId) invited += 1;
        }
        return { rows: [{ invited_count: invited, has_redeemed: redemptions.has(userId) }] };
      }
      throw new Error(`Unexpected SQL in referral test: ${sql}`);
    },
  };

  const inviterSummary = await getReferralSummaryForUser(db as never, "did:privy:inviter");
  assert.equal(inviterSummary.effectiveFreePlaceLimit, 50);
  assert.equal(inviterSummary.effectiveFreeDailyAILimit, 10);

  // Self-referral rejected
  await assert.rejects(
    () => redeemReferralCode(db as never, "did:privy:inviter", inviterSummary.code),
    (err: unknown) => err instanceof ReferralRedeemError && err.code === "self_referral",
  );

  // Unknown code rejected
  await assert.rejects(
    () => redeemReferralCode(db as never, "did:privy:friend-1", "SAVVY-ZZZZZZ"),
    (err: unknown) => err instanceof ReferralRedeemError && err.code === "invalid_code",
  );

  // 6 friends redeem inviter's code: every friend gets +10/+2, inviter caps at 5 (+50/+10)
  for (let i = 1; i <= 6; i += 1) {
    const friendSummary = await redeemReferralCode(db as never, `did:privy:friend-${i}`, inviterSummary.code);
    assert.equal(friendSummary.hasRedeemed, true);
    assert.equal(friendSummary.effectiveFreePlaceLimit, 60);
    assert.equal(friendSummary.effectiveFreeDailyAILimit, 12);
  }

  // Second redemption by same friend rejected
  await assert.rejects(
    () => redeemReferralCode(db as never, "did:privy:friend-1", inviterSummary.code),
    (err: unknown) => err instanceof ReferralRedeemError && err.code === "already_redeemed",
  );

  const afterSix = await getReferralSummaryForUser(db as never, "did:privy:inviter");
  assert.equal(afterSix.invitedCount, 6);
  assert.equal(afterSix.creditedInvites, 5);
  assert.equal(afterSix.effectiveFreePlaceLimit, 100);
  assert.equal(afterSix.effectiveFreeDailyAILimit, 20);
});

test("deleteReferralDataForUser deletes both codes and redemptions and ignores missing schema", async () => {
  const executed: Array<{ sql: string; params: unknown[] }> = [];
  const db = {
    async query(sql: string, params: unknown[] = []) {
      executed.push({ sql, params });
      return { rows: [] };
    },
  };
  await deleteReferralDataForUser(db as never, "did:privy:leaving");
  assert.equal(executed.length, 2);
  assert.match(executed[0]!.sql, /delete from referral_redemptions/i);
  assert.match(executed[1]!.sql, /delete from referral_codes/i);

  const missingTableDb = {
    async query() {
      throw Object.assign(new Error("missing"), { code: "42P01" });
    },
  };
  await deleteReferralDataForUser(missingTableDb as never, "did:privy:leaving");
});

test("server.ts excludes /v0/referrals/me from public referral route, passes referral limit to planClipListSave, and cleans referral data on account deletion", () => {
  const serverSource = readFileSync(new URL("../src/server.ts", import.meta.url), "utf8");
  assert.match(
    serverSource,
    /request\.method === "GET" && resource === "referrals" && !\(isV0 && \(id === "me" \|\| id === "redeem"\)\)/,
  );
  assert.match(
    serverSource,
    /effectiveFreeSavedPlaceLimitForTransaction\(client, userId\)[\s\S]*planClipListSave\(\{[\s\S]*limit:\s*effectiveFreeLimit/,
  );
  assert.match(
    serverSource,
    /deleteProfile: async \(\) => \{\s*await deleteReferralDataForUser\(pool, userId\);/,
  );

  // Batch save honors referral-adjusted limit > 50
  const plan = planClipListSave({
    items: [{ name: "Cafe 51", latitude: 25.03, longitude: 121.56 }],
    existingIdentities: [],
    savedPlaceCount: 50,
    limit: 60,
  });
  assert.equal(plan.newlySaved, 1);
  assert.equal(plan.overCap, 0);
  assert.equal(plan.limit, 60);
});
