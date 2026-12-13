import { createHash } from "node:crypto";
import { canonicalSourceURL } from "./linkPlaceIntelligence.js";
import type { SemanticExtractionCache } from "./socialSemanticExtraction.js";

type Queryable = {
  query: (text: string, values?: unknown[]) => Promise<{ rows: Record<string, unknown>[] }>;
};

const HEX_64 = /^[a-f0-9]{64}$/;
const PUBLIC_CACHE_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days
const PUBLIC_CACHE_MAX_BYTES = 64_000;
const PUBLIC_CACHE_MAX_MEM_ENTRIES = 1_000;

const sha256 = (value: string): string => createHash("sha256").update(value).digest("hex");

/**
 * Explicit provenance token required before touching the cross-user L0 cache.
 *
 * Only `verified_public_fetch` (where the server fetched the public page from an
 * allowlisted URL and zero client-supplied caption/OCR/private text entered the
 * extraction input) may read from or write to `public_url_extraction_cache`.
 * All client-supplied, mixed, or unresolved inputs MUST use `owner_private`.
 */
export type ExtractionCacheProvenance =
  | { readonly kind: "verified_public_fetch"; readonly verifiedSourceUrl: string }
  | { readonly kind: "owner_private" };

function resolveVerifiedPublicUrl(provenance: ExtractionCacheProvenance | undefined): string | undefined {
  if (!provenance || provenance.kind !== "verified_public_fetch") return undefined;
  return canonicalSourceURL(provenance.verifiedSourceUrl);
}

function isUndefinedTableError(error: unknown): boolean {
  return (
    typeof error === "object"
    && error !== null
    && (error as { code?: unknown }).code === "42P01"
  );
}

function lruSet<V>(map: Map<string, V>, key: string, value: V, maxEntries: number): void {
  if (map.has(key)) map.delete(key);
  map.set(key, value);
  while (map.size > maxEntries) {
    const oldest = map.keys().next().value;
    if (oldest === undefined) break;
    map.delete(oldest);
  }
}

function validateAndSerializeExtraction(raw: unknown): string | undefined {
  let parsed: unknown;
  let serialized: string;
  try {
    if (typeof raw === "string") {
      if (Buffer.byteLength(raw, "utf8") > PUBLIC_CACHE_MAX_BYTES) return undefined;
      parsed = JSON.parse(raw);
      serialized = raw;
    } else {
      parsed = raw;
      serialized = JSON.stringify(raw);
      if (!serialized || Buffer.byteLength(serialized, "utf8") > PUBLIC_CACHE_MAX_BYTES) return undefined;
    }
  } catch {
    return undefined;
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return undefined;
  if (!Array.isArray((parsed as { venues?: unknown }).venues)) return undefined;
  return serialized;
}

export interface PublicUrlExtractionCacheOptions {
  pool?: Queryable;
  ttlMs?: number;
  maxMemEntries?: number;
  now?: () => number;
}

/**
 * L0 Cross-User Public Social URL Extraction Cache (30-day TTL).
 *
 * Privacy invariants:
 *   - Requires explicit `verified_public_fetch` provenance with an allowlisted
 *     server-resolved `verifiedSourceUrl` AND an exact 64-hex `inputKey`.
 *   - Client-supplied caption/OCR or mixed private evidence is rejected at the
 *     type and runtime boundary and never read from or written to this cache.
 *   - Gracefully falls back to bounded in-memory LRU if the optional DB table
 *     is not yet migrated (PG 42P01), without tripping on transient DB errors.
 */
export class PublicUrlExtractionCache {
  private readonly pool?: Queryable;
  private readonly ttlMs: number;
  private readonly maxMemEntries: number;
  private readonly now: () => number;
  private readonly mem = new Map<string, { serialized: string; expiresAtMs: number }>();
  private dbTableMissing = false;

  constructor(options: PublicUrlExtractionCacheOptions = {}) {
    this.pool = options.pool;
    const rawTtl = options.ttlMs;
    this.ttlMs = typeof rawTtl === "number" && Number.isFinite(rawTtl)
      ? Math.max(60_000, rawTtl)
      : PUBLIC_CACHE_TTL_MS;
    const rawMax = options.maxMemEntries;
    this.maxMemEntries = typeof rawMax === "number" && Number.isFinite(rawMax)
      ? Math.max(16, Math.floor(rawMax))
      : PUBLIC_CACHE_MAX_MEM_ENTRIES;
    this.now = options.now ?? (() => Date.now());
  }

  async load(provenance: ExtractionCacheProvenance, inputKey: string): Promise<unknown | undefined> {
    const canonical = resolveVerifiedPublicUrl(provenance);
    if (!canonical || !HEX_64.test(inputKey)) return undefined;
    const sourceKey = sha256(canonical);
    const ck = `${sourceKey}:${inputKey}`;
    const nowMs = this.now();

    const memHit = this.mem.get(ck);
    if (memHit) {
      if (memHit.expiresAtMs > nowMs) {
        lruSet(this.mem, ck, memHit, this.maxMemEntries);
        return JSON.parse(memHit.serialized);
      }
      this.mem.delete(ck);
    }

    if (!this.pool || this.dbTableMissing) return undefined;
    try {
      const { rows } = await this.pool.query(
        `select extracted, extract(epoch from expires_at) * 1000 as expires_ms
         from public_url_extraction_cache
         where source_key = $1 and input_key = $2 and expires_at > clock_timestamp()`,
        [sourceKey, inputKey],
      );
      const row = rows[0];
      if (!row || row.extracted === undefined) return undefined;
      const rawExpires = Number(row.expires_ms);
      const expiresAtMs = Number.isFinite(rawExpires) && rawExpires > 0 ? rawExpires : nowMs + this.ttlMs;
      if (expiresAtMs <= nowMs) return undefined;
      const serialized = validateAndSerializeExtraction(row.extracted);
      if (!serialized) return undefined;
      lruSet(this.mem, ck, { serialized, expiresAtMs }, this.maxMemEntries);
      return typeof row.extracted === "string" ? JSON.parse(serialized) : row.extracted;
    } catch (error) {
      if (isUndefinedTableError(error)) this.dbTableMissing = true;
      return undefined;
    }
  }

  async save(provenance: ExtractionCacheProvenance, inputKey: string, raw: unknown): Promise<void> {
    const canonical = resolveVerifiedPublicUrl(provenance);
    if (!canonical || !HEX_64.test(inputKey)) return;
    const serialized = validateAndSerializeExtraction(raw);
    if (!serialized) return;
    const sourceKey = sha256(canonical);
    const ck = `${sourceKey}:${inputKey}`;
    const expiresAtMs = this.now() + this.ttlMs;

    lruSet(this.mem, ck, { serialized, expiresAtMs }, this.maxMemEntries);

    if (!this.pool || this.dbTableMissing) return;
    try {
      const ttlSeconds = Math.floor(this.ttlMs / 1000);
      await this.pool.query(
        `insert into public_url_extraction_cache(source_key, input_key, extracted, expires_at)
         values($1, $2, $3::jsonb, clock_timestamp() + ($4 || ' seconds')::interval)
         on conflict(source_key, input_key) do update set
           extracted = excluded.extracted,
           expires_at = excluded.expires_at,
           created_at = clock_timestamp()`,
        [sourceKey, inputKey, serialized, String(ttlSeconds)],
      );
    } catch (error) {
      if (isUndefinedTableError(error)) this.dbTableMissing = true;
    }
  }
}

export interface LayeredExtractionCacheStats {
  ownerHits: number;
  l0PublicHits: number;
  misses: number;
  saves: number;
}

/**
 * Composes owner-private cache with L0 cross-user public URL cache without
 * modifying or weakening owner-private isolation.
 *
 * When `provenance` is not a verified public fetch (or its URL is not allowlisted),
 * the shared L0 cache is strictly bypassed for both reads and writes.
 */
export function composeLayeredExtractionCache(options: {
  ownerCache: SemanticExtractionCache;
  publicCache: PublicUrlExtractionCache;
  provenance: ExtractionCacheProvenance;
  stats?: LayeredExtractionCacheStats;
}): SemanticExtractionCache {
  const { ownerCache, publicCache, provenance, stats } = options;
  const verifiedUrl = resolveVerifiedPublicUrl(provenance);

  if (!verifiedUrl) {
    if (!stats) return ownerCache;
    return {
      load: async (key: string) => {
        const own = await ownerCache.load(key);
        if (own !== undefined) {
          stats.ownerHits += 1;
          return own;
        }
        stats.misses += 1;
        return undefined;
      },
      save: async (key: string, raw: unknown) => {
        stats.saves += 1;
        await ownerCache.save(key, raw);
      },
    };
  }

  const verifiedProvenance: ExtractionCacheProvenance = {
    kind: "verified_public_fetch",
    verifiedSourceUrl: verifiedUrl,
  };

  return {
    load: async (key: string) => {
      const own = await ownerCache.load(key);
      if (own !== undefined) {
        if (stats) stats.ownerHits += 1;
        return own;
      }
      const shared = await publicCache.load(verifiedProvenance, key);
      if (shared !== undefined) {
        if (stats) stats.l0PublicHits += 1;
        try {
          await ownerCache.save(key, shared);
        } catch {
          /* best effort */
        }
        return shared;
      }
      if (stats) stats.misses += 1;
      return undefined;
    },
    save: async (key: string, raw: unknown) => {
      if (stats) stats.saves += 1;
      await ownerCache.save(key, raw);
      try {
        await publicCache.save(verifiedProvenance, key, raw);
      } catch {
        /* public cache errors must never break owner analysis */
      }
    },
  };
}
