import { X509Certificate } from "node:crypto";
import { importX509, jwtVerify, decodeProtectedHeader, type JWTPayload } from "jose";

/// SHA-256 fingerprint of Apple Root CA - G3, the anchor for App Store Server
/// API signed data.
///
/// Pinning the fingerprint is what makes chain validation meaningful: without
/// it, any self-signed chain with a well-formed payload would be accepted and
/// anyone could mint themselves a Pro entitlement.
export const APPLE_ROOT_CA_G3_SHA256 =
  "63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79";

export const proEntitlementPolicy = {
  policyVersion: "pro-entitlement-v0",
  /// Monthly model allowance. Pro does not raise this — unlimited saved
  /// places is the only Pro benefit. The number is inherited from
  /// `betaUsageQuotaPolicy` and is still an unvalidated placeholder.
  freeMonthlyLimitUnits: 20,
  proMonthlyLimitUnits: 20,
  /// A transaction signed for a different app is not evidence about this user.
  expectedBundleID: "com.wanderly.app",
  productIDs: ["savvy.pro.annual", "savvy.pro.monthly"],
} as const;

export type ProEntitlementStatus = "active" | "expired" | "revoked" | "none";

export type VerifiedAppleTransaction = {
  originalTransactionId: string;
  transactionId: string;
  appAccountToken: string | null;
  productId: string;
  bundleId: string;
  purchaseDateMs: number;
  signedDateMs: number;
  expiresDateMs: number | null;
  revocationDateMs: number | null;
  environment: string;
  /** Analytics only. Never used by statusFor, ownership or entitlement ordering. */
  trialEvidence?: "trial" | "paid_renewal";
};

/// Resolve tier from stored entitlement state.
///
/// Deliberately time-based rather than trusting a stored boolean: a renewal or
/// cancellation notification can be missed, but an expiry timestamp cannot lie.
export function resolveTier(
  row: { status: ProEntitlementStatus; expires_at: string | Date | null } | undefined,
  now: Date = new Date(),
): "free" | "pro" {
  if (!row || row.status !== "active" || !row.expires_at) return "free";
  const expiresMs = row.expires_at instanceof Date
    ? row.expires_at.getTime() : Date.parse(row.expires_at);
  return Number.isFinite(now.getTime()) && Number.isFinite(expiresMs) && expiresMs > now.getTime()
    ? "pro" : "free";
}

export function monthlyLimitUnits(_tier: "free" | "pro"): number {
  return proEntitlementPolicy.freeMonthlyLimitUnits;
}

/// Verify a StoreKit 2 signed transaction (JWS carrying an x5c chain).
///
/// Fails closed at every step. A malformed chain, broken signature, unpinned
/// root, wrong bundle ID, or unexpected product yields `null` rather than a
/// partially trusted result: granting Pro incorrectly is worse than making a
/// legitimate buyer press Restore.
export async function verifyAppleSignedTransaction(
  signedTransaction: string,
  options: {
    expectedBundleID?: string;
    allowedProductIDs?: readonly string[];
    /// Overridable so tests can pin their own generated root. Production must
    /// leave this alone.
    trustedRootFingerprints?: readonly string[];
    now?: Date;
  } = {},
): Promise<VerifiedAppleTransaction | null> {
  const expectedBundleID = options.expectedBundleID ?? proEntitlementPolicy.expectedBundleID;
  const allowedProductIDs = options.allowedProductIDs ?? proEntitlementPolicy.productIDs;
  const trustedRoots = options.trustedRootFingerprints ?? [APPLE_ROOT_CA_G3_SHA256];
  const now = options.now ?? new Date();

  let header: ReturnType<typeof decodeProtectedHeader>;
  try {
    header = decodeProtectedHeader(signedTransaction);
  } catch {
    return null;
  }

  const chain = Array.isArray(header.x5c) ? header.x5c : null;
  // Apple sends leaf -> intermediate -> root.
  if (!chain || chain.length < 2 || !chain.every((e: unknown) => typeof e === "string" && e.length > 0)) {
    return null;
  }

  if (!verifyCertificateChain(chain, trustedRoots, now)) return null;

  let payload: JWTPayload;
  try {
    const key = await importX509(derToPem(chain[0]), header.alg ?? "ES256");
    const verified = await jwtVerify(signedTransaction, key, { currentDate: now });
    payload = verified.payload;
  } catch {
    return null;
  }

  return readAppleTransaction(payload, { expectedBundleID, allowedProductIDs });
}

/// Shared claim validation for client transactions and nested notification data.
/// These products are subscriptions: absent/malformed expiry is never lifetime access.
export function readAppleTransaction(
  payload: JWTPayload,
  limits: { expectedBundleID: string; allowedProductIDs: readonly string[] },
): VerifiedAppleTransaction | null {
  const bundleId = stringField(payload.bundleId);
  const productId = stringField(payload.productId);
  const originalTransactionId = stringField(payload.originalTransactionId);
  const transactionId = stringField(payload.transactionId);
  const environment = stringField(payload.environment);
  const appAccountToken = payload.appAccountToken === undefined
    ? null : appleAccountToken(payload.appAccountToken);
  if (payload.appAccountToken !== undefined && appAccountToken === null) return null;
  if (bundleId !== limits.expectedBundleID || !productId || !limits.allowedProductIDs.includes(productId)) return null;
  if (!originalTransactionId || !transactionId || !environment || !["Production", "Sandbox", "Xcode"].includes(environment)) return null;

  const purchaseDateMs = appleTimestamp(payload.purchaseDate);
  const signedDateMs = appleTimestamp(payload.signedDate);
  const expiresDateMs = appleTimestamp(payload.expiresDate);
  const revocationDateMs = payload.revocationDate === undefined
    ? null : appleTimestamp(payload.revocationDate);
  if (purchaseDateMs === null || signedDateMs === null || expiresDateMs === null) return null;
  if (payload.revocationDate !== undefined && revocationDateMs === null) return null;
  if (expiresDateMs <= purchaseDateMs || signedDateMs < purchaseDateMs) return null;
  if (revocationDateMs !== null && revocationDateMs < purchaseDateMs) return null;

  // Only classify signed, purchased periods. Missing optional fields leave
  // access unchanged and never imply payment from a product ID or offer alone.
  let trialEvidence: VerifiedAppleTransaction["trialEvidence"];
  if (environment === "Production" && revocationDateMs === null && payload.inAppOwnershipType === "PURCHASED") {
    if (transactionId === originalTransactionId && payload.transactionReason === "PURCHASE"
        && payload.offerType === 1 && payload.offerDiscountType === "FREE_TRIAL" && payload.price === 0) {
      trialEvidence = "trial";
    } else if (transactionId !== originalTransactionId && payload.transactionReason === "RENEWAL"
        && payload.offerDiscountType !== "FREE_TRIAL" && typeof payload.price === "number"
        && Number.isSafeInteger(payload.price) && payload.price > 0) {
      trialEvidence = "paid_renewal";
    }
  }
  return { originalTransactionId, transactionId, appAccountToken, productId, bundleId, trialEvidence,
    purchaseDateMs, signedDateMs, expiresDateMs, revocationDateMs, environment };
}

function appleAccountToken(value: unknown): string | null {
  return typeof value === "string"
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)
    ? value.toLowerCase() : null;
}

/// Apple timestamps are integer milliseconds. Bound them to JS Date's range so
/// a signed malformed value cannot throw at persistence or imply no expiry.
export function appleTimestamp(value: unknown): number | null {
  return typeof value === "number" && Number.isSafeInteger(value)
    && value >= 0 && value <= 8_640_000_000_000_000 ? value : null;
}

export function statusFor(
  transaction: VerifiedAppleTransaction,
  now: Date = new Date(),
): ProEntitlementStatus {
  if (transaction.revocationDateMs !== null) return "revoked";
  if (transaction.expiresDateMs === null || appleTimestamp(transaction.expiresDateMs) === null) return "expired";
  if (transaction.expiresDateMs !== null && transaction.expiresDateMs <= now.getTime()) {
    return "expired";
  }
  return "active";
}

/// Walk leaf -> intermediate -> root, verifying each signature and validity
/// window, then require the root's fingerprint to be pinned.
export function verifyCertificateChain(
  chain: readonly string[],
  trustedRootFingerprints: readonly string[],
  now: Date = new Date(),
): boolean {
  let certs: X509Certificate[];
  try {
    certs = chain.map((der) => new X509Certificate(Buffer.from(der, "base64")));
  } catch {
    return false;
  }

  for (const cert of certs) {
    const from = Date.parse(cert.validFrom);
    const to = Date.parse(cert.validTo);
    if (!Number.isFinite(from) || !Number.isFinite(to)) return false;
    if (now.getTime() < from || now.getTime() > to) return false;
  }

  // Each certificate must be issued and signed by the next one up.
  for (let i = 0; i < certs.length - 1; i += 1) {
    const child = certs[i];
    const parent = certs[i + 1];
    if (!child.checkIssued(parent)) return false;
    if (!child.verify(parent.publicKey)) return false;
  }

  const root = certs[certs.length - 1];
  // The anchor must be self-signed and pinned. Either check alone is
  // insufficient: self-signed proves structure, the fingerprint proves identity.
  if (!root.verify(root.publicKey)) return false;

  const normalized = normalizeFingerprint(root.fingerprint256);
  return trustedRootFingerprints.some((expected) => normalizeFingerprint(expected) === normalized);
}

function normalizeFingerprint(value: string): string {
  return value.replace(/:/g, "").trim().toUpperCase();
}

function derToPem(der: string): string {
  const lines = der.match(/.{1,64}/g)?.join("\n") ?? der;
  return `-----BEGIN CERTIFICATE-----\n${lines}\n-----END CERTIFICATE-----\n`;
}

function stringField(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value : null;
}
