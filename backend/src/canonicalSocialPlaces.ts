import { readFile, stat } from "node:fs/promises";
import { resolve } from "node:path";
import type { Pool, PoolClient } from "pg";

export const CANONICAL_SCHEMA_VERSION = "1.0" as const;

export const REGION_JURISDICTIONS = ["CN_MAINLAND", "TW", "HK_MO", "GLOBAL"] as const;
export type RegionJurisdiction = (typeof REGION_JURISDICTIONS)[number];

export const CANONICAL_PLACE_CATEGORIES = [
  "restaurant", "cafe", "dessert", "bar", "night_market",
  "attraction", "hotel", "shopping", "street_walk", "other",
] as const;
export type CanonicalPlaceCategory = (typeof CANONICAL_PLACE_CATEGORIES)[number];

export const COORD_PRECISIONS = ["rooftop", "street", "station_anchor", "city_centroid"] as const;
export type CoordPrecision = (typeof COORD_PRECISIONS)[number];

export const SOCIAL_LINK_PLATFORMS = [
  "threads", "instagram", "youtube", "xiaohongshu", "douyin", "tiktok", "reddit", "blog", "other",
] as const;
export type SocialLinkPlatform = (typeof SOCIAL_LINK_PLATFORMS)[number];

export const SOCIAL_LINK_OWNERSHIPS = ["owned", "external_public", "external_viral"] as const;
export type SocialLinkOwnership = (typeof SOCIAL_LINK_OWNERSHIPS)[number];

export const SOCIAL_LINK_TRUST_TIERS = ["verified_creator", "verified_viral", "quarantine"] as const;
export type SocialLinkTrustTier = (typeof SOCIAL_LINK_TRUST_TIERS)[number];
export type PublicTrustTier = Exclude<SocialLinkTrustTier, "quarantine">;

export const SOCIAL_LINK_RELATIONS = ["same_place", "mentions_place"] as const;
export type SocialLinkRelation = (typeof SOCIAL_LINK_RELATIONS)[number];

export const ANTI_SHILL_FLAGS = [
  "sponsored_hashtag", "promo_code_or_affiliate_shill", "opening_promo_burst",
  "excessive_hype_no_caveat", "brand_self_promo", "unverified_new_account",
] as const;
export type AntiShillFlag = (typeof ANTI_SHILL_FLAGS)[number];

export const PAYMENT_SUPPORT_VALUES = [
  "alipay_foreign_card", "wechat_pay_foreign_card", "cash_cny",
  "unionpay", "visa_mastercard", "unknown",
] as const;
export type PaymentSupportValue = (typeof PAYMENT_SUPPORT_VALUES)[number];

export const ORDERING_MODES = [
  "wechat_mini_program", "alipay_mini_program", "qr_table_order",
  "counter_verbal", "paper_menu", "unknown",
] as const;
export type OrderingMode = (typeof ORDERING_MODES)[number];

export const BOOKING_FRICTIONS = [
  "walk_in_ok", "queue_number_on_site", "wechat_queue_needed",
  "china_phone_required", "passport_online_booking", "unknown",
] as const;
export type BookingFriction = (typeof BOOKING_FRICTIONS)[number];

export type Coordinate = {
  lat: number;
  lng: number;
};

export type LocalizedNames = {
  zh_hant: string | null;
  zh_hans: string | null;
  en: string | null;
};

export type ExternalRefs = {
  amap_id: string | null;
  google_place_id: string | null;
  apple_muid: string | null;
  overture_id: string | null;
  osm_id: string | null;
};

export type InboundChinaKit = {
  zh_taxi_card: string;
  nearest_metro_exit: string;
  payment_support: PaymentSupportValue[];
  ordering_mode: OrderingMode;
  booking_friction: BookingFriction;
  amap_map_url: string | null;
};

export type AntiAdBadge = {
  zero_paid_ads: boolean;
  label_zh: string;
  label_en: string;
  quarantined_count: number;
  verified_source_count: number;
};

export type MustOrderItem = {
  en: string;
  local: string;
};

export type UnbiasedConsensus = {
  summary: string;
  summary_en?: string | null;
  highlights: string[];
  highlights_en?: string[];
  caveats: string[];
  caveats_en?: string[];
  must_order?: MustOrderItem[];
  anti_ad_badge: AntiAdBadge;
  source_count: number;
  creator_count: number;
  platform_breakdown: Record<string, number>;
  freshness_updated_at: string;
  freshness_score: number;
};

export type PlaceInfo = {
  opening_hours: string | null;
  phone: string | null;
  website: string | null;
  official_socials: string[];
};

export type CoverImage = {
  url: string;
  source: "savvy_owned" | "wikimedia_commons";
  license: string | null;
  attribution: string | null;
};

export type BoundingBox = {
  minLat: number;
  minLng: number;
  maxLat: number;
  maxLng: number;
};

export type CanonicalPlace = {
  savvy_place_id: string;
  canonical_name: string;
  localized_names: LocalizedNames;
  aliases: string[];
  category: CanonicalPlaceCategory;
  amap_type_code: string | null;
  city: string;
  district: string | null;
  address: string | null;
  nearest_transit: string | null;
  region_jurisdiction: RegionJurisdiction;
  canonical_wgs84: Coordinate;
  display_gcj02: Coordinate | null;
  coord_precision: CoordPrecision;
  external_refs: ExternalRefs;
  inbound_china_kit: InboundChinaKit | null;
  unbiased_consensus: UnbiasedConsensus;
  place_info?: PlaceInfo | null;
  cover_image?: CoverImage | null;
  pack_version: string;
  updated_at: string;
};

export type ViralitySignals = {
  likes: number | null;
  replies: number | null;
  reposts: number | null;
  views: number | null;
  saves: number | null;
  engagement_score: number | null;
  is_viral_threshold_met: boolean;
};

export type ExtractedFacts = {
  signature_items: string[];
  price_note: string | null;
  hours_note: string | null;
  transit_note: string | null;
  caveat_notes: string[];
};

export type PlaceSocialLink = {
  link_id: string;
  savvy_place_id: string;
  canonical_url: string;
  platform: SocialLinkPlatform;
  creator_id: string;
  creator_handle: string;
  creator_display_name: string | null;
  ownership: SocialLinkOwnership;
  trust_tier: SocialLinkTrustTier;
  relation: SocialLinkRelation;
  anti_shill_flags: AntiShillFlag[];
  virality_signals: ViralitySignals;
  evidence_quote: string;
  extracted_facts: ExtractedFacts;
  source_title: string | null;
  published_at: string;
  freshness_weight: number;
  attribution_required: boolean;
  media_rehosted: boolean;
};

export type PublicPlaceSocialLink = Omit<PlaceSocialLink, "trust_tier"> & {
  trust_tier: PublicTrustTier;
};

export type PackCreatorMetadata = {
  creator_id: string;
  creator_handle: string;
  display_name: string | null;
  ownership: SocialLinkOwnership;
  default_trust_tier: SocialLinkTrustTier;
  platforms: SocialLinkPlatform[];
  profile_urls: Record<string, string>;
  cities: string[];
};

export type CanonicalPackPolicy = {
  zero_paid_ads: true;
  quarantine_excluded_from_public: true;
  external_copyright_mode: "facts_and_attribution_only";
  non_mainland_gcj02_strictly_null: true;
};

export type CanonicalSocialPlacePack = {
  schema_version: string;
  pack_version: string;
  generated_at: string;
  policy: CanonicalPackPolicy;
  creators: PackCreatorMetadata[];
  places: CanonicalPlace[];
  social_links: PlaceSocialLink[];
};

export type CanonicalPlaceWithSocialLinks = CanonicalPlace & {
  social_links: PublicPlaceSocialLink[];
};

export type CreatorCatalogItem = {
  creator_id: string;
  creator_handle: string;
  display_name: string | null;
  ownership: SocialLinkOwnership;
  default_trust_tier: PublicTrustTier;
  platforms: SocialLinkPlatform[];
  profile_urls: Record<string, string>;
  cities: string[];
  verified_place_count: number;
  verified_link_count: number;
};

export type CanonicalPlaceListQuery = {
  creator?: string;
  city?: string;
  jurisdiction?: RegionJurisdiction;
  category?: CanonicalPlaceCategory;
  categories?: readonly CanonicalPlaceCategory[];
  q?: string;
  bbox?: BoundingBox;
  socialOnly?: boolean;
  googlePlaceId?: string;
  amapId?: string;
  appleMuid?: string;
  limit?: number;
  offset?: number;
};

export type CanonicalPlaceMatchQuery = {
  savvyPlaceId?: string;
  googlePlaceId?: string;
  amapId?: string;
  appleMuid?: string;
  name?: string;
  city?: string;
  address?: string;
  creator?: string;
  lat?: number;
  lng?: number;
};

export type CanonicalPlacesSourceKind = "postgres" | "pack_file";

export type CanonicalPlacesListResponse = {
  schema_version: typeof CANONICAL_SCHEMA_VERSION;
  pack_version: string;
  source: CanonicalPlacesSourceKind;
  policy: CanonicalPackPolicy;
  filters: {
    creator: string | null;
    city: string | null;
    jurisdiction: RegionJurisdiction | null;
    category: CanonicalPlaceCategory | null;
    q: string | null;
    bbox?: string | null;
    social_only?: boolean;
  };
  creators: CreatorCatalogItem[];
  total: number;
  offset?: number;
  has_more?: boolean;
  next_offset?: number | null;
  places: CanonicalPlaceWithSocialLinks[];
};

export type CanonicalPlaceDetailResponse = {
  schema_version: typeof CANONICAL_SCHEMA_VERSION;
  pack_version: string;
  source: CanonicalPlacesSourceKind;
  policy: CanonicalPackPolicy;
  place: CanonicalPlaceWithSocialLinks;
};

export type CanonicalPlaceConsensusResponse = {
  schema_version: typeof CANONICAL_SCHEMA_VERSION;
  pack_version: string;
  source: CanonicalPlacesSourceKind;
  policy: CanonicalPackPolicy;
  savvy_place_id: string;
  canonical_name: string;
  region_jurisdiction: RegionJurisdiction;
  canonical_wgs84: Coordinate;
  display_gcj02: Coordinate | null;
  coord_precision: CoordPrecision;
  external_refs: ExternalRefs;
  inbound_china_kit: InboundChinaKit | null;
  unbiased_consensus: UnbiasedConsensus;
  social_links: PublicPlaceSocialLink[];
};

export type CanonicalCreatorsResponse = {
  schema_version: typeof CANONICAL_SCHEMA_VERSION;
  pack_version: string;
  source: CanonicalPlacesSourceKind;
  policy: CanonicalPackPolicy;
  creators: CreatorCatalogItem[];
};

export type CanonicalImportReport = {
  pack_version: string;
  places_upserted: number;
  aliases_upserted: number;
  verified_links_upserted: number;
  quarantined_links_upserted: number;
};

export interface CanonicalSocialPlacesStore {
  listPlaces(query: CanonicalPlaceListQuery): Promise<CanonicalPlacesListResponse>;
  getPlace(
    savvyPlaceId: string,
    creatorFilter?: string,
  ): Promise<CanonicalPlaceDetailResponse | undefined>;
  getConsensus(
    savvyPlaceId: string,
    creatorFilter?: string,
  ): Promise<CanonicalPlaceConsensusResponse | undefined>;
  matchPlace(
    query: CanonicalPlaceMatchQuery,
  ): Promise<CanonicalPlaceDetailResponse | undefined>;
  matchPlaces?(
    query: CanonicalPlaceMatchQuery,
    limit?: number,
  ): Promise<CanonicalPlaceDetailResponse[]>;
  listCreators(): Promise<CanonicalCreatorsResponse>;
}

export class CanonicalSocialPlacesInputError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CanonicalSocialPlacesInputError";
  }
}

export class CanonicalSocialPlacesUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CanonicalSocialPlacesUnavailableError";
  }
}

export const PUBLIC_PACK_POLICY: CanonicalPackPolicy = {
  zero_paid_ads: true,
  quarantine_excluded_from_public: true,
  external_copyright_mode: "facts_and_attribution_only",
  non_mainland_gcj02_strictly_null: true,
};

const savvyPlaceIdPattern = /^svp_[a-z0-9]+(?:_[a-z0-9]+)+$/;
const linkIdPattern = /^psl_[a-z0-9]{12,32}$/;
const citySlugPattern = /^[a-z0-9_-]+$/;
const creatorIdPattern = /^[a-z0-9._-]+$/;
const creatorHandlePattern = /^@[A-Za-z0-9._-]+$/;
const httpUrlPattern = /^https?:\/\//i;

const jurisdictionSet = new Set<RegionJurisdiction>(REGION_JURISDICTIONS);
const categorySet = new Set<CanonicalPlaceCategory>(CANONICAL_PLACE_CATEGORIES);
const precisionSet = new Set<CoordPrecision>(COORD_PRECISIONS);
const platformSet = new Set<SocialLinkPlatform>(SOCIAL_LINK_PLATFORMS);
const ownershipSet = new Set<SocialLinkOwnership>(SOCIAL_LINK_OWNERSHIPS);
const trustTierSet = new Set<SocialLinkTrustTier>(SOCIAL_LINK_TRUST_TIERS);
const relationSet = new Set<SocialLinkRelation>(SOCIAL_LINK_RELATIONS);
const antiShillFlagSet = new Set<AntiShillFlag>(ANTI_SHILL_FLAGS);
const paymentSupportSet = new Set<PaymentSupportValue>(PAYMENT_SUPPORT_VALUES);
const orderingModeSet = new Set<OrderingMode>(ORDERING_MODES);
const bookingFrictionSet = new Set<BookingFriction>(BOOKING_FRICTIONS);

export function safeSliceUtf16(value: string, maxLen: number): string {
  if (maxLen <= 0 || value.length === 0) return "";
  if (value.length <= maxLen) return value;
  const code = value.charCodeAt(maxLen - 1);
  // Avoid splitting a UTF-16 surrogate pair (high surrogate 0xD800..0xDBFF).
  if (code >= 0xd800 && code <= 0xdbff) {
    return value.slice(0, maxLen - 1);
  }
  return value.slice(0, maxLen);
}

const TRUST_TIER_RANK: Record<SocialLinkTrustTier, number> = {
  verified_creator: 0,
  verified_viral: 1,
  quarantine: 2,
};

const OWNERSHIP_RANK: Record<SocialLinkOwnership, number> = {
  owned: 0,
  external_public: 1,
  external_viral: 2,
};

function compareAscii(left: string, right: string): number {
  return left < right ? -1 : left > right ? 1 : 0;
}

export function isValidSavvyPlaceId(value: string): boolean {
  return value.length <= 160 && savvyPlaceIdPattern.test(value);
}

export function normalizeCreatorFilter(raw: string | undefined | null): string | undefined {
  if (!raw) return undefined;
  const cleaned = raw.trim().replace(/^@+/, "").toLowerCase();
  if (!cleaned) return undefined;
  if (!creatorIdPattern.test(cleaned) || cleaned.length > 64) {
    throw new CanonicalSocialPlacesInputError("Invalid creator filter");
  }
  return cleaned;
}

export function creatorMatchesFilter(
  creatorId: string,
  creatorHandle: string,
  normalizedFilter: string,
): boolean {
  const id = creatorId.trim().toLowerCase();
  const handle = creatorHandle.trim().replace(/^@+/, "").toLowerCase();
  const filterBare = normalizedFilter.replace(/_+$/, "");
  const idBare = id.replace(/_+$/, "");
  const handleBare = handle.replace(/_+$/, "");
  return (
    id === normalizedFilter ||
    handle === normalizedFilter ||
    (filterBare.length > 0 && (idBare === filterBare || handleBare === filterBare))
  );
}

const ASCII_PRINTABLE_RE = /^[\x20-\x7e]+$/;
const NEEDS_DIACRITIC_OR_JAMO_FOLD_RE = /[\u00c0-\u024f\u1e00-\u1eff\u0300-\u036f\u1100-\u11ff]/;
const CHAR_FOLD_MAP: Record<string, string> = {
  đ: "d",
  ð: "d",
  ø: "o",
  ß: "ss",
  臺: "台",
  麵: "面",
  麺: "面",
};
const CHAR_FOLD_RE = /[đðøß臺麵麺]/g;

export function normalizePlaceMatchText(value: string): string {
  if (ASCII_PRINTABLE_RE.test(value)) {
    return value
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, " ")
      .trim();
  }
  // Fold Latin combining diacritics (U+0300..U+036F) while re-composing Korean Hangul (NFC)
  // and preserving Japanese dakuten/handakuten (U+3099/U+309A), matching iOS normalizedMatchKey.
  const folded = NEEDS_DIACRITIC_OR_JAMO_FOLD_RE.test(value)
    ? value.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").normalize("NFC")
    : value.normalize("NFKC");
  return folded
    .toLowerCase()
    .replace(CHAR_FOLD_RE, (ch) => CHAR_FOLD_MAP[ch] ?? ch)
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .replace(/\s+/g, " ")
    .trim();
}

export function isPublicVerifiedLink(link: PlaceSocialLink): link is PublicPlaceSocialLink {
  if (link.trust_tier === "quarantine") return false;
  if (link.trust_tier !== "verified_creator" && link.trust_tier !== "verified_viral") return false;
  if (link.anti_shill_flags.length > 0) return false;
  if (link.ownership !== "owned") {
    if (!link.attribution_required || link.media_rehosted) return false;
    if (link.evidence_quote.length > 160) return false;
  }
  return true;
}

export function filterPublicSocialLinks(
  links: readonly PlaceSocialLink[],
  creatorFilter?: string,
): PublicPlaceSocialLink[] {
  const filtered: PublicPlaceSocialLink[] = [];
  for (const link of links) {
    if (!isPublicVerifiedLink(link)) continue;
    if (
      creatorFilter &&
      !creatorMatchesFilter(link.creator_id, link.creator_handle, creatorFilter)
    ) {
      continue;
    }
    filtered.push(link);
  }
  return filtered.sort(compareSocialLinks);
}

export function compareSocialLinks(
  left: PlaceSocialLink,
  right: PlaceSocialLink,
): number {
  return (
    TRUST_TIER_RANK[left.trust_tier] - TRUST_TIER_RANK[right.trust_tier] ||
    OWNERSHIP_RANK[left.ownership] - OWNERSHIP_RANK[right.ownership] ||
    right.freshness_weight - left.freshness_weight ||
    compareAscii(right.published_at, left.published_at) ||
    compareAscii(left.link_id, right.link_id)
  );
}

export function parseCanonicalSocialPlacePack(raw: unknown): CanonicalSocialPlacePack {
  const root = expectRecord(raw, "pack");
  const schemaVersion = expectNonEmptyString(root.schema_version, "schema_version", 32);
  const packVersion = expectNonEmptyString(root.pack_version, "pack_version", 64);
  const generatedAt = expectIsoTimestamp(root.generated_at, "generated_at");

  const placesRaw = Array.isArray(root.places) ? root.places : null;
  const linksRaw = Array.isArray(root.social_links) ? root.social_links : null;
  if (!placesRaw || !linksRaw) {
    throw new CanonicalSocialPlacesInputError("Pack must contain places and social_links arrays");
  }

  const seenPlaceIds = new Set<string>();
  const places: CanonicalPlace[] = [];
  for (const entry of placesRaw) {
    const place = parseCanonicalPlace(entry);
    if (seenPlaceIds.has(place.savvy_place_id)) {
      throw new CanonicalSocialPlacesInputError(
        `Duplicate savvy_place_id in pack: ${place.savvy_place_id}`,
      );
    }
    seenPlaceIds.add(place.savvy_place_id);
    places.push(place);
  }

  const seenLinkIds = new Set<string>();
  const socialLinks: PlaceSocialLink[] = [];
  for (const entry of linksRaw) {
    const link = parsePlaceSocialLink(entry);
    if (seenLinkIds.has(link.link_id)) {
      throw new CanonicalSocialPlacesInputError(`Duplicate link_id in pack: ${link.link_id}`);
    }
    seenLinkIds.add(link.link_id);
    socialLinks.push(link);
  }

  const creators: PackCreatorMetadata[] = Array.isArray(root.creators)
    ? root.creators.map(parsePackCreatorMetadata)
    : [];

  return {
    schema_version: schemaVersion,
    pack_version: packVersion,
    generated_at: generatedAt,
    policy: PUBLIC_PACK_POLICY,
    creators,
    places,
    social_links: socialLinks,
  };
}

export function parseCanonicalPlace(raw: unknown): CanonicalPlace {
  const obj = expectRecord(raw, "canonical_place");
  const savvyPlaceId = expectNonEmptyString(obj.savvy_place_id, "savvy_place_id", 160);
  if (!savvyPlaceIdPattern.test(savvyPlaceId)) {
    throw new CanonicalSocialPlacesInputError(`Invalid savvy_place_id: ${savvyPlaceId}`);
  }
  const canonicalName = expectNonEmptyString(obj.canonical_name, "canonical_name", 240);
  const category = expectEnum(obj.category, categorySet, "category");
  const city = expectNonEmptyString(obj.city, "city", 80).toLowerCase();
  if (!citySlugPattern.test(city)) {
    throw new CanonicalSocialPlacesInputError(`Invalid city slug: ${city}`);
  }
  const regionJurisdiction = expectEnum(obj.region_jurisdiction, jurisdictionSet, "region_jurisdiction");
  const canonicalWgs84 = parseCoordinate(obj.canonical_wgs84, "canonical_wgs84");
  const rawDisplayGcj02 =
    obj.display_gcj02 === null || obj.display_gcj02 === undefined
      ? null
      : parseCoordinate(obj.display_gcj02, "display_gcj02");

  if (regionJurisdiction === "CN_MAINLAND" && rawDisplayGcj02 === null) {
    throw new CanonicalSocialPlacesInputError(`CN_MAINLAND place ${savvyPlaceId} requires display_gcj02`);
  }
  if (regionJurisdiction !== "CN_MAINLAND" && rawDisplayGcj02 !== null) {
    throw new CanonicalSocialPlacesInputError(
      `Non-mainland place ${savvyPlaceId} (${regionJurisdiction}) must have display_gcj02 = null`,
    );
  }

  const coordPrecision = expectEnum(obj.coord_precision, precisionSet, "coord_precision");
  const externalRefs = parseExternalRefs(obj.external_refs);
  const inboundChinaKit =
    obj.inbound_china_kit === null || obj.inbound_china_kit === undefined
      ? null
      : parseInboundChinaKit(obj.inbound_china_kit);

  if (regionJurisdiction === "CN_MAINLAND" && inboundChinaKit === null) {
    throw new CanonicalSocialPlacesInputError(`CN_MAINLAND place ${savvyPlaceId} requires inbound_china_kit`);
  }
  if (regionJurisdiction !== "CN_MAINLAND" && inboundChinaKit !== null) {
    throw new CanonicalSocialPlacesInputError(
      `Non-mainland place ${savvyPlaceId} (${regionJurisdiction}) must have inbound_china_kit = null`,
    );
  }

  const localizedObj = isPlainObject(obj.localized_names) ? obj.localized_names : {};
  const localizedNames: LocalizedNames = {
    zh_hant: optionalNullableString(localizedObj.zh_hant, 240),
    zh_hans: optionalNullableString(localizedObj.zh_hans, 240),
    en: optionalNullableString(localizedObj.en, 240),
  };

  const aliases = uniqueNonEmptyStrings(Array.isArray(obj.aliases) ? obj.aliases : [], 240);
  const unbiasedConsensus = parseUnbiasedConsensus(obj.unbiased_consensus);
  const placeInfo = parseOptionalPlaceInfo(obj.place_info);
  const coverImage = parseOptionalCoverImage(obj.cover_image);
  const packVersion = expectNonEmptyString(obj.pack_version, "pack_version", 64);
  const updatedAt = expectIsoTimestamp(obj.updated_at, "updated_at");

  return {
    savvy_place_id: savvyPlaceId,
    canonical_name: canonicalName,
    localized_names: localizedNames,
    aliases,
    category,
    amap_type_code: optionalNullableString(obj.amap_type_code, 32),
    city,
    district: optionalNullableString(obj.district, 120),
    address: optionalNullableString(obj.address, 400),
    nearest_transit: optionalNullableString(obj.nearest_transit, 240),
    region_jurisdiction: regionJurisdiction,
    canonical_wgs84: canonicalWgs84,
    display_gcj02: rawDisplayGcj02,
    coord_precision: coordPrecision,
    external_refs: externalRefs,
    inbound_china_kit: inboundChinaKit,
    unbiased_consensus: unbiasedConsensus,
    ...(placeInfo ? { place_info: placeInfo } : {}),
    ...(coverImage ? { cover_image: coverImage } : {}),
    pack_version: packVersion,
    updated_at: updatedAt,
  };
}

export function parsePlaceSocialLink(raw: unknown): PlaceSocialLink {
  const obj = expectRecord(raw, "place_social_link");
  const linkId = expectNonEmptyString(obj.link_id, "link_id", 64);
  if (!linkIdPattern.test(linkId)) {
    throw new CanonicalSocialPlacesInputError(`Invalid link_id: ${linkId}`);
  }
  const savvyPlaceId = expectNonEmptyString(obj.savvy_place_id, "savvy_place_id", 160);
  if (!savvyPlaceIdPattern.test(savvyPlaceId)) {
    throw new CanonicalSocialPlacesInputError(`Invalid savvy_place_id: ${savvyPlaceId}`);
  }
  const rawCanonicalUrl = expectNonEmptyString(obj.canonical_url, "canonical_url", 2048);
  if (!httpUrlPattern.test(rawCanonicalUrl)) {
    throw new CanonicalSocialPlacesInputError(`Invalid canonical_url: ${rawCanonicalUrl}`);
  }
  // Normalize scheme to lowercase so it always satisfies Postgres case-sensitive `canonical_url ~ '^https?://'`.
  const canonicalUrl = rawCanonicalUrl.replace(/^https?:\/\//i, (m) => m.toLowerCase());
  const platform = expectEnum(obj.platform, platformSet, "platform");
  const creatorHandle = expectNonEmptyString(obj.creator_handle, "creator_handle", 80);
  if (!creatorHandlePattern.test(creatorHandle)) {
    throw new CanonicalSocialPlacesInputError(`Invalid creator_handle: ${creatorHandle}`);
  }
  const creatorId =
    obj.creator_id !== undefined && obj.creator_id !== null
      ? expectNonEmptyString(obj.creator_id, "creator_id", 80).toLowerCase()
      : creatorHandle.slice(1).toLowerCase();
  if (!creatorIdPattern.test(creatorId)) {
    throw new CanonicalSocialPlacesInputError(`Invalid creator_id: ${creatorId}`);
  }
  const ownership = expectEnum(obj.ownership, ownershipSet, "ownership");
  const antiShillFlags = parseAntiShillFlags(obj.anti_shill_flags);
  const rawTrustTier = expectEnum(obj.trust_tier, trustTierSet, "trust_tier");
  // Defense in depth: any non-empty anti_shill_flags forces quarantine.
  const trustTier: SocialLinkTrustTier = antiShillFlags.length > 0 ? "quarantine" : rawTrustTier;
  const relation = expectEnum(obj.relation, relationSet, "relation");
  const viralitySignals = parseViralitySignals(obj.virality_signals);
  const evidenceQuote = expectNonEmptyString(obj.evidence_quote, "evidence_quote", 220);
  const attributionRequired =
    obj.attribution_required !== undefined ? Boolean(obj.attribution_required) : ownership !== "owned";
  const mediaRehosted = obj.media_rehosted !== undefined ? Boolean(obj.media_rehosted) : false;

  if (ownership !== "owned") {
    if (!attributionRequired) {
      throw new CanonicalSocialPlacesInputError(
        `External social link ${linkId} must set attribution_required=true`,
      );
    }
    if (mediaRehosted) {
      throw new CanonicalSocialPlacesInputError(
        `External social link ${linkId} must set media_rehosted=false`,
      );
    }
    if (evidenceQuote.length > 160) {
      throw new CanonicalSocialPlacesInputError(
        `External social link ${linkId} evidence_quote exceeds 160 chars`,
      );
    }
  }

  const extractedFacts = parseExtractedFacts(obj.extracted_facts);
  const publishedAt = expectIsoTimestamp(obj.published_at, "published_at");
  const freshnessWeight = optionalBoundedNumber(obj.freshness_weight, 0, 1) ?? 1;

  return {
    link_id: linkId,
    savvy_place_id: savvyPlaceId,
    canonical_url: canonicalUrl,
    platform,
    creator_id: creatorId,
    creator_handle: creatorHandle,
    creator_display_name: optionalNullableString(obj.creator_display_name, 120),
    ownership,
    trust_tier: trustTier,
    relation,
    anti_shill_flags: antiShillFlags,
    virality_signals: viralitySignals,
    evidence_quote: evidenceQuote,
    extracted_facts: extractedFacts,
    source_title: optionalNullableString(obj.source_title, 240),
    published_at: publishedAt,
    freshness_weight: freshnessWeight,
    attribution_required: attributionRequired,
    media_rehosted: mediaRehosted,
  };
}

function buildPublicPlacePayload(
  place: CanonicalPlace,
  allLinksForPlace: readonly PlaceSocialLink[],
  creatorFilter?: string,
): CanonicalPlaceWithSocialLinks {
  const allPublicLinks = filterPublicSocialLinks(allLinksForPlace);
  const visibleLinks = creatorFilter
    ? allPublicLinks.filter((link) =>
        creatorMatchesFilter(link.creator_id, link.creator_handle, creatorFilter),
      )
    : allPublicLinks;
  const quarantinedFromLinks = allLinksForPlace.length - allPublicLinks.length;
  const quarantinedCount = Math.max(
    place.unbiased_consensus.anti_ad_badge.quarantined_count,
    quarantinedFromLinks,
  );

  // Preserve full place consensus while guaranteeing anti-ad counts and zero_paid_ads stay honest.
  const consensus: UnbiasedConsensus = {
    ...place.unbiased_consensus,
    source_count:
      allPublicLinks.length > 0
        ? allPublicLinks.length
        : place.unbiased_consensus.source_count,
    creator_count:
      allPublicLinks.length > 0
        ? new Set(allPublicLinks.map((link) => link.creator_id)).size
        : place.unbiased_consensus.creator_count,
    platform_breakdown:
      allPublicLinks.length > 0
        ? buildPlatformBreakdown(allPublicLinks)
        : place.unbiased_consensus.platform_breakdown,
    anti_ad_badge: {
      ...place.unbiased_consensus.anti_ad_badge,
      zero_paid_ads: true,
      quarantined_count: quarantinedCount,
      verified_source_count:
        allPublicLinks.length > 0
          ? allPublicLinks.length
          : place.unbiased_consensus.anti_ad_badge.verified_source_count,
    },
  };

  return {
    ...place,
    display_gcj02:
      place.region_jurisdiction === "CN_MAINLAND" ? place.display_gcj02 : null,
    inbound_china_kit:
      place.region_jurisdiction === "CN_MAINLAND" ? place.inbound_china_kit : null,
    unbiased_consensus: consensus,
    social_links: visibleLinks,
  };
}

function buildCreatorsCatalog(
  places: readonly CanonicalPlace[],
  links: readonly PlaceSocialLink[],
  packCreators: readonly PackCreatorMetadata[],
): CreatorCatalogItem[] {
  const placeCityById = new Map<string, string>();
  for (const place of places) {
    placeCityById.set(place.savvy_place_id, place.city);
  }

  const publicLinks = filterPublicSocialLinks(links);
  const byCreatorId = new Map<
    string,
    {
      meta?: PackCreatorMetadata;
      handle: string;
      displayName: string | null;
      ownership: SocialLinkOwnership;
      trustTier: PublicTrustTier;
      platforms: Set<SocialLinkPlatform>;
      cities: Set<string>;
      placeIds: Set<string>;
      linkCount: number;
    }
  >();

  for (const meta of packCreators) {
    if (meta.default_trust_tier === "quarantine") continue;
    byCreatorId.set(meta.creator_id, {
      meta,
      handle: meta.creator_handle,
      displayName: meta.display_name,
      ownership: meta.ownership,
      trustTier: meta.default_trust_tier,
      platforms: new Set(meta.platforms),
      cities: new Set(meta.cities),
      placeIds: new Set(),
      linkCount: 0,
    });
  }

  for (const link of publicLinks) {
    let entry = byCreatorId.get(link.creator_id);
    if (!entry) {
      entry = {
        handle: link.creator_handle,
        displayName: link.creator_display_name,
        ownership: link.ownership,
        trustTier: link.trust_tier,
        platforms: new Set<SocialLinkPlatform>(),
        cities: new Set<string>(),
        placeIds: new Set<string>(),
        linkCount: 0,
      };
      byCreatorId.set(link.creator_id, entry);
    }
    entry.platforms.add(link.platform);
    const city = placeCityById.get(link.savvy_place_id);
    if (city) entry.cities.add(city);
    entry.placeIds.add(link.savvy_place_id);
    entry.linkCount += 1;
    if (!entry.displayName && link.creator_display_name) {
      entry.displayName = link.creator_display_name;
    }
  }

  return [...byCreatorId.entries()]
    .map(([creatorId, entry]): CreatorCatalogItem => ({
      creator_id: creatorId,
      creator_handle: entry.handle,
      display_name: entry.displayName,
      ownership: entry.ownership,
      default_trust_tier: entry.trustTier,
      platforms: [...entry.platforms].sort(),
      profile_urls: entry.meta?.profile_urls ?? {},
      cities: [...entry.cities].sort(),
      verified_place_count: entry.placeIds.size,
      verified_link_count: entry.linkCount,
    }))
    .sort(
      (left, right) =>
        OWNERSHIP_RANK[left.ownership] - OWNERSHIP_RANK[right.ownership] ||
        right.verified_place_count - left.verified_place_count ||
        compareAscii(left.creator_id, right.creator_id),
    );
}

function buildConsensusResponse(
  detail: CanonicalPlaceDetailResponse,
): CanonicalPlaceConsensusResponse {
  const { place } = detail;
  return {
    schema_version: detail.schema_version,
    pack_version: detail.pack_version,
    source: detail.source,
    policy: detail.policy,
    savvy_place_id: place.savvy_place_id,
    canonical_name: place.canonical_name,
    region_jurisdiction: place.region_jurisdiction,
    canonical_wgs84: place.canonical_wgs84,
    display_gcj02: place.display_gcj02,
    coord_precision: place.coord_precision,
    external_refs: place.external_refs,
    inbound_china_kit: place.inbound_china_kit,
    unbiased_consensus: place.unbiased_consensus,
    social_links: place.social_links,
  };
}

function extractNormalizedPlaceNames(place: CanonicalPlace): string[] {
  const raw = [
    place.canonical_name,
    place.localized_names.zh_hant ?? "",
    place.localized_names.zh_hans ?? "",
    place.localized_names.en ?? "",
    ...place.aliases,
  ];
  const out: string[] = [];
  for (const s of raw) {
    if (!s) continue;
    const norm = normalizePlaceMatchText(s);
    if (norm) out.push(norm);
  }
  return out;
}

function buildSearchBlob(place: CanonicalPlace, normalizedNames: readonly string[]): string {
  const parts = [...normalizedNames];
  for (const extra of [place.city, place.district, place.address, place.nearest_transit]) {
    if (!extra) continue;
    const norm = normalizePlaceMatchText(extra);
    if (norm) parts.push(norm);
  }
  return parts.join("\0");
}

function makeEnvelope(source: CanonicalPlacesSourceKind, packVersion: string) {
  return {
    schema_version: CANONICAL_SCHEMA_VERSION,
    pack_version: packVersion,
    source,
    policy: PUBLIC_PACK_POLICY,
  };
}

function buildDetailResponse(
  source: CanonicalPlacesSourceKind,
  packVersion: string,
  place: CanonicalPlaceWithSocialLinks,
): CanonicalPlaceDetailResponse {
  return { ...makeEnvelope(source, packVersion), place };
}

const MATCH_COORD_RADIUS_DEG = 0.025; // ~2.7 km

function normalizeOptionalCoordPair(
  lat: number | undefined,
  lng: number | undefined,
): Coordinate | undefined {
  if (lat === undefined && lng === undefined) return undefined;
  if (
    lat === undefined ||
    lng === undefined ||
    !Number.isFinite(lat) ||
    !Number.isFinite(lng) ||
    lat < -90 ||
    lat > 90 ||
    lng < -180 ||
    lng > 180
  ) {
    throw new CanonicalSocialPlacesInputError("lat and lng must both be valid WGS-84 coordinates");
  }
  return { lat, lng };
}

function approxSquaredDegDist(a: Coordinate, b: Coordinate): number {
  const dLat = a.lat - b.lat;
  const cosLat = Math.cos((a.lat * Math.PI) / 180);
  const dLng = (a.lng - b.lng) * cosLat;
  return dLat * dLat + dLng * dLng;
}

function pickBestCandidate<T extends CanonicalPlace>(
  matches: readonly T[],
  coord: Coordinate | undefined,
): T | undefined {
  if (matches.length === 0) return undefined;
  if (!coord) return matches[0];
  let best: T | undefined;
  let bestDist = Number.POSITIVE_INFINITY;
  for (const item of matches) {
    if (
      Math.abs(item.canonical_wgs84.lat - coord.lat) > MATCH_COORD_RADIUS_DEG ||
      Math.abs(item.canonical_wgs84.lng - coord.lng) > MATCH_COORD_RADIUS_DEG
    ) {
      continue;
    }
    const d = approxSquaredDegDist(coord, item.canonical_wgs84);
    if (d < bestDist) {
      bestDist = d;
      best = item;
    }
  }
  return best;
}

function sortCandidatesByCoord<T extends CanonicalPlace>(
  matches: readonly T[],
  coord: Coordinate | undefined,
): T[] {
  if (!coord) return [...matches];
  return matches
    .filter(
      (item) =>
        Math.abs(item.canonical_wgs84.lat - coord.lat) <= MATCH_COORD_RADIUS_DEG
        && Math.abs(item.canonical_wgs84.lng - coord.lng) <= MATCH_COORD_RADIUS_DEG,
    )
    .sort(
      (a, b) =>
        approxSquaredDegDist(coord, a.canonical_wgs84) - approxSquaredDegDist(coord, b.canonical_wgs84),
    );
}

function rankNameMatchesFromList<T extends CanonicalPlace>(
  places: readonly T[],
  query: CanonicalPlaceMatchQuery,
  coord?: Coordinate,
  limit = 10,
): T[] {
  const normalizedName = query.name ? normalizePlaceMatchText(query.name) : "";
  if (normalizedName.length < 2) return [];
  const normalizedCity = query.city?.trim().toLowerCase();
  const candidates = normalizedCity ? places.filter((p) => p.city === normalizedCity) : places;
  const maxResults = Math.max(1, Math.min(25, Math.floor(limit)));
  const exactMatches: T[] = [];
  const fuzzyMatches: T[] = [];
  for (const place of candidates) {
    const names = extractNormalizedPlaceNames(place);
    if (names.includes(normalizedName)) {
      exactMatches.push(place);
    } else if (names.some((n) => n.length >= 2 && (n.includes(normalizedName) || normalizedName.includes(n)))) {
      fuzzyMatches.push(place);
    }
  }
  return [...sortCandidatesByCoord(exactMatches, coord), ...sortCandidatesByCoord(fuzzyMatches, coord)].slice(0, maxResults);
}

function rankNameMatchFromList<T extends CanonicalPlace>(
  places: readonly T[],
  query: CanonicalPlaceMatchQuery,
  coord?: Coordinate,
): T | undefined {
  const normalizedName = query.name ? normalizePlaceMatchText(query.name) : "";
  if (normalizedName.length < 2) return undefined;
  const normalizedCity = query.city?.trim().toLowerCase();
  const candidates = normalizedCity ? places.filter((p) => p.city === normalizedCity) : places;
  const withNames = candidates.map((place) => ({ place, names: extractNormalizedPlaceNames(place) }));
  const exactMatches = withNames
    .filter(({ names }) => names.includes(normalizedName))
    .map(({ place }) => place);
  const exactHit = pickBestCandidate(exactMatches, coord);
  if (exactHit) return exactHit;
  const fuzzyMatches = withNames
    .filter(({ names }) =>
      names.some((n) => n.length >= 2 && (n.includes(normalizedName) || normalizedName.includes(n))),
    )
    .map(({ place }) => place);
  return pickBestCandidate(fuzzyMatches, coord);
}

type NormalizedListQuery = {
  creator: string | undefined;
  city: string | undefined;
  jurisdiction: RegionJurisdiction | undefined;
  category: CanonicalPlaceCategory | undefined;
  categories: CanonicalPlaceCategory[] | undefined;
  q: string | undefined;
  bbox: BoundingBox | undefined;
  socialOnly: boolean;
  googlePlaceId: string | undefined;
  amapId: string | undefined;
  appleMuid: string | undefined;
  limit: number;
  offset: number;
};

function normalizeListQuery(query: CanonicalPlaceListQuery): NormalizedListQuery {
  return {
    creator: normalizeCreatorFilter(query.creator),
    city: normalizeOptionalSlug(query.city, "city"),
    jurisdiction: normalizeOptionalJurisdiction(query.jurisdiction),
    category: normalizeOptionalCategory(query.category),
    categories: normalizeOptionalCategories(query.categories),
    q: normalizeOptionalSearch(query.q),
    bbox: normalizeOptionalBbox(query.bbox),
    socialOnly: Boolean(query.socialOnly),
    googlePlaceId: query.googlePlaceId?.trim() || undefined,
    amapId: query.amapId?.trim() || undefined,
    appleMuid: query.appleMuid?.trim() || undefined,
    limit: normalizeLimit(query.limit),
    offset: normalizeOffset(query.offset),
  };
}

function buildListFilters(nq: NormalizedListQuery): CanonicalPlacesListResponse["filters"] {
  return {
    creator: nq.creator ?? null,
    city: nq.city ?? null,
    jurisdiction: nq.jurisdiction ?? null,
    category: nq.category ?? null,
    q: nq.q ?? null,
    ...(nq.bbox ? { bbox: formatBbox(nq.bbox) } : {}),
    ...(nq.socialOnly ? { social_only: true } : {}),
  };
}

function applyCreatorView(
  payload: CanonicalPlaceWithSocialLinks,
  creator: string | undefined,
): CanonicalPlaceWithSocialLinks {
  if (!creator) return payload;
  return {
    ...payload,
    social_links: payload.social_links.filter((link) =>
      creatorMatchesFilter(link.creator_id, link.creator_handle, creator),
    ),
  };
}

type SearchIndex = {
  searchBlobById: Map<string, string>;
  exactNameMap: Map<string, CanonicalPlaceWithSocialLinks[]>;
  normalizedNamesById: Map<string, string[]>;
};

type IndexedCanonicalPack = {
  packVersion: string;
  sortedPayloads: CanonicalPlaceWithSocialLinks[];
  payloadById: Map<string, CanonicalPlaceWithSocialLinks>;
  payloadsByGoogleId: Map<string, CanonicalPlaceWithSocialLinks[]>;
  payloadsByAmapId: Map<string, CanonicalPlaceWithSocialLinks[]>;
  payloadsByAppleMuid: Map<string, CanonicalPlaceWithSocialLinks[]>;
  byCity: Map<string, CanonicalPlaceWithSocialLinks[]>;
  socialOnlyList: CanonicalPlaceWithSocialLinks[];
  creatorsCatalog: CreatorCatalogItem[];
  searchIndex: SearchIndex | undefined;
};

function pushBucket<T>(map: Map<string, T[]>, key: string | null | undefined, item: T): void {
  if (!key) return;
  let list = map.get(key);
  if (!list) {
    list = [];
    map.set(key, list);
  }
  list.push(item);
}

function buildIndexedPack(pack: CanonicalSocialPlacePack): IndexedCanonicalPack {
  const linksByPlace = groupLinksByPlace(pack.social_links);
  const sortedPayloads = pack.places
    .map((place) => buildPublicPlacePayload(place, linksByPlace.get(place.savvy_place_id) ?? []))
    .sort(compareCanonicalPlaces);

  const payloadById = new Map<string, CanonicalPlaceWithSocialLinks>();
  const payloadsByGoogleId = new Map<string, CanonicalPlaceWithSocialLinks[]>();
  const payloadsByAmapId = new Map<string, CanonicalPlaceWithSocialLinks[]>();
  const payloadsByAppleMuid = new Map<string, CanonicalPlaceWithSocialLinks[]>();
  const byCity = new Map<string, CanonicalPlaceWithSocialLinks[]>();
  const socialOnlyList: CanonicalPlaceWithSocialLinks[] = [];

  for (const payload of sortedPayloads) {
    payloadById.set(payload.savvy_place_id, payload);
    pushBucket(payloadsByGoogleId, payload.external_refs.google_place_id, payload);
    pushBucket(payloadsByAmapId, payload.external_refs.amap_id, payload);
    pushBucket(payloadsByAppleMuid, payload.external_refs.apple_muid, payload);
    pushBucket(byCity, payload.city, payload);
    if (payload.social_links.length > 0) {
      socialOnlyList.push(payload);
    }
  }

  return {
    packVersion: pack.pack_version,
    sortedPayloads,
    payloadById,
    payloadsByGoogleId,
    payloadsByAmapId,
    payloadsByAppleMuid,
    byCity,
    socialOnlyList,
    creatorsCatalog: buildCreatorsCatalog(pack.places, pack.social_links, pack.creators),
    searchIndex: undefined,
  };
}

function ensureSearchIndex(indexed: IndexedCanonicalPack): SearchIndex {
  if (indexed.searchIndex) return indexed.searchIndex;
  const searchBlobById = new Map<string, string>();
  const exactNameMap = new Map<string, CanonicalPlaceWithSocialLinks[]>();
  const normalizedNamesById = new Map<string, string[]>();

  for (const payload of indexed.sortedPayloads) {
    const names = extractNormalizedPlaceNames(payload);
    normalizedNamesById.set(payload.savvy_place_id, names);
    searchBlobById.set(payload.savvy_place_id, buildSearchBlob(payload, names));
    for (const norm of names) {
      let bucket = exactNameMap.get(norm);
      if (!bucket) {
        bucket = [];
        exactNameMap.set(norm, bucket);
      }
      if (bucket[bucket.length - 1] !== payload) bucket.push(payload);
    }
  }

  indexed.searchIndex = { searchBlobById, exactNameMap, normalizedNamesById };
  return indexed.searchIndex;
}

export class FileCanonicalSocialPlacesStore implements CanonicalSocialPlacesStore {
  private cachedMtimeMs: number | undefined;
  private cachedIndex: IndexedCanonicalPack | undefined;

  constructor(private readonly filePath: string) {}

  private async loadIndex(): Promise<IndexedCanonicalPack> {
    let fileStat;
    try {
      fileStat = await stat(this.filePath);
    } catch {
      throw new CanonicalSocialPlacesUnavailableError(
        `Canonical social place pack file not found: ${this.filePath}`,
      );
    }
    if (this.cachedIndex && this.cachedMtimeMs === fileStat.mtimeMs) {
      return this.cachedIndex;
    }
    const text = await readFile(this.filePath, "utf8");
    const parsed = parseCanonicalSocialPlacePack(JSON.parse(text));
    const indexed = buildIndexedPack(parsed);
    this.cachedIndex = indexed;
    this.cachedMtimeMs = fileStat.mtimeMs;
    return indexed;
  }

  async listPlaces(query: CanonicalPlaceListQuery): Promise<CanonicalPlacesListResponse> {
    const indexed = await this.loadIndex();
    const nq = normalizeListQuery(query);
    const {
      creator,
      city,
      jurisdiction,
      category,
      categories,
      q,
      bbox,
      socialOnly,
      googlePlaceId,
      amapId,
      appleMuid,
      limit,
      offset,
    } = nq;

    // Pick the smallest pre-sorted candidate set (all candidates preserve compareCanonicalPlaces order).
    let candidates: readonly CanonicalPlaceWithSocialLinks[];
    if (googlePlaceId) {
      candidates = indexed.payloadsByGoogleId.get(googlePlaceId) ?? [];
    } else if (amapId) {
      candidates = indexed.payloadsByAmapId.get(amapId) ?? [];
    } else if (appleMuid) {
      candidates = indexed.payloadsByAppleMuid.get(appleMuid) ?? [];
    } else if (creator || socialOnly) {
      candidates = indexed.socialOnlyList;
    } else if (city) {
      candidates = indexed.byCity.get(city) ?? [];
    } else {
      candidates = indexed.sortedPayloads;
    }

    const hasFilters = Boolean(
      creator || city || jurisdiction || category || categories || q || bbox || socialOnly || googlePlaceId || amapId || appleMuid,
    );

    let total: number;
    let page: CanonicalPlaceWithSocialLinks[];

    if (!hasFilters) {
      total = candidates.length;
      page = candidates.slice(offset, offset + limit);
    } else {
      const normalizedQ = q ? normalizePlaceMatchText(q) : undefined;
      const searchBlobs = normalizedQ ? ensureSearchIndex(indexed).searchBlobById : undefined;
      const categoryAllowSet = categories ? new Set<CanonicalPlaceCategory>(categories) : undefined;
      const pageEnd = offset + limit;
      total = 0;
      page = [];

      for (let i = 0; i < candidates.length; i += 1) {
        const payload = candidates[i]!;
        if (city && payload.city !== city) continue;
        if (jurisdiction && payload.region_jurisdiction !== jurisdiction) continue;
        if (category && payload.category !== category) continue;
        if (categoryAllowSet && !categoryAllowSet.has(payload.category)) continue;
        if (
          bbox &&
          (payload.canonical_wgs84.lat < bbox.minLat ||
            payload.canonical_wgs84.lat > bbox.maxLat ||
            payload.canonical_wgs84.lng < bbox.minLng ||
            payload.canonical_wgs84.lng > bbox.maxLng)
        ) {
          continue;
        }
        if (googlePlaceId && payload.external_refs.google_place_id !== googlePlaceId) continue;
        if (amapId && payload.external_refs.amap_id !== amapId) continue;
        if (appleMuid && payload.external_refs.apple_muid !== appleMuid) continue;
        if (normalizedQ && !(searchBlobs!.get(payload.savvy_place_id) ?? "").includes(normalizedQ)) {
          continue;
        }
        if (socialOnly && payload.social_links.length === 0) continue;

        let creatorLinks: PublicPlaceSocialLink[] | undefined;
        if (creator) {
          if (payload.social_links.length === 0) continue;
          creatorLinks = payload.social_links.filter((link) =>
            creatorMatchesFilter(link.creator_id, link.creator_handle, creator),
          );
          if (creatorLinks.length === 0) continue;
        }

        if (total >= offset && total < pageEnd) {
          page.push(creatorLinks ? { ...payload, social_links: creatorLinks } : payload);
        }
        total += 1;
      }
    }

    const hasMore = offset + page.length < total;
    return {
      ...makeEnvelope("pack_file", indexed.packVersion),
      filters: buildListFilters(nq),
      creators: indexed.creatorsCatalog,
      total,
      offset,
      has_more: hasMore,
      next_offset: hasMore ? offset + page.length : null,
      places: page,
    };
  }

  async getPlace(
    savvyPlaceId: string,
    creatorFilter?: string,
  ): Promise<CanonicalPlaceDetailResponse | undefined> {
    if (!isValidSavvyPlaceId(savvyPlaceId)) {
      throw new CanonicalSocialPlacesInputError("Invalid savvy_place_id");
    }
    const creator = normalizeCreatorFilter(creatorFilter);
    const indexed = await this.loadIndex();
    const payload = indexed.payloadById.get(savvyPlaceId);
    if (!payload) return undefined;
    return buildDetailResponse("pack_file", indexed.packVersion, applyCreatorView(payload, creator));
  }

  async getConsensus(
    savvyPlaceId: string,
    creatorFilter?: string,
  ): Promise<CanonicalPlaceConsensusResponse | undefined> {
    const detail = await this.getPlace(savvyPlaceId, creatorFilter);
    return detail ? buildConsensusResponse(detail) : undefined;
  }

  async matchPlace(
    query: CanonicalPlaceMatchQuery,
  ): Promise<CanonicalPlaceDetailResponse | undefined> {
    const creator = normalizeCreatorFilter(query.creator);
    const coord = normalizeOptionalCoordPair(query.lat, query.lng);
    const indexed = await this.loadIndex();

    let matched: CanonicalPlaceWithSocialLinks | undefined;
    if (query.savvyPlaceId) matched = indexed.payloadById.get(query.savvyPlaceId);
    if (!matched && query.googlePlaceId) matched = indexed.payloadsByGoogleId.get(query.googlePlaceId)?.[0];
    if (!matched && query.amapId) matched = indexed.payloadsByAmapId.get(query.amapId)?.[0];
    if (!matched && query.appleMuid) matched = indexed.payloadsByAppleMuid.get(query.appleMuid)?.[0];

    if (!matched && query.name) {
      const normalizedName = normalizePlaceMatchText(query.name);
      if (normalizedName.length >= 2) {
        const normalizedCity = query.city?.trim().toLowerCase();
        const searchIdx = ensureSearchIndex(indexed);
        const exactHits = searchIdx.exactNameMap.get(normalizedName);
        if (exactHits) {
          const cityScoped = normalizedCity ? exactHits.filter((p) => p.city === normalizedCity) : exactHits;
          matched = pickBestCandidate(cityScoped, coord);
        }
        if (!matched) {
          const candidates = normalizedCity
            ? indexed.byCity.get(normalizedCity) ?? []
            : indexed.sortedPayloads;
          const fuzzyHits: CanonicalPlaceWithSocialLinks[] = [];
          for (const candidate of candidates) {
            if (
              coord &&
              (Math.abs(candidate.canonical_wgs84.lat - coord.lat) > MATCH_COORD_RADIUS_DEG ||
                Math.abs(candidate.canonical_wgs84.lng - coord.lng) > MATCH_COORD_RADIUS_DEG)
            ) {
              continue;
            }
            const names = searchIdx.normalizedNamesById.get(candidate.savvy_place_id) ?? [];
            if (
              names.some(
                (n) => n.length >= 2 && (n.includes(normalizedName) || normalizedName.includes(n)),
              )
            ) {
              fuzzyHits.push(candidate);
              if (!coord) break;
            }
          }
          matched = pickBestCandidate(fuzzyHits, coord);
        }
      }
    }

    if (!matched) return undefined;
    return buildDetailResponse("pack_file", indexed.packVersion, applyCreatorView(matched, creator));
  }

  async matchPlaces(
    query: CanonicalPlaceMatchQuery,
    limit = 10,
  ): Promise<CanonicalPlaceDetailResponse[]> {
    const creator = normalizeCreatorFilter(query.creator);
    const coord = normalizeOptionalCoordPair(query.lat, query.lng);
    const indexed = await this.loadIndex();
    const maxResults = Math.max(1, Math.min(25, Math.floor(limit)));

    let matched: CanonicalPlaceWithSocialLinks[] = [];
    if (query.savvyPlaceId) {
      const hit = indexed.payloadById.get(query.savvyPlaceId);
      if (hit) matched = [hit];
    } else if (query.googlePlaceId) {
      matched = (indexed.payloadsByGoogleId.get(query.googlePlaceId) ?? []).slice(0, maxResults);
    } else if (query.amapId) {
      matched = (indexed.payloadsByAmapId.get(query.amapId) ?? []).slice(0, maxResults);
    } else if (query.appleMuid) {
      matched = (indexed.payloadsByAppleMuid.get(query.appleMuid) ?? []).slice(0, maxResults);
    } else if (query.name) {
      const normalizedName = normalizePlaceMatchText(query.name);
      if (normalizedName.length >= 2) {
        const normalizedCity = query.city?.trim().toLowerCase();
        const searchIdx = ensureSearchIndex(indexed);
        const seen = new Set<string>();
        const collected: CanonicalPlaceWithSocialLinks[] = [];
        const withinCoord = (candidate: CanonicalPlaceWithSocialLinks): boolean =>
          !coord
          || (Math.abs(candidate.canonical_wgs84.lat - coord.lat) <= MATCH_COORD_RADIUS_DEG
            && Math.abs(candidate.canonical_wgs84.lng - coord.lng) <= MATCH_COORD_RADIUS_DEG);

        const exactHits = searchIdx.exactNameMap.get(normalizedName) ?? [];
        for (const candidate of exactHits) {
          if (normalizedCity && candidate.city !== normalizedCity) continue;
          if (!withinCoord(candidate)) continue;
          if (!seen.has(candidate.savvy_place_id)) {
            seen.add(candidate.savvy_place_id);
            collected.push(candidate);
            if (collected.length >= maxResults) break;
          }
        }

        if (collected.length < maxResults) {
          const candidates = normalizedCity
            ? indexed.byCity.get(normalizedCity) ?? []
            : indexed.sortedPayloads;
          for (const candidate of candidates) {
            if (seen.has(candidate.savvy_place_id)) continue;
            if (!withinCoord(candidate)) continue;
            const names = searchIdx.normalizedNamesById.get(candidate.savvy_place_id) ?? [];
            if (
              names.some(
                (n) => n.length >= 2 && (n.includes(normalizedName) || normalizedName.includes(n)),
              )
            ) {
              seen.add(candidate.savvy_place_id);
              collected.push(candidate);
              if (collected.length >= maxResults) break;
            }
          }
        }
        matched = collected;
      }
    }

    return matched.map((item) =>
      buildDetailResponse("pack_file", indexed.packVersion, applyCreatorView(item, creator)),
    );
  }

  async listCreators(): Promise<CanonicalCreatorsResponse> {
    const indexed = await this.loadIndex();
    return {
      ...makeEnvelope("pack_file", indexed.packVersion),
      creators: indexed.creatorsCatalog,
    };
  }
}

type Queryable = Pick<Pool, "query">;
type TransactionalPool = Pick<Pool, "query" | "connect">;

const CANONICAL_PLACE_SELECT_COLS = `
  cp.savvy_place_id, cp.canonical_name, cp.localized_names, cp.category,
  cp.amap_type_code, cp.city, cp.district, cp.address, cp.nearest_transit,
  cp.region_jurisdiction, cp.wgs84_lat, cp.wgs84_lng, cp.gcj02_lat, cp.gcj02_lng,
  cp.coord_precision, cp.external_refs, cp.inbound_china_kit, cp.unbiased_consensus,
  cp.place_info, cp.cover_image, cp.pack_version, cp.updated_at`;

const PUBLIC_SOCIAL_LINK_SELECT_COLS = `
  link_id, savvy_place_id, canonical_url, platform, creator_id,
  creator_handle, creator_display_name, ownership, trust_tier, relation,
  anti_shill_flags, virality_signals, evidence_quote, extracted_facts,
  source_title, published_at, freshness_weight, attribution_required,
  media_rehosted`;

const IMPORT_PLACES_UNNEST_SQL = `insert into canonical_places (
  savvy_place_id, canonical_name, localized_names, category, amap_type_code,
  city, district, address, nearest_transit, region_jurisdiction,
  wgs84_lat, wgs84_lng, gcj02_lat, gcj02_lng, coord_precision,
  external_refs, inbound_china_kit, unbiased_consensus, place_info, cover_image,
  pack_version, updated_at
)
select * from unnest(
  $1::text[], $2::text[], $3::jsonb[], $4::text[], $5::text[],
  $6::text[], $7::text[], $8::text[], $9::text[], $10::text[],
  $11::double precision[], $12::double precision[], $13::double precision[], $14::double precision[], $15::text[],
  $16::jsonb[], $17::jsonb[], $18::jsonb[], $19::jsonb[], $20::jsonb[],
  $21::text[], $22::timestamptz[]
)
on conflict (savvy_place_id) do update set
  canonical_name = excluded.canonical_name,
  localized_names = excluded.localized_names,
  category = excluded.category,
  amap_type_code = excluded.amap_type_code,
  city = excluded.city,
  district = excluded.district,
  address = excluded.address,
  nearest_transit = excluded.nearest_transit,
  region_jurisdiction = excluded.region_jurisdiction,
  wgs84_lat = excluded.wgs84_lat,
  wgs84_lng = excluded.wgs84_lng,
  gcj02_lat = excluded.gcj02_lat,
  gcj02_lng = excluded.gcj02_lng,
  coord_precision = excluded.coord_precision,
  external_refs = excluded.external_refs,
  inbound_china_kit = excluded.inbound_china_kit,
  unbiased_consensus = excluded.unbiased_consensus,
  place_info = excluded.place_info,
  cover_image = excluded.cover_image,
  pack_version = excluded.pack_version,
  updated_at = excluded.updated_at`;

const IMPORT_ALIASES_UNNEST_SQL = `insert into canonical_place_aliases (savvy_place_id, alias, normalized_alias)
select * from unnest($1::text[], $2::text[], $3::text[])
on conflict (savvy_place_id, normalized_alias) do update set alias = excluded.alias`;

const IMPORT_LINKS_UNNEST_SQL = `insert into place_social_links (
  link_id, savvy_place_id, canonical_url, platform, creator_id,
  creator_handle, creator_display_name, ownership, trust_tier, relation,
  anti_shill_flags, virality_signals, evidence_quote, extracted_facts,
  source_title, published_at, freshness_weight, attribution_required,
  media_rehosted, pack_version, updated_at
)
select
  u.link_id, u.savvy_place_id, u.canonical_url, u.platform, u.creator_id,
  u.creator_handle, u.creator_display_name, u.ownership, u.trust_tier, u.relation,
  array(select jsonb_array_elements_text(u.anti_shill_flags_json)),
  u.virality_signals, u.evidence_quote, u.extracted_facts,
  u.source_title, u.published_at, u.freshness_weight, u.attribution_required,
  u.media_rehosted, u.pack_version, now()
from unnest(
  $1::text[], $2::text[], $3::text[], $4::text[], $5::text[],
  $6::text[], $7::text[], $8::text[], $9::text[], $10::text[],
  $11::jsonb[], $12::jsonb[], $13::text[], $14::jsonb[],
  $15::text[], $16::timestamptz[], $17::double precision[], $18::boolean[],
  $19::boolean[], $20::text[]
) as u(
  link_id, savvy_place_id, canonical_url, platform, creator_id,
  creator_handle, creator_display_name, ownership, trust_tier, relation,
  anti_shill_flags_json, virality_signals, evidence_quote, extracted_facts,
  source_title, published_at, freshness_weight, attribution_required,
  media_rehosted, pack_version
)
on conflict (savvy_place_id, canonical_url) do update set
  link_id = excluded.link_id,
  platform = excluded.platform,
  creator_id = excluded.creator_id,
  creator_handle = excluded.creator_handle,
  creator_display_name = excluded.creator_display_name,
  ownership = excluded.ownership,
  trust_tier = excluded.trust_tier,
  relation = excluded.relation,
  anti_shill_flags = excluded.anti_shill_flags,
  virality_signals = excluded.virality_signals,
  evidence_quote = excluded.evidence_quote,
  extracted_facts = excluded.extracted_facts,
  source_title = excluded.source_title,
  published_at = excluded.published_at,
  freshness_weight = excluded.freshness_weight,
  attribution_required = excluded.attribution_required,
  media_rehosted = excluded.media_rehosted,
  pack_version = excluded.pack_version,
  updated_at = now()`;

function deduplicateLinksForImport(links: readonly PlaceSocialLink[]): PlaceSocialLink[] {
  // Deduplicate by (savvy_place_id, canonical_url) and link_id so batched ON CONFLICT DO UPDATE
  // never hits the same row twice; quarantine always wins if any duplicate is quarantined/flagged.
  const byPlaceUrl = new Map<string, PlaceSocialLink>();
  const seenLinkIds = new Set<string>();
  for (const raw of links) {
    const effectiveTier: SocialLinkTrustTier =
      raw.anti_shill_flags.length > 0 ? "quarantine" : raw.trust_tier;
    const normalized: PlaceSocialLink =
      effectiveTier === raw.trust_tier ? raw : { ...raw, trust_tier: effectiveTier };
    const key = `${normalized.savvy_place_id}\0${normalized.canonical_url}`;
    const prev = byPlaceUrl.get(key);
    if (prev) {
      const mergedFlags = [...new Set([...prev.anti_shill_flags, ...normalized.anti_shill_flags])];
      const mergedTier: SocialLinkTrustTier =
        prev.trust_tier === "quarantine" || normalized.trust_tier === "quarantine" || mergedFlags.length > 0
          ? "quarantine"
          : prev.trust_tier;
      byPlaceUrl.set(key, { ...prev, trust_tier: mergedTier, anti_shill_flags: mergedFlags });
      continue;
    }
    if (seenLinkIds.has(normalized.link_id)) continue;
    seenLinkIds.add(normalized.link_id);
    byPlaceUrl.set(key, normalized);
  }
  return [...byPlaceUrl.values()];
}

function escapeLikePattern(raw: string): string {
  return raw.replace(/[\\%_]/g, (ch) => `\\${ch}`);
}

export class PgCanonicalSocialPlacesStore implements CanonicalSocialPlacesStore {
  constructor(private readonly db: Queryable) {}

  async importPack(
    pool: TransactionalPool,
    pack: CanonicalSocialPlacePack,
  ): Promise<CanonicalImportReport> {
    const client: PoolClient = await pool.connect();
    let aliasesUpserted = 0;
    let verifiedLinksUpserted = 0;
    let quarantinedLinksUpserted = 0;

    const PLACE_BATCH_SIZE = 1000;
    const LINK_BATCH_SIZE = 1000;
    const ALIAS_BATCH_SIZE = 2000;

    try {
      await client.query("begin");

      // 1. Batched unnest upsert of canonical_places (1,000 rows per round-trip, 22 array params)
      for (let i = 0; i < pack.places.length; i += PLACE_BATCH_SIZE) {
        const chunk = pack.places.slice(i, i + PLACE_BATCH_SIZE);
        const cols: unknown[][] = Array.from({ length: 22 }, () => []);
        for (const place of chunk) {
          const isMainland = place.region_jurisdiction === "CN_MAINLAND";
          cols[0]!.push(place.savvy_place_id);
          cols[1]!.push(place.canonical_name);
          cols[2]!.push(JSON.stringify(place.localized_names));
          cols[3]!.push(place.category);
          cols[4]!.push(place.amap_type_code);
          cols[5]!.push(place.city);
          cols[6]!.push(place.district);
          cols[7]!.push(place.address);
          cols[8]!.push(place.nearest_transit);
          cols[9]!.push(place.region_jurisdiction);
          cols[10]!.push(place.canonical_wgs84.lat);
          cols[11]!.push(place.canonical_wgs84.lng);
          cols[12]!.push(isMainland ? place.display_gcj02?.lat ?? null : null);
          cols[13]!.push(isMainland ? place.display_gcj02?.lng ?? null : null);
          cols[14]!.push(place.coord_precision);
          cols[15]!.push(JSON.stringify(place.external_refs));
          cols[16]!.push(isMainland && place.inbound_china_kit ? JSON.stringify(place.inbound_china_kit) : null);
          cols[17]!.push(JSON.stringify(place.unbiased_consensus));
          cols[18]!.push(place.place_info ? JSON.stringify(place.place_info) : null);
          cols[19]!.push(place.cover_image ? JSON.stringify(place.cover_image) : null);
          cols[20]!.push(place.pack_version);
          cols[21]!.push(place.updated_at);
        }
        await client.query(IMPORT_PLACES_UNNEST_SQL, cols);
      }

      // 2. Replace aliases idempotently for ALL imported places (so removed aliases never stay stale)
      const allPlaceIds = pack.places.map((p) => p.savvy_place_id);
      for (let i = 0; i < allPlaceIds.length; i += ALIAS_BATCH_SIZE) {
        await client.query(
          "delete from canonical_place_aliases where savvy_place_id = any($1::text[])",
          [allPlaceIds.slice(i, i + ALIAS_BATCH_SIZE)],
        );
      }
      const aliasPids: string[] = [];
      const aliasTexts: string[] = [];
      const aliasNorms: string[] = [];
      for (const place of pack.places) {
        if (place.aliases.length === 0) continue;
        const normalizedAliases = new Map<string, string>();
        for (const alias of place.aliases) {
          const normalized = normalizePlaceMatchText(alias);
          if (normalized) normalizedAliases.set(normalized, alias);
        }
        for (const [normalizedAlias, alias] of normalizedAliases) {
          aliasPids.push(place.savvy_place_id);
          aliasTexts.push(alias);
          aliasNorms.push(normalizedAlias);
        }
      }
      for (let i = 0; i < aliasPids.length; i += ALIAS_BATCH_SIZE) {
        const end = Math.min(i + ALIAS_BATCH_SIZE, aliasPids.length);
        await client.query(IMPORT_ALIASES_UNNEST_SQL, [
          aliasPids.slice(i, end),
          aliasTexts.slice(i, end),
          aliasNorms.slice(i, end),
        ]);
        aliasesUpserted += end - i;
      }

      // 3. Batched unnest upsert of deduplicated place_social_links (1,000 rows per round-trip)
      const uniqueLinks = deduplicateLinksForImport(pack.social_links);
      for (let i = 0; i < uniqueLinks.length; i += LINK_BATCH_SIZE) {
        const chunk = uniqueLinks.slice(i, i + LINK_BATCH_SIZE);
        const cols: unknown[][] = Array.from({ length: 20 }, () => []);
        for (const link of chunk) {
          cols[0]!.push(link.link_id);
          cols[1]!.push(link.savvy_place_id);
          cols[2]!.push(link.canonical_url);
          cols[3]!.push(link.platform);
          cols[4]!.push(link.creator_id);
          cols[5]!.push(link.creator_handle);
          cols[6]!.push(link.creator_display_name);
          cols[7]!.push(link.ownership);
          cols[8]!.push(link.trust_tier);
          cols[9]!.push(link.relation);
          cols[10]!.push(JSON.stringify(link.anti_shill_flags));
          cols[11]!.push(JSON.stringify(link.virality_signals));
          cols[12]!.push(link.evidence_quote);
          cols[13]!.push(JSON.stringify(link.extracted_facts));
          cols[14]!.push(link.source_title);
          cols[15]!.push(link.published_at);
          cols[16]!.push(link.freshness_weight);
          cols[17]!.push(link.attribution_required);
          cols[18]!.push(link.media_rehosted);
          cols[19]!.push(pack.pack_version);
          if (link.trust_tier === "quarantine") quarantinedLinksUpserted += 1;
          else verifiedLinksUpserted += 1;
        }
        await client.query(IMPORT_LINKS_UNNEST_SQL, cols);
      }

      await client.query("commit");
      return {
        pack_version: pack.pack_version,
        places_upserted: pack.places.length,
        aliases_upserted: aliasesUpserted,
        verified_links_upserted: verifiedLinksUpserted,
        quarantined_links_upserted: quarantinedLinksUpserted,
      };
    } catch (error) {
      await client.query("rollback");
      throw error;
    } finally {
      client.release();
    }
  }

  async hasCanonicalData(): Promise<boolean> {
    const { rows } = await this.db.query("select 1 from canonical_places limit 1");
    return rows.length > 0;
  }

  private async hydratePlacesWithAliasesAndLinks(
    placeRows: Array<Record<string, unknown>>,
    creator?: string,
  ): Promise<CanonicalPlaceWithSocialLinks[]> {
    if (placeRows.length === 0) return [];
    const placeIds = placeRows.map((row) => String(row.savvy_place_id));
    const [aliasesResult, linksResult] = await Promise.all([
      this.db.query(
        `select savvy_place_id, alias
         from canonical_place_aliases
         where savvy_place_id = any($1::text[])
         order by savvy_place_id, normalized_alias`,
        [placeIds],
      ),
      this.db.query(
        `select ${PUBLIC_SOCIAL_LINK_SELECT_COLS}
         from place_social_links
         where savvy_place_id = any($1::text[])
           and trust_tier in ('verified_creator', 'verified_viral')
           and cardinality(anti_shill_flags) = 0
         order by published_at desc, link_id asc`,
        [placeIds],
      ),
    ]);

    const aliasesByPlace = new Map<string, string[]>();
    for (const row of aliasesResult.rows as Array<Record<string, unknown>>) {
      const pid = String(row.savvy_place_id ?? "");
      const alias = String(row.alias ?? "");
      if (pid && alias) pushBucket(aliasesByPlace, pid, alias);
    }

    const linksByPlace = groupLinksByPlace(
      (linksResult.rows as Array<Record<string, unknown>>).map(rowToPlaceSocialLink),
    );

    return placeRows.map((row) => {
      const pid = String(row.savvy_place_id);
      return buildPublicPlacePayload(
        rowToCanonicalPlace(row, aliasesByPlace.get(pid) ?? []),
        linksByPlace.get(pid) ?? [],
        creator,
      );
    });
  }

  async listPlaces(query: CanonicalPlaceListQuery): Promise<CanonicalPlacesListResponse> {
    const nq = normalizeListQuery(query);
    const {
      creator,
      city,
      jurisdiction,
      category,
      categories,
      q,
      bbox,
      socialOnly,
      googlePlaceId,
      amapId,
      appleMuid,
      limit,
      offset,
    } = nq;

    const conditions: string[] = [];
    const params: unknown[] = [];
    const addParam = (val: unknown): string => {
      params.push(val);
      return `$${params.length}`;
    };

    if (city) conditions.push(`cp.city = ${addParam(city)}`);
    if (jurisdiction) conditions.push(`cp.region_jurisdiction = ${addParam(jurisdiction)}`);
    if (category) conditions.push(`cp.category = ${addParam(category)}`);
    if (categories && categories.length > 0) {
      conditions.push(`cp.category = any(${addParam(categories)}::text[])`);
    }
    if (bbox) {
      const pMinLat = addParam(bbox.minLat);
      const pMaxLat = addParam(bbox.maxLat);
      const pMinLng = addParam(bbox.minLng);
      const pMaxLng = addParam(bbox.maxLng);
      conditions.push(
        `cp.wgs84_lat between ${pMinLat} and ${pMaxLat} and cp.wgs84_lng between ${pMinLng} and ${pMaxLng}`,
      );
    }
    if (googlePlaceId) {
      conditions.push(`cp.external_refs ->> 'google_place_id' = ${addParam(googlePlaceId)}`);
    }
    if (amapId) conditions.push(`cp.external_refs ->> 'amap_id' = ${addParam(amapId)}`);
    if (appleMuid) conditions.push(`cp.external_refs ->> 'apple_muid' = ${addParam(appleMuid)}`);
    if (socialOnly) {
      conditions.push(`coalesce((cp.unbiased_consensus ->> 'source_count')::int, 0) > 0`);
    }
    if (creator) {
      const pId = addParam(creator);
      const pHandle = addParam(`@${creator}`);
      const bare = creator.replace(/_+$/, "");
      const bareClause = bare.length > 0 ? ` or rtrim(l.creator_id, '_') = ${addParam(bare)}` : "";
      conditions.push(
        `exists (
           select 1 from place_social_links l
           where l.savvy_place_id = cp.savvy_place_id
             and l.trust_tier in ('verified_creator', 'verified_viral')
             and cardinality(l.anti_shill_flags) = 0
             and (l.creator_id = ${pId} or lower(l.creator_handle) = ${pHandle}${bareClause})
         )`,
      );
    }
    if (q) {
      const pLike = addParam(`%${escapeLikePattern(q)}%`);
      conditions.push(
        `(cp.canonical_name ilike ${pLike} escape '\\'
          or coalesce(cp.district, '') ilike ${pLike} escape '\\'
          or coalesce(cp.address, '') ilike ${pLike} escape '\\'
          or coalesce(cp.localized_names ->> 'en', '') ilike ${pLike} escape '\\'
          or coalesce(cp.localized_names ->> 'zh_hans', '') ilike ${pLike} escape '\\'
          or exists (
            select 1 from canonical_place_aliases a
            where a.savvy_place_id = cp.savvy_place_id
              and a.alias ilike ${pLike} escape '\\'
          ))`,
      );
    }

    const whereSql = conditions.length > 0 ? `where ${conditions.join(" and ")}` : "";
    const countParams = [...params];
    const pLimit = addParam(limit);
    const pOffset = addParam(offset);

    const [countRes, pageRes] = await Promise.all([
      this.db.query(
        `select count(*)::int as total from canonical_places cp ${whereSql}`,
        countParams,
      ),
      this.db.query(
        `select ${CANONICAL_PLACE_SELECT_COLS}
         from canonical_places cp
         ${whereSql}
         order by
           coalesce((cp.unbiased_consensus ->> 'creator_count')::int, 0) desc,
           coalesce((cp.unbiased_consensus ->> 'source_count')::int, 0) desc,
           cp.updated_at desc,
           cp.savvy_place_id asc
         limit ${pLimit} offset ${pOffset}`,
        params,
      ),
    ]);

    const placeRows = pageRes.rows as Array<Record<string, unknown>>;
    const total = Number(
      (countRes.rows[0] as Record<string, unknown> | undefined)?.total ?? placeRows.length,
    );
    const places = await this.hydratePlacesWithAliasesAndLinks(placeRows, creator);
    const hasMore = offset + places.length < total;

    return {
      ...makeEnvelope("postgres", places[0]?.pack_version ?? "db-empty"),
      filters: buildListFilters(nq),
      creators: [],
      total,
      offset,
      has_more: hasMore,
      next_offset: hasMore ? offset + places.length : null,
      places,
    };
  }

  async getPlace(
    savvyPlaceId: string,
    creatorFilter?: string,
  ): Promise<CanonicalPlaceDetailResponse | undefined> {
    if (!isValidSavvyPlaceId(savvyPlaceId)) {
      throw new CanonicalSocialPlacesInputError("Invalid savvy_place_id");
    }
    const creator = normalizeCreatorFilter(creatorFilter);
    const [placeRes, aliasRes, linksRes] = await Promise.all([
      this.db.query(
        `select ${CANONICAL_PLACE_SELECT_COLS} from canonical_places cp where cp.savvy_place_id = $1 limit 1`,
        [savvyPlaceId],
      ),
      this.db.query(
        `select alias from canonical_place_aliases where savvy_place_id = $1 order by normalized_alias`,
        [savvyPlaceId],
      ),
      this.db.query(
        `select ${PUBLIC_SOCIAL_LINK_SELECT_COLS}
         from place_social_links
         where savvy_place_id = $1
           and trust_tier in ('verified_creator', 'verified_viral')
           and cardinality(anti_shill_flags) = 0
         order by published_at desc, link_id asc`,
        [savvyPlaceId],
      ),
    ]);

    const row = placeRes.rows[0] as Record<string, unknown> | undefined;
    if (!row) return undefined;
    const aliases = (aliasRes.rows as Array<Record<string, unknown>>)
      .map((entry) => String(entry.alias ?? ""))
      .filter(Boolean);
    const place = rowToCanonicalPlace(row, aliases);
    const links = (linksRes.rows as Array<Record<string, unknown>>).map(rowToPlaceSocialLink);
    return buildDetailResponse("postgres", place.pack_version, buildPublicPlacePayload(place, links, creator));
  }

  async getConsensus(
    savvyPlaceId: string,
    creatorFilter?: string,
  ): Promise<CanonicalPlaceConsensusResponse | undefined> {
    const detail = await this.getPlace(savvyPlaceId, creatorFilter);
    return detail ? buildConsensusResponse(detail) : undefined;
  }

  async matchPlace(
    query: CanonicalPlaceMatchQuery,
  ): Promise<CanonicalPlaceDetailResponse | undefined> {
    const matches = await this.matchPlaces(query, 1);
    return matches[0];
  }

  async matchPlaces(
    query: CanonicalPlaceMatchQuery,
    limit = 10,
  ): Promise<CanonicalPlaceDetailResponse[]> {
    const maxResults = Math.max(1, Math.min(25, Math.floor(limit)));
    if (query.savvyPlaceId?.trim()) {
      const hit = await this.getPlace(query.savvyPlaceId.trim(), query.creator);
      return hit ? [hit] : [];
    }
    const creator = normalizeCreatorFilter(query.creator);
    const coord = normalizeOptionalCoordPair(query.lat, query.lng);
    const conditions: string[] = [];
    const params: unknown[] = [];
    const addParam = (val: unknown): string => {
      params.push(val);
      return `$${params.length}`;
    };

    if (query.googlePlaceId?.trim()) {
      conditions.push(`cp.external_refs ->> 'google_place_id' = ${addParam(query.googlePlaceId.trim())}`);
    } else if (query.amapId?.trim()) {
      conditions.push(`cp.external_refs ->> 'amap_id' = ${addParam(query.amapId.trim())}`);
    } else if (query.appleMuid?.trim()) {
      conditions.push(`cp.external_refs ->> 'apple_muid' = ${addParam(query.appleMuid.trim())}`);
    } else if (query.name?.trim()) {
      const city = normalizeOptionalSlug(query.city, "city");
      if (city) conditions.push(`cp.city = ${addParam(city)}`);
      if (coord) {
        const pMinLat = addParam(Math.max(-90, coord.lat - MATCH_COORD_RADIUS_DEG));
        const pMaxLat = addParam(Math.min(90, coord.lat + MATCH_COORD_RADIUS_DEG));
        const pMinLng = addParam(Math.max(-180, coord.lng - MATCH_COORD_RADIUS_DEG));
        const pMaxLng = addParam(Math.min(180, coord.lng + MATCH_COORD_RADIUS_DEG));
        conditions.push(
          `cp.wgs84_lat between ${pMinLat} and ${pMaxLat} and cp.wgs84_lng between ${pMinLng} and ${pMaxLng}`,
        );
      }
      const trimmedName = query.name.trim();
      const normName = normalizePlaceMatchText(trimmedName);
      const pLike = addParam(`%${escapeLikePattern(trimmedName)}%`);
      const aliasClause = normName
        ? `a.normalized_alias = ${addParam(normName)} or a.alias ilike ${pLike} escape '\\'`
        : `a.alias ilike ${pLike} escape '\\'`;
      conditions.push(
        `(cp.canonical_name ilike ${pLike} escape '\\'
          or coalesce(cp.localized_names ->> 'en', '') ilike ${pLike} escape '\\'
          or coalesce(cp.localized_names ->> 'zh_hant', '') ilike ${pLike} escape '\\'
          or coalesce(cp.localized_names ->> 'zh_hans', '') ilike ${pLike} escape '\\'
          or exists (
            select 1 from canonical_place_aliases a
            where a.savvy_place_id = cp.savvy_place_id and (${aliasClause})
          ))`,
      );
    } else {
      return [];
    }

    const res = await this.db.query(
      `select ${CANONICAL_PLACE_SELECT_COLS}
       from canonical_places cp
       where ${conditions.join(" and ")}
       order by coalesce((cp.unbiased_consensus ->> 'source_count')::int, 0) desc, cp.savvy_place_id asc
       limit 25`,
      params,
    );
    const hydrated = await this.hydratePlacesWithAliasesAndLinks(
      res.rows as Array<Record<string, unknown>>,
      creator,
    );
    if (hydrated.length === 0) return [];
    const ranked = query.name?.trim()
      ? rankNameMatchesFromList(hydrated, query, coord, maxResults)
      : sortCandidatesByCoord(hydrated, coord).slice(0, maxResults);
    const chosen = ranked.length > 0 ? ranked : (coord ? [] : hydrated.slice(0, maxResults));
    return chosen.map((item) => buildDetailResponse("postgres", item.pack_version, item));
  }

  async listCreators(): Promise<CanonicalCreatorsResponse> {
    const [linksRes, versionRes] = await Promise.all([
      this.db.query(
        `select
           l.creator_id,
           max(l.creator_handle) as creator_handle,
           max(l.creator_display_name) as display_name,
           max(l.ownership) as ownership,
           min(l.trust_tier) as default_trust_tier,
           array_agg(distinct l.platform) as platforms,
           array_agg(distinct cp.city) as cities,
           count(distinct l.savvy_place_id)::int as verified_place_count,
           count(*)::int as verified_link_count
         from place_social_links l
         join canonical_places cp on cp.savvy_place_id = l.savvy_place_id
         where l.trust_tier in ('verified_creator', 'verified_viral')
           and cardinality(l.anti_shill_flags) = 0
         group by l.creator_id
         order by count(distinct l.savvy_place_id) desc, l.creator_id asc
         limit 100`,
      ),
      this.db.query(`select pack_version from canonical_places order by updated_at desc limit 1`),
    ]);

    const packVersion = String(
      (versionRes.rows[0] as Record<string, unknown> | undefined)?.pack_version ?? "db-empty",
    );
    const creators: CreatorCatalogItem[] = (linksRes.rows as Array<Record<string, unknown>>).map(
      (row) => ({
        creator_id: String(row.creator_id),
        creator_handle: String(row.creator_handle),
        display_name: row.display_name ? String(row.display_name) : null,
        ownership: String(row.ownership) as SocialLinkOwnership,
        default_trust_tier: (String(row.default_trust_tier) === "verified_creator"
          ? "verified_creator"
          : "verified_viral") as PublicTrustTier,
        platforms: (Array.isArray(row.platforms) ? row.platforms : []).map(String) as SocialLinkPlatform[],
        profile_urls: {},
        cities: (Array.isArray(row.cities) ? row.cities : []).map(String).sort(),
        verified_place_count: Number(row.verified_place_count ?? 0),
        verified_link_count: Number(row.verified_link_count ?? 0),
      }),
    );

    return {
      ...makeEnvelope("postgres", packVersion),
      creators,
    };
  }
}

export class HybridCanonicalSocialPlacesStore implements CanonicalSocialPlacesStore {
  constructor(
    private readonly pgStore: PgCanonicalSocialPlacesStore | undefined,
    private readonly fileStore: FileCanonicalSocialPlacesStore | undefined,
  ) {}

  private async runWithFallback<T>(
    op: (store: CanonicalSocialPlacesStore) => Promise<T>,
  ): Promise<T> {
    if (this.pgStore) {
      try {
        if (await this.pgStore.hasCanonicalData()) return await op(this.pgStore);
      } catch (error) {
        if (!isRecoverablePgFallbackError(error)) throw error;
      }
    }
    if (this.fileStore) return await op(this.fileStore);
    throw new CanonicalSocialPlacesUnavailableError("Canonical social places store is not configured");
  }

  listPlaces(query: CanonicalPlaceListQuery): Promise<CanonicalPlacesListResponse> {
    return this.runWithFallback((s) => s.listPlaces(query));
  }

  getPlace(savvyPlaceId: string, creatorFilter?: string): Promise<CanonicalPlaceDetailResponse | undefined> {
    return this.runWithFallback((s) => s.getPlace(savvyPlaceId, creatorFilter));
  }

  getConsensus(savvyPlaceId: string, creatorFilter?: string): Promise<CanonicalPlaceConsensusResponse | undefined> {
    return this.runWithFallback((s) => s.getConsensus(savvyPlaceId, creatorFilter));
  }

  matchPlace(query: CanonicalPlaceMatchQuery): Promise<CanonicalPlaceDetailResponse | undefined> {
    return this.runWithFallback((s) => s.matchPlace(query));
  }

  matchPlaces(query: CanonicalPlaceMatchQuery, limit = 10): Promise<CanonicalPlaceDetailResponse[]> {
    return this.runWithFallback((s) =>
      s.matchPlaces
        ? s.matchPlaces(query, limit)
        : s.matchPlace(query).then((hit) => (hit ? [hit] : [])),
    );
  }

  listCreators(): Promise<CanonicalCreatorsResponse> {
    return this.runWithFallback((s) => s.listCreators());
  }
}

export function resolveDefaultCanonicalPackPath(
  env: NodeJS.ProcessEnv = process.env,
): string | undefined {
  const configured = env.SAVE_CANONICAL_PACK_FILE?.trim();
  if (configured) return resolve(configured);
  return resolve(process.cwd(), "../../studio/colab/sample_social_place_pack.json");
}

export function createCanonicalSocialPlacesStore(options: {
  pool?: Queryable;
  packFilePath?: string;
}): HybridCanonicalSocialPlacesStore {
  const pgStore = options.pool ? new PgCanonicalSocialPlacesStore(options.pool) : undefined;
  const fileStore = options.packFilePath
    ? new FileCanonicalSocialPlacesStore(options.packFilePath)
    : undefined;
  return new HybridCanonicalSocialPlacesStore(pgStore, fileStore);
}

function decodePlaceIdSegment(segment: string): string {
  try {
    return decodeURIComponent(segment);
  } catch {
    throw new CanonicalSocialPlacesInputError("Invalid savvy_place_id");
  }
}

function parseOptionalIntParam(raw: string | null, errorMessage: string): number | undefined {
  if (raw === null || raw === "") return undefined;
  const trimmed = raw.trim();
  if (!trimmed || !/^-?\d+$/.test(trimmed)) {
    throw new CanonicalSocialPlacesInputError(errorMessage);
  }
  return Number(trimmed);
}

function parseOptionalFloatParam(raw: string | null, errorMessage: string): number | undefined {
  if (raw === null || raw === "") return undefined;
  const trimmed = raw.trim();
  if (!trimmed) throw new CanonicalSocialPlacesInputError(errorMessage);
  const parsed = Number(trimmed);
  if (!Number.isFinite(parsed)) throw new CanonicalSocialPlacesInputError(errorMessage);
  return parsed;
}

export async function evaluatePublicCanonicalPlacesRequest(input: {
  method: string | undefined;
  segments: string[];
  url: URL;
  store: CanonicalSocialPlacesStore;
}): Promise<{ statusCode: number; body: Record<string, unknown> }> {
  if (input.method !== "GET") {
    return { statusCode: 405, body: { error: "Method not allowed" } };
  }

  const [resource, second, third] = input.segments;
  const sp = input.url.searchParams;

  try {
    if (resource === "creators" && input.segments.length === 1) {
      const result = await input.store.listCreators();
      return { statusCode: 200, body: result as unknown as Record<string, unknown> };
    }

    if (resource === "places") {
      if (input.segments.length === 1) {
        const limit = normalizeLimit(
          parseOptionalIntParam(sp.get("limit"), "limit must be an integer from 1-500"),
        );
        const offset = normalizeOffset(
          parseOptionalIntParam(sp.get("offset"), "offset must be a non-negative integer"),
        );
        const bboxRaw = sp.get("bbox");
        const bbox = bboxRaw ? parseBboxString(bboxRaw) : undefined;
        const socialOnlyRaw = sp.get("social_only");

        const result = await input.store.listPlaces({
          creator: sp.get("creator") ?? undefined,
          city: sp.get("city") ?? undefined,
          jurisdiction: (sp.get("jurisdiction") ?? undefined) as RegionJurisdiction | undefined,
          category: (sp.get("category") ?? undefined) as CanonicalPlaceCategory | undefined,
          q: sp.get("q") ?? undefined,
          bbox,
          socialOnly: socialOnlyRaw === "1" || socialOnlyRaw === "true",
          googlePlaceId: sp.get("google_place_id") ?? undefined,
          amapId: sp.get("amap_id") ?? undefined,
          appleMuid: sp.get("apple_muid") ?? undefined,
          limit,
          offset,
        });
        return { statusCode: 200, body: result as unknown as Record<string, unknown> };
      }

      if (input.segments.length === 2 && second === "match") {
        const lat = parseOptionalFloatParam(sp.get("lat"), "Invalid match coordinates");
        const lng = parseOptionalFloatParam(sp.get("lng"), "Invalid match coordinates");
        const matched = await input.store.matchPlace({
          savvyPlaceId: sp.get("savvy_place_id") ?? undefined,
          googlePlaceId: sp.get("google_place_id") ?? undefined,
          amapId: sp.get("amap_id") ?? undefined,
          appleMuid: sp.get("apple_muid") ?? undefined,
          name: sp.get("name") ?? undefined,
          city: sp.get("city") ?? undefined,
          address: sp.get("address") ?? undefined,
          creator: sp.get("creator") ?? undefined,
          lat,
          lng,
        });
        if (!matched) return { statusCode: 404, body: { error: "Canonical place not found" } };
        return { statusCode: 200, body: matched as unknown as Record<string, unknown> };
      }

      if (input.segments.length === 2 && second) {
        const detail = await input.store.getPlace(
          decodePlaceIdSegment(second),
          sp.get("creator") ?? undefined,
        );
        if (!detail) return { statusCode: 404, body: { error: "Canonical place not found" } };
        return { statusCode: 200, body: detail as unknown as Record<string, unknown> };
      }

      if (input.segments.length === 3 && second && third === "consensus") {
        const consensus = await input.store.getConsensus(
          decodePlaceIdSegment(second),
          sp.get("creator") ?? undefined,
        );
        if (!consensus) return { statusCode: 404, body: { error: "Canonical place not found" } };
        return { statusCode: 200, body: consensus as unknown as Record<string, unknown> };
      }
    }

    return { statusCode: 404, body: { error: "Unsupported canonical places route" } };
  } catch (error) {
    if (error instanceof CanonicalSocialPlacesInputError) {
      return { statusCode: 400, body: { error: error.message } };
    }
    if (error instanceof CanonicalSocialPlacesUnavailableError) {
      return { statusCode: 503, body: { error: "canonical_places_unavailable" } };
    }
    throw error;
  }
}

function isRecoverablePgFallbackError(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const code = (error as { code?: unknown }).code;
  return (
    code === "42P01" || // undefined_table
    code === "42703" || // undefined_column
    code === "ECONNREFUSED" ||
    code === "ENOTFOUND" ||
    code === "57P01"
  );
}

function groupLinksByPlace(
  links: readonly PlaceSocialLink[],
): Map<string, PlaceSocialLink[]> {
  const grouped = new Map<string, PlaceSocialLink[]>();
  for (const link of links) pushBucket(grouped, link.savvy_place_id, link);
  return grouped;
}

function buildPlatformBreakdown(
  links: readonly PublicPlaceSocialLink[],
): Record<string, number> {
  const counts: Record<string, number> = {};
  for (const link of links) {
    counts[link.platform] = (counts[link.platform] ?? 0) + 1;
  }
  return counts;
}

function compareCanonicalPlaces(
  left: CanonicalPlaceWithSocialLinks,
  right: CanonicalPlaceWithSocialLinks,
): number {
  return (
    right.unbiased_consensus.source_count - left.unbiased_consensus.source_count ||
    right.unbiased_consensus.freshness_score - left.unbiased_consensus.freshness_score ||
    compareAscii(right.updated_at, left.updated_at) ||
    compareAscii(left.savvy_place_id, right.savvy_place_id)
  );
}

function rowToCanonicalPlace(
  row: Record<string, unknown>,
  aliases: string[],
): CanonicalPlace {
  const regionJurisdiction = String(row.region_jurisdiction) as RegionJurisdiction;
  const gcjLat = finiteNullableNumber(row.gcj02_lat);
  const gcjLng = finiteNullableNumber(row.gcj02_lng);
  return parseCanonicalPlace({
    savvy_place_id: row.savvy_place_id,
    canonical_name: row.canonical_name,
    localized_names: row.localized_names,
    aliases,
    category: row.category,
    amap_type_code: row.amap_type_code ?? null,
    city: row.city,
    district: row.district ?? null,
    address: row.address ?? null,
    nearest_transit: row.nearest_transit ?? null,
    region_jurisdiction: regionJurisdiction,
    canonical_wgs84: {
      lat: Number(row.wgs84_lat),
      lng: Number(row.wgs84_lng),
    },
    display_gcj02:
      regionJurisdiction === "CN_MAINLAND" && gcjLat !== null && gcjLng !== null
        ? { lat: gcjLat, lng: gcjLng }
        : null,
    coord_precision: row.coord_precision,
    external_refs: row.external_refs,
    inbound_china_kit:
      regionJurisdiction === "CN_MAINLAND" ? row.inbound_china_kit ?? null : null,
    unbiased_consensus: row.unbiased_consensus,
    place_info: row.place_info ?? null,
    cover_image: row.cover_image ?? null,
    pack_version: row.pack_version,
    updated_at:
      row.updated_at instanceof Date
        ? row.updated_at.toISOString()
        : String(row.updated_at),
  });
}

function rowToPlaceSocialLink(row: Record<string, unknown>): PlaceSocialLink {
  return parsePlaceSocialLink({
    link_id: row.link_id,
    savvy_place_id: row.savvy_place_id,
    canonical_url: row.canonical_url,
    platform: row.platform,
    creator_id: row.creator_id,
    creator_handle: row.creator_handle,
    creator_display_name: row.creator_display_name ?? null,
    ownership: row.ownership,
    trust_tier: row.trust_tier,
    relation: row.relation,
    anti_shill_flags: Array.isArray(row.anti_shill_flags) ? row.anti_shill_flags : [],
    virality_signals: row.virality_signals,
    evidence_quote: row.evidence_quote,
    extracted_facts: row.extracted_facts,
    source_title: row.source_title ?? null,
    published_at:
      row.published_at instanceof Date
        ? row.published_at.toISOString()
        : String(row.published_at),
    freshness_weight: Number(row.freshness_weight ?? 1),
    attribution_required: Boolean(row.attribution_required),
    media_rehosted: Boolean(row.media_rehosted),
  });
}

function parseCoordinate(raw: unknown, field: string): Coordinate {
  const obj = expectRecord(raw, field);
  const lat = Number(obj.lat);
  const lng = Number(obj.lng);
  if (
    typeof obj.lat !== "number" ||
    typeof obj.lng !== "number" ||
    !Number.isFinite(lat) ||
    !Number.isFinite(lng) ||
    lat < -90 ||
    lat > 90 ||
    lng < -180 ||
    lng > 180
  ) {
    throw new CanonicalSocialPlacesInputError(`Invalid coordinate for ${field}`);
  }
  return { lat, lng };
}

function parseExternalRefs(raw: unknown): ExternalRefs {
  const obj = expectRecord(raw, "external_refs");
  return {
    amap_id: optionalNullableString(obj.amap_id, 180),
    google_place_id: optionalNullableString(obj.google_place_id, 180),
    apple_muid: optionalNullableString(obj.apple_muid, 180),
    overture_id: optionalNullableString(obj.overture_id, 180),
    osm_id: optionalNullableString(obj.osm_id, 180),
  };
}

function parseInboundChinaKit(raw: unknown): InboundChinaKit {
  const obj = expectRecord(raw, "inbound_china_kit");
  if (!Array.isArray(obj.payment_support) || obj.payment_support.length === 0) {
    throw new CanonicalSocialPlacesInputError("inbound_china_kit.payment_support is required");
  }
  return {
    zh_taxi_card: expectNonEmptyString(obj.zh_taxi_card, "zh_taxi_card", 400),
    nearest_metro_exit: expectNonEmptyString(obj.nearest_metro_exit, "nearest_metro_exit", 240),
    payment_support: [
      ...new Set(obj.payment_support.map((e) => expectEnum(e, paymentSupportSet, "payment_support"))),
    ],
    ordering_mode: expectEnum(obj.ordering_mode, orderingModeSet, "ordering_mode"),
    booking_friction: expectEnum(obj.booking_friction, bookingFrictionSet, "booking_friction"),
    amap_map_url: optionalNullableString(obj.amap_map_url, 1024),
  };
}

function parseUnbiasedConsensus(raw: unknown): UnbiasedConsensus {
  const obj = expectRecord(raw, "unbiased_consensus");
  const summary = expectNonEmptyString(obj.summary, "unbiased_consensus.summary", 500);
  const highlights = uniqueNonEmptyStrings(Array.isArray(obj.highlights) ? obj.highlights : [], 300);
  const caveats = uniqueNonEmptyStrings(Array.isArray(obj.caveats) ? obj.caveats : [], 300);
  const badgeObj = expectRecord(obj.anti_ad_badge, "unbiased_consensus.anti_ad_badge");
  const antiAdBadge: AntiAdBadge = {
    zero_paid_ads: Boolean(badgeObj.zero_paid_ads),
    label_zh: expectNonEmptyString(badgeObj.label_zh, "anti_ad_badge.label_zh", 120),
    label_en: expectNonEmptyString(badgeObj.label_en, "anti_ad_badge.label_en", 120),
    quarantined_count: expectNonNegativeInt(badgeObj.quarantined_count, "anti_ad_badge.quarantined_count"),
    verified_source_count: expectNonNegativeInt(badgeObj.verified_source_count, "anti_ad_badge.verified_source_count"),
  };
  const platformBreakdown: Record<string, number> = {};
  if (isPlainObject(obj.platform_breakdown)) {
    for (const [key, value] of Object.entries(obj.platform_breakdown)) {
      if (Number.isInteger(value) && Number(value) >= 0) platformBreakdown[key] = Number(value);
    }
  }
  const summaryEn = optionalNullableString(obj.summary_en, 500);
  const highlightsEn = uniqueNonEmptyStrings(Array.isArray(obj.highlights_en) ? obj.highlights_en : [], 200);
  const caveatsEn = uniqueNonEmptyStrings(Array.isArray(obj.caveats_en) ? obj.caveats_en : [], 200);
  const mustOrder: MustOrderItem[] = [];
  if (Array.isArray(obj.must_order)) {
    const seenLocal = new Set<string>();
    for (const item of obj.must_order) {
      if (!isPlainObject(item)) continue;
      const en = optionalNullableString(item.en, 80);
      const local = optionalNullableString(item.local, 60);
      if (en && local && !seenLocal.has(local)) {
        seenLocal.add(local);
        mustOrder.push({ en, local });
      }
      if (mustOrder.length >= 6) break;
    }
  }

  return {
    summary,
    ...(summaryEn ? { summary_en: summaryEn } : {}),
    highlights,
    ...(highlightsEn.length > 0 ? { highlights_en: highlightsEn } : {}),
    caveats,
    ...(caveatsEn.length > 0 ? { caveats_en: caveatsEn } : {}),
    ...(mustOrder.length > 0 ? { must_order: mustOrder } : {}),
    anti_ad_badge: antiAdBadge,
    source_count: expectNonNegativeInt(obj.source_count, "unbiased_consensus.source_count"),
    creator_count: expectNonNegativeInt(obj.creator_count, "unbiased_consensus.creator_count"),
    platform_breakdown: platformBreakdown,
    freshness_updated_at: expectIsoTimestamp(obj.freshness_updated_at, "unbiased_consensus.freshness_updated_at"),
    freshness_score: optionalBoundedNumber(obj.freshness_score, 0, 1) ?? 1,
  };
}

function parseAntiShillFlags(raw: unknown): AntiShillFlag[] {
  if (!Array.isArray(raw)) {
    throw new CanonicalSocialPlacesInputError("anti_shill_flags must be an array");
  }
  return [...new Set(raw.map((e) => expectEnum(e, antiShillFlagSet, "anti_shill_flags")))];
}

function parseViralitySignals(raw: unknown): ViralitySignals {
  const obj = expectRecord(raw, "virality_signals");
  if (typeof obj.is_viral_threshold_met !== "boolean") {
    throw new CanonicalSocialPlacesInputError("virality_signals.is_viral_threshold_met must be boolean");
  }
  return {
    likes: optionalNonNegativeInt(obj.likes),
    replies: optionalNonNegativeInt(obj.replies),
    reposts: optionalNonNegativeInt(obj.reposts),
    views: optionalNonNegativeInt(obj.views),
    saves: optionalNonNegativeInt(obj.saves),
    engagement_score: optionalBoundedNumber(obj.engagement_score, 0, 100),
    is_viral_threshold_met: obj.is_viral_threshold_met,
  };
}

function parseExtractedFacts(raw: unknown): ExtractedFacts {
  if (!isPlainObject(raw)) {
    return { signature_items: [], price_note: null, hours_note: null, transit_note: null, caveat_notes: [] };
  }
  return {
    signature_items: uniqueNonEmptyStrings(Array.isArray(raw.signature_items) ? raw.signature_items : [], 160),
    price_note: optionalNullableString(raw.price_note, 160),
    hours_note: optionalNullableString(raw.hours_note, 160),
    transit_note: optionalNullableString(raw.transit_note, 200),
    caveat_notes: uniqueNonEmptyStrings(Array.isArray(raw.caveat_notes) ? raw.caveat_notes : [], 200),
  };
}

function parsePackCreatorMetadata(raw: unknown): PackCreatorMetadata {
  const obj = expectRecord(raw, "creator");
  const creatorHandle = expectNonEmptyString(obj.creator_handle, "creator_handle", 80);
  const creatorId =
    obj.creator_id !== undefined
      ? expectNonEmptyString(obj.creator_id, "creator_id", 80).toLowerCase()
      : creatorHandle.replace(/^@+/, "").toLowerCase();
  const profileUrls: Record<string, string> = {};
  if (isPlainObject(obj.profile_urls)) {
    for (const [k, v] of Object.entries(obj.profile_urls)) {
      if (typeof v === "string" && httpUrlPattern.test(v)) profileUrls[k] = v;
    }
  }
  return {
    creator_id: creatorId,
    creator_handle: creatorHandle,
    display_name: optionalNullableString(obj.display_name, 120),
    ownership: expectEnum(obj.ownership, ownershipSet, "creator.ownership"),
    default_trust_tier: expectEnum(obj.default_trust_tier, trustTierSet, "creator.default_trust_tier"),
    platforms: Array.isArray(obj.platforms)
      ? [...new Set(obj.platforms.map((e) => expectEnum(e, platformSet, "creator.platforms")))]
      : [],
    profile_urls: profileUrls,
    cities: uniqueNonEmptyStrings(Array.isArray(obj.cities) ? obj.cities : [], 80).map((c) => c.toLowerCase()),
  };
}

function isPlainObject(raw: unknown): raw is Record<string, unknown> {
  return Boolean(raw) && typeof raw === "object" && !Array.isArray(raw);
}

function expectRecord(raw: unknown, field: string): Record<string, unknown> {
  if (!isPlainObject(raw)) {
    throw new CanonicalSocialPlacesInputError(`${field} must be an object`);
  }
  return raw;
}

function expectNonEmptyString(raw: unknown, field: string, maxLen: number): string {
  if (typeof raw !== "string") {
    throw new CanonicalSocialPlacesInputError(`${field} must be a string`);
  }
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > maxLen) {
    throw new CanonicalSocialPlacesInputError(`${field} must be 1-${maxLen} characters`);
  }
  return trimmed;
}

function expectEnum<T extends string>(raw: unknown, allowed: ReadonlySet<T>, field: string): T {
  if (typeof raw !== "string" || !allowed.has(raw as T)) {
    throw new CanonicalSocialPlacesInputError(`Invalid ${field}: ${String(raw)}`);
  }
  return raw as T;
}

function expectIsoTimestamp(raw: unknown, field: string): string {
  if (typeof raw !== "string") {
    throw new CanonicalSocialPlacesInputError(`${field} must be an ISO timestamp`);
  }
  const parsed = new Date(raw);
  if (Number.isNaN(parsed.getTime())) {
    throw new CanonicalSocialPlacesInputError(`${field} must be a valid ISO timestamp`);
  }
  return parsed.toISOString();
}

function expectNonNegativeInt(raw: unknown, field: string): number {
  if (!Number.isInteger(raw) || Number(raw) < 0) {
    throw new CanonicalSocialPlacesInputError(`${field} must be a non-negative integer`);
  }
  return Number(raw);
}

function optionalNullableString(raw: unknown, maxLen: number): string | null {
  if (typeof raw !== "string") return null;
  const trimmed = raw.trim();
  return trimmed ? safeSliceUtf16(trimmed, maxLen) : null;
}

function optionalNonNegativeInt(raw: unknown): number | null {
  return Number.isInteger(raw) && Number(raw) >= 0 ? Number(raw) : null;
}

function optionalBoundedNumber(raw: unknown, min: number, max: number): number | null {
  return typeof raw === "number" && Number.isFinite(raw) && raw >= min && raw <= max ? raw : null;
}

function finiteNullableNumber(raw: unknown): number | null {
  if (raw === null || raw === undefined) return null;
  const num = Number(raw);
  return Number.isFinite(num) ? num : null;
}

function uniqueNonEmptyStrings(values: unknown[], maxLen: number): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const value of values) {
    if (typeof value !== "string") continue;
    const trimmed = safeSliceUtf16(value.trim(), maxLen);
    if (!trimmed || seen.has(trimmed)) continue;
    seen.add(trimmed);
    out.push(trimmed);
  }
  return out;
}

function normalizeOptionalSlug(raw: string | undefined, field: string): string | undefined {
  const cleaned = raw?.trim().toLowerCase();
  if (!cleaned) return undefined;
  if (!citySlugPattern.test(cleaned) || cleaned.length > 64) {
    throw new CanonicalSocialPlacesInputError(`Invalid ${field}`);
  }
  return cleaned;
}

function normalizeOptionalEnum<T extends string>(
  raw: string | undefined,
  allowed: ReadonlySet<T>,
  transform: "upper" | "lower",
  field: string,
): T | undefined {
  const trimmed = raw?.trim();
  if (!trimmed) return undefined;
  const normalized = transform === "upper" ? trimmed.toUpperCase() : trimmed.toLowerCase();
  if (!allowed.has(normalized as T)) {
    throw new CanonicalSocialPlacesInputError(`Invalid ${field}`);
  }
  return normalized as T;
}

function normalizeOptionalJurisdiction(raw: string | undefined): RegionJurisdiction | undefined {
  return normalizeOptionalEnum(raw, jurisdictionSet, "upper", "jurisdiction");
}

function normalizeOptionalCategory(raw: string | undefined): CanonicalPlaceCategory | undefined {
  return normalizeOptionalEnum(raw, categorySet, "lower", "category");
}

function normalizeOptionalCategories(
  raw: readonly CanonicalPlaceCategory[] | undefined,
): CanonicalPlaceCategory[] | undefined {
  if (!raw || raw.length === 0) return undefined;
  const deduped: CanonicalPlaceCategory[] = [];
  const seen = new Set<CanonicalPlaceCategory>();
  for (const item of raw) {
    const normalized = normalizeOptionalEnum(item, categorySet, "lower", "categories");
    if (normalized && !seen.has(normalized)) {
      seen.add(normalized);
      deduped.push(normalized);
    }
  }
  return deduped.length > 0 ? deduped : undefined;
}

function normalizeOptionalSearch(raw: string | undefined): string | undefined {
  const trimmed = raw?.trim();
  if (!trimmed) return undefined;
  if (trimmed.length > 120) {
    throw new CanonicalSocialPlacesInputError("q must be at most 120 characters");
  }
  return trimmed;
}

function normalizeIntRange(
  raw: number | undefined,
  fallback: number,
  min: number,
  max: number,
  errorMessage: string,
): number {
  if (raw === undefined) return fallback;
  if (!Number.isInteger(raw) || raw < min || raw > max) {
    throw new CanonicalSocialPlacesInputError(errorMessage);
  }
  return raw;
}

function normalizeLimit(raw: number | undefined): number {
  return normalizeIntRange(raw, 50, 1, 500, "limit must be an integer from 1-500");
}

function normalizeOffset(raw: number | undefined): number {
  return normalizeIntRange(raw, 0, 0, 1_000_000, "offset must be a non-negative integer");
}

export function parseBboxString(raw: string): BoundingBox {
  const tokens = raw.split(",");
  if (tokens.length !== 4 || tokens.some((tok) => tok.trim() === "")) {
    throw new CanonicalSocialPlacesInputError("bbox must be minLat,minLng,maxLat,maxLng");
  }
  const parts = tokens.map((tok) => Number(tok.trim()));
  if (parts.some((n) => !Number.isFinite(n))) {
    throw new CanonicalSocialPlacesInputError("bbox must be minLat,minLng,maxLat,maxLng");
  }
  const [minLat, minLng, maxLat, maxLng] = parts as [number, number, number, number];
  return normalizeOptionalBbox({ minLat, minLng, maxLat, maxLng })!;
}

function normalizeOptionalBbox(raw: BoundingBox | undefined): BoundingBox | undefined {
  if (!raw) return undefined;
  const { minLat, minLng, maxLat, maxLng } = raw;
  if (
    ![minLat, minLng, maxLat, maxLng].every(Number.isFinite) ||
    minLat < -90 || maxLat > 90 || minLng < -180 || maxLng > 180 ||
    minLat > maxLat || minLng > maxLng
  ) {
    throw new CanonicalSocialPlacesInputError("Invalid bbox coordinates");
  }
  return { minLat, minLng, maxLat, maxLng };
}

function formatBbox(bbox: BoundingBox): string {
  return `${bbox.minLat},${bbox.minLng},${bbox.maxLat},${bbox.maxLng}`;
}

const forbiddenPlaceUrlTokens = ["googleapis", "gstatic", "maps.google", "javascript:"];

function isSafeExternalPlaceUrl(url: string): boolean {
  if (!httpUrlPattern.test(url)) return false;
  const low = url.toLowerCase();
  return !forbiddenPlaceUrlTokens.some((tok) => low.includes(tok));
}

function parseOptionalPlaceInfo(raw: unknown): PlaceInfo | null {
  if (!isPlainObject(raw)) return null;
  const openingHours = optionalNullableString(raw.opening_hours, 240);
  const phone = optionalNullableString(raw.phone, 80);
  const rawWebsite = optionalNullableString(raw.website, 400);
  const website = rawWebsite && isSafeExternalPlaceUrl(rawWebsite) ? rawWebsite : null;
  const officialSocials = uniqueNonEmptyStrings(
    Array.isArray(raw.official_socials) ? raw.official_socials : [],
    400,
  )
    .filter(isSafeExternalPlaceUrl)
    .slice(0, 4);
  if (!openingHours && !phone && !website && officialSocials.length === 0) return null;
  return { opening_hours: openingHours, phone, website, official_socials: officialSocials };
}

function parseOptionalCoverImage(raw: unknown): CoverImage | null {
  if (!isPlainObject(raw)) return null;
  const url = optionalNullableString(raw.url, 600);
  if (!url) return null;
  const allowedUrl =
    url.startsWith("/metro/") ||
    url.startsWith("/assets/") ||
    url.startsWith("https://upload.wikimedia.org/");
  if (!allowedUrl || forbiddenPlaceUrlTokens.some((tok) => url.toLowerCase().includes(tok))) {
    return null;
  }
  const source =
    raw.source === "savvy_owned" || raw.source === "wikimedia_commons"
      ? raw.source
      : url.startsWith("/")
        ? "savvy_owned"
        : "wikimedia_commons";
  return {
    url,
    source,
    license: optionalNullableString(raw.license, 80),
    attribution: optionalNullableString(raw.attribution, 200),
  };
}
