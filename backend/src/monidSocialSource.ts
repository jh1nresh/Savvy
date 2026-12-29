import { lookup } from "node:dns/promises";
import { isIP } from "node:net";
import {
  AnalysisControlError,
  trackAnalysisOperation,
} from "./analysisUsage.js";
import type {
  AntiShillFlag,
  RegionJurisdiction,
  SocialLinkPlatform,
} from "./canonicalSocialPlaces.js";

export type MonidSocialPlatform =
  | "douyin"
  | "xiaohongshu"
  | "tiktok"
  | "youtube"
  | "reddit";

export type RegionalSourceRouting = {
  jurisdiction: RegionJurisdiction;
  primaryPlatforms: readonly SocialLinkPlatform[];
  monidSearchPlatforms: readonly MonidSocialPlatform[];
  groundingProvider: "amap" | "google_places";
};

/**
 * Region-first source routing rule:
 * - CN_MAINLAND: food & travel intelligence is sourced primarily from Mainland
 *   Chinese apps (Xiaohongshu + Douyin) and grounded via Amap.
 * - Non-mainland (TW / HK_MO / GLOBAL): sourced from international/regional apps
 *   (Threads, Instagram, YouTube, TikTok, Reddit) and grounded via Google Places.
 */
export function regionalSocialRouting(
  jurisdiction: RegionJurisdiction,
): RegionalSourceRouting {
  switch (jurisdiction) {
    case "CN_MAINLAND":
      return {
        jurisdiction,
        primaryPlatforms: ["xiaohongshu", "douyin"],
        monidSearchPlatforms: ["douyin", "xiaohongshu"],
        groundingProvider: "amap",
      };
    case "TW":
      return {
        jurisdiction,
        primaryPlatforms: ["threads", "instagram", "youtube", "tiktok", "reddit"],
        monidSearchPlatforms: ["youtube", "tiktok", "reddit"],
        groundingProvider: "google_places",
      };
    case "HK_MO":
      return {
        jurisdiction,
        primaryPlatforms: ["instagram", "threads", "youtube", "tiktok", "reddit", "xiaohongshu"],
        monidSearchPlatforms: ["youtube", "tiktok", "reddit", "xiaohongshu"],
        groundingProvider: "google_places",
      };
    case "GLOBAL":
      return {
        jurisdiction,
        primaryPlatforms: ["tiktok", "youtube", "reddit", "instagram", "threads"],
        monidSearchPlatforms: ["reddit", "youtube", "tiktok"],
        groundingProvider: "google_places",
      };
  }
}

export type ClassifiedMonidURL = {
  platform: MonidSocialPlatform;
  originalURL: string;
  normalizedHost: string;
  contentId?: string;
};

const MAX_URL_LENGTH = 2048;
const MAX_RESPONSE_BYTES = 1_500_000;
const DEFAULT_BASE_URL = "https://api.monid.ai";
const DEFAULT_TREG_BASE_URL = "https://treg.to";
// Nested strictly inside client HTTP (50s/55s) and UI outer (65s) timeouts.
export const MONID_DEFAULT_TIMEOUT_MS = 40_000;
export const MONID_MAX_TIMEOUT_MS = 45_000;
const DEFAULT_POLL_INTERVAL_MS = 1_500;
const DEFAULT_MAX_POLL_ATTEMPTS = 10;
const MAX_CAPTION_CHARS = 18_000;
const MAX_TIKTOK_REDIRECT_HOPS = 5;
const TIKTOK_UNWRAP_TIMEOUT_MS = 5_000;
const TIKTOK_TRANSCRIPT_DESC_THRESHOLD = 250;

export function classifyMonidSourceURL(rawUrl: string): ClassifiedMonidURL | undefined {
  if (typeof rawUrl !== "string") return undefined;
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.length > MAX_URL_LENGTH) return undefined;

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return undefined;
  }
  if (parsed.protocol !== "https:" || parsed.username || parsed.password || parsed.port) {
    return undefined;
  }

  const host = parsed.hostname.toLowerCase().replace(/^www\./, "");
  const path = parsed.pathname;

  if (
    host === "douyin.com" ||
    host === "v.douyin.com" ||
    host === "iesdouyin.com" ||
    host.endsWith(".douyin.com") ||
    host.endsWith(".iesdouyin.com")
  ) {
    const awemeMatch = path.match(/\/(?:video|note|share\/video)\/(\d{10,25})/);
    return {
      platform: "douyin",
      originalURL: parsed.toString(),
      normalizedHost: host,
      ...(awemeMatch?.[1] ? { contentId: awemeMatch[1] } : {}),
    };
  }

  if (
    host === "xiaohongshu.com" ||
    host === "xhslink.com" ||
    host.endsWith(".xiaohongshu.com")
  ) {
    const noteMatch = path.match(/\/(?:explore|discovery\/item|user\/profile\/[^/]+)\/([a-f0-9]{20,32})/i);
    return {
      platform: "xiaohongshu",
      originalURL: parsed.toString(),
      normalizedHost: host,
      ...(noteMatch?.[1] ? { contentId: noteMatch[1] } : {}),
    };
  }

  if (
    host === "tiktok.com" ||
    host === "m.tiktok.com" ||
    host === "vt.tiktok.com" ||
    host === "vm.tiktok.com" ||
    host.endsWith(".tiktok.com")
  ) {
    const videoMatch = path.match(/\/(?:video|photo|v)\/(\d{10,25})(?:\.html)?(?:\/|$)/i);
    return {
      platform: "tiktok",
      originalURL: parsed.toString(),
      normalizedHost: host,
      ...(videoMatch?.[1] ? { contentId: videoMatch[1] } : {}),
    };
  }

  if (
    host === "youtube.com" ||
    host === "m.youtube.com" ||
    host === "youtu.be"
  ) {
    let videoId: string | undefined;
    if (host === "youtu.be") {
      const seg = path.replace(/^\/+/, "").split("/")[0];
      if (seg && /^[A-Za-z0-9_-]{6,20}$/.test(seg)) videoId = seg;
    } else {
      const vParam = parsed.searchParams.get("v");
      const shortsMatch = path.match(/^\/(?:shorts|live|embed)\/([A-Za-z0-9_-]{6,20})/);
      const candidate = vParam ?? shortsMatch?.[1];
      if (candidate && /^[A-Za-z0-9_-]{6,20}$/.test(candidate)) videoId = candidate;
    }
    return {
      platform: "youtube",
      originalURL: parsed.toString(),
      normalizedHost: host,
      ...(videoId ? { contentId: videoId } : {}),
    };
  }

  if (
    host === "reddit.com" ||
    host === "old.reddit.com" ||
    host === "m.reddit.com" ||
    host === "redd.it" ||
    host.endsWith(".reddit.com")
  ) {
    const postMatch = host === "redd.it"
      ? path.match(/^\/([a-z0-9]{5,12})/i)
      : path.match(/\/comments\/([a-z0-9]{5,12})/i);
    return {
      platform: "reddit",
      originalURL: parsed.toString(),
      normalizedHost: host,
      ...(postMatch?.[1] ? { contentId: postMatch[1] } : {}),
    };
  }

  return undefined;
}

export type TregEndpointSpec = {
  endpointId: string;
  method: "GET" | "POST";
  supportsFree?: boolean;
  mapInput?: (input: Record<string, unknown>) => Record<string, unknown>;
  unwrapOutput?: (body: unknown) => unknown;
};

export type MonidEndpointSpec = {
  provider: string;
  endpoint: string;
  estimatedMicros: number;
  treg?: TregEndpointSpec;
};

function unwrapTregOutput(body: unknown, innerKey?: string): unknown {
  const rec = asRecord(body);
  if (!rec || !("output" in rec)) return body;
  const output = rec.output;
  if (innerKey) {
    const outRec = asRecord(output);
    if (outRec && innerKey in outRec) return outRec[innerKey];
  }
  return output;
}

function mapTikTokVideoInputForTreg(input: Record<string, unknown>): Record<string, unknown> {
  const raw = nonEmptyString(input.video) ?? nonEmptyString(input.video_id) ?? nonEmptyString(input.url);
  if (!raw) return input;
  if (/^\d{10,25}$/.test(raw)) return { video_id: raw };
  return { url: raw };
}

function mapTikTokUrlForTreg(input: Record<string, unknown>): Record<string, unknown> {
  const raw = nonEmptyString(input.url) ?? nonEmptyString(input.video);
  if (!raw) return {};
  if (/^\d{10,25}$/.test(raw)) return { url: `https://www.tiktok.com/@/video/${raw}` };
  return { url: raw };
}

function mapRedditPostIdForTreg(input: Record<string, unknown>): Record<string, unknown> {
  const raw = nonEmptyString(input.post_id) ?? nonEmptyString(input.post) ?? nonEmptyString(input.url);
  if (!raw) return {};
  if (/^t3_[a-z0-9]{5,12}$/i.test(raw)) return { post_id: raw };
  const classified = classifyMonidSourceURL(raw);
  const id = classified?.platform === "reddit" && classified.contentId
    ? classified.contentId
    : /^[a-z0-9]{5,12}$/i.test(raw)
      ? raw
      : undefined;
  return id ? { post_id: `t3_${id}` } : { post_id: raw };
}

export const MONID_ENDPOINTS = {
  // Mainland China (TikHub + JustOneAPI/AnyAPI failover)
  douyinVideoByShareUrl: {
    provider: "tikhub",
    endpoint: "/api/v1/douyin/app/v3/fetch_one_video_by_share_url",
    estimatedMicros: 1_000,
    treg: {
      endpointId: "tikhub.douyin-app-v3-fetch-one-video-by-share-url",
      method: "GET",
      supportsFree: true,
    },
  },
  douyinVideoById: {
    provider: "tikhub",
    endpoint: "/api/v1/douyin/app/v3/fetch_one_video",
    estimatedMicros: 1_000,
    treg: {
      endpointId: "tikhub.douyin-app-v3-fetch-one-video",
      method: "GET",
      supportsFree: true,
    },
  },
  douyinVideoComments: {
    provider: "tikhub",
    endpoint: "/api/v1/douyin/app/v3/fetch_video_comments",
    estimatedMicros: 1_000,
    treg: {
      endpointId: "tikhub.douyin-app-v3-fetch-video-comments",
      method: "GET",
      supportsFree: true,
    },
  },
  douyinSearch: {
    provider: "tikhub",
    endpoint: "/api/v1/douyin/search/fetch_general_search_v1",
    estimatedMicros: 10_000,
    treg: {
      endpointId: "treg.douyin.search.videos",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        q: nonEmptyString(input.keyword) ?? nonEmptyString(input.q) ?? "",
        ...(finiteNumber(input.count) !== undefined ? { limit: finiteNumber(input.count) } : {}),
      }),
      unwrapOutput: (body) => unwrapTregOutput(body),
    },
  },
  xiaohongshuNoteDetail: {
    provider: "tikhub",
    endpoint: "/api/v1/xiaohongshu/web_v3/fetch_note_detail",
    estimatedMicros: 10_000,
    treg: {
      endpointId: "tikhub.xiaohongshu-app-v2-get-image-note-detail",
      method: "GET",
      supportsFree: false,
      mapInput: (input) => ({
        ...(nonEmptyString(input.note_id) ? { note_id: nonEmptyString(input.note_id) } : {}),
        ...(nonEmptyString(input.url) ? { share_text: nonEmptyString(input.url) } : {}),
      }),
    },
  },
  xiaohongshuNoteFallback: {
    provider: "anyapi",
    endpoint: "/rednote.note",
    estimatedMicros: 12_000,
    treg: {
      endpointId: "justoneapi.xiaohongshu.note.detail",
      method: "GET",
      supportsFree: false,
      mapInput: (input) => ({
        noteId: nonEmptyString(input.noteId) ?? nonEmptyString(input.note_id) ?? nonEmptyString(input.url) ?? "",
      }),
    },
  },
  xiaohongshuNoteComments: {
    provider: "tikhub",
    endpoint: "/api/v1/xiaohongshu/app_v2/get_note_comments",
    estimatedMicros: 10_000,
    treg: {
      endpointId: "tikhub.xiaohongshu-app-v2-get-note-comments",
      method: "GET",
      supportsFree: false,
    },
  },
  xiaohongshuSearch: {
    provider: "tikhub",
    endpoint: "/api/v1/xiaohongshu/app_v2/search_notes",
    estimatedMicros: 10_000,
    treg: {
      endpointId: "tikhub.xiaohongshu-app-v2-search-notes",
      method: "GET",
      supportsFree: false,
    },
  },
  xiaohongshuSearchFallback: {
    provider: "anyapi",
    endpoint: "/rednote.search",
    estimatedMicros: 12_000,
    treg: {
      endpointId: "tikhub.xiaohongshu-app-v2-search-notes",
      method: "GET",
      supportsFree: false,
      mapInput: (input) => ({
        keyword: nonEmptyString(input.query) ?? nonEmptyString(input.keyword) ?? "",
        page: finiteNumber(input.page) ?? 1,
      }),
    },
  },
  // Non-mainland (Treg 200/day :free pool or Monid Free Social API via `sft`)
  tiktokVideoFree: {
    provider: "sft",
    endpoint: "/free/tiktok/video",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.tiktok.video.detail",
      method: "POST",
      supportsFree: true,
      mapInput: mapTikTokVideoInputForTreg,
      unwrapOutput: (body) => unwrapTregOutput(body, "video"),
    },
  },
  tiktokVideoFallback: {
    provider: "litescrape",
    endpoint: "/tiktok/video",
    estimatedMicros: 150,
    treg: {
      endpointId: "treg.tiktok.video.detail",
      method: "POST",
      supportsFree: false,
      mapInput: mapTikTokVideoInputForTreg,
      unwrapOutput: (body) => unwrapTregOutput(body, "video"),
    },
  },
  tiktokTranscriptFree: {
    provider: "sft",
    endpoint: "/free/tiktok/transcript",
    estimatedMicros: 0,
    treg: {
      endpointId: "scrapecreators.v1-tiktok-video-transcript",
      method: "GET",
      supportsFree: true,
      mapInput: mapTikTokUrlForTreg,
    },
  },
  tiktokCommentsFree: {
    provider: "sft",
    endpoint: "/free/tiktok/comments",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.tiktok.video.comments",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        ...mapTikTokVideoInputForTreg(input),
        ...(finiteNumber(input.limit) !== undefined ? { limit: finiteNumber(input.limit) } : {}),
      }),
      unwrapOutput: (body) => unwrapTregOutput(body),
    },
  },
  tiktokSearchFree: {
    provider: "sft",
    endpoint: "/free/tiktok/search",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.tiktok.search.videos",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        q: nonEmptyString(input.query) ?? nonEmptyString(input.q) ?? "",
        ...(finiteNumber(input.limit) !== undefined ? { limit: finiteNumber(input.limit) } : {}),
      }),
      unwrapOutput: (body) => unwrapTregOutput(body),
    },
  },
  youtubeVideoFree: {
    provider: "sft",
    endpoint: "/free/youtube/video",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.youtube.video.detail",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => {
        const raw = nonEmptyString(input.video) ?? nonEmptyString(input.url) ?? nonEmptyString(input.video_id);
        if (!raw) return {};
        return /^https?:\/\//i.test(raw) ? { url: raw } : { video_id: raw };
      },
      unwrapOutput: (body) => unwrapTregOutput(body, "video"),
    },
  },
  youtubeTranscriptFree: {
    provider: "sft",
    endpoint: "/free/youtube/transcript",
    estimatedMicros: 0,
    treg: {
      endpointId: "crawl4ai.youtube.video.captions",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        video: nonEmptyString(input.video) ?? nonEmptyString(input.url) ?? "",
      }),
    },
  },
  youtubeCommentsFree: {
    provider: "sft",
    endpoint: "/free/youtube/comments",
    estimatedMicros: 0,
  },
  youtubeSearchFree: {
    provider: "sft",
    endpoint: "/free/youtube/search",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.youtube.search.videos",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        q: nonEmptyString(input.query) ?? nonEmptyString(input.q) ?? "",
      }),
      unwrapOutput: (body) => unwrapTregOutput(body),
    },
  },
  redditPostFree: {
    provider: "sft",
    endpoint: "/free/reddit/post",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.reddit.post.detail",
      method: "POST",
      supportsFree: true,
      mapInput: mapRedditPostIdForTreg,
      unwrapOutput: (body) => unwrapTregOutput(body, "post"),
    },
  },
  redditCommentsFree: {
    provider: "sft",
    endpoint: "/free/reddit/comments",
    estimatedMicros: 0,
    treg: {
      endpointId: "crawl4ai.reddit.post.comments",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        url: nonEmptyString(input.post) ?? nonEmptyString(input.url) ?? "",
        ...(finiteNumber(input.limit) !== undefined ? { limit: finiteNumber(input.limit) } : {}),
      }),
    },
  },
  redditSearchFree: {
    provider: "sft",
    endpoint: "/free/reddit/search",
    estimatedMicros: 0,
    treg: {
      endpointId: "treg.reddit.search.posts",
      method: "POST",
      supportsFree: true,
      mapInput: (input) => ({
        q: nonEmptyString(input.query) ?? nonEmptyString(input.q) ?? "",
        ...(nonEmptyString(input.sort) ? { sort: nonEmptyString(input.sort) } : {}),
      }),
      unwrapOutput: (body) => unwrapTregOutput(body),
    },
  },
} as const satisfies Record<string, MonidEndpointSpec>;

export type MonidClientConfig = {
  apiKey?: string;
  baseURL?: string;
  tregToken?: string;
  tregBaseURL?: string;
  tregOrg?: string;
  tregUseFree?: boolean;
  fetchImpl?: typeof fetch;
  resolveHostImpl?: (host: string) => Promise<string[]>;
  timeoutMs?: number;
  pollIntervalMs?: number;
  maxPollAttempts?: number;
  maxBudgetMicros?: number;
  sleep?: (ms: number) => Promise<void>;
};

export type MonidRunResult<T = unknown> = {
  ok: boolean;
  status: number;
  runId?: string;
  output?: T;
  costMicros: number;
  rateLimited?: boolean;
  insufficientBalance?: boolean;
  errorMessage?: string;
};

export class MonidBudgetExceededError extends Error {
  constructor(readonly spentMicros: number, readonly maxBudgetMicros: number) {
    super(
      `Monid budget cap reached (${(spentMicros / 1_000_000).toFixed(4)} / ${(maxBudgetMicros / 1_000_000).toFixed(4)} USD)`,
    );
  }
}

export type SocialSourceConfigSummary = {
  provider: "hybrid" | "treg" | "monid" | "none";
  tregConfigured: boolean;
  tregUseFree: boolean;
  monidConfigured: boolean;
};

export function hasSocialSourceCredentials(
  env: NodeJS.ProcessEnv = process.env,
): boolean {
  return Boolean(env.TREG_TOKEN?.trim() || env.MONID_API_KEY?.trim());
}

export function describeSocialSourceConfig(
  env: NodeJS.ProcessEnv = process.env,
): SocialSourceConfigSummary {
  const tregConfigured = Boolean(env.TREG_TOKEN?.trim());
  const monidConfigured = Boolean(env.MONID_API_KEY?.trim());
  const tregUseFree = parseOptionalBoolEnv(env.TREG_USE_FREE, true);
  const provider = tregConfigured && monidConfigured
    ? "hybrid"
    : tregConfigured
      ? "treg"
      : monidConfigured
        ? "monid"
        : "none";
  return { provider, tregConfigured, tregUseFree, monidConfigured };
}

function parseSafeGatewayBaseURL(raw: string | undefined, defaultURL: string, envName: string): string {
  const candidate = (raw?.trim() || defaultURL).replace(/\/+$/, "");
  let parsed: URL;
  try {
    parsed = new URL(candidate);
  } catch {
    throw new Error(`${envName} must be a valid https URL`);
  }
  const host = parsed.hostname.toLowerCase().replace(/^\[/, "").replace(/\]$/, "");
  if (
    parsed.protocol !== "https:" ||
    parsed.username ||
    parsed.password ||
    !host ||
    host === "localhost" ||
    host.endsWith(".localhost") ||
    (isIP(host) !== 0 && isPrivateIPForMonid(host))
  ) {
    throw new Error(`${envName} must use a public https URL`);
  }
  return parsed.toString().replace(/\/+$/, "");
}

const DEFAULT_GATEWAY_HOSTS = new Set(["api.monid.ai", "treg.to"]);

async function defaultResolveHostAddresses(host: string): Promise<string[]> {
  const addresses = await lookup(host, { all: true, verbatim: true });
  return addresses.map((entry) => entry.address);
}

export class MonidClient {
  private readonly apiKey: string;
  private readonly baseURL: string;
  private readonly tregToken: string;
  private readonly tregBaseURL: string;
  private readonly tregOrg?: string;
  private readonly tregUseFree: boolean;
  private readonly fetchImpl: typeof fetch;
  private readonly resolveHostImpl: (host: string) => Promise<string[]>;
  private readonly timeoutMs: number;
  private readonly pollIntervalMs: number;
  private readonly maxPollAttempts: number;
  private readonly maxBudgetMicros?: number;
  private readonly sleepImpl: (ms: number) => Promise<void>;
  private spentMicros = 0;
  private reservedMicros = 0;
  private callCount = 0;

  constructor(config: MonidClientConfig = {}) {
    const key = config.apiKey?.trim() ?? "";
    const tregTok = config.tregToken?.trim() ?? "";
    if (!key && !tregTok) {
      throw new Error("MONID_API_KEY or TREG_TOKEN is required");
    }
    this.apiKey = key;
    this.baseURL = parseSafeGatewayBaseURL(config.baseURL, DEFAULT_BASE_URL, "MONID_API_BASE_URL");
    this.tregToken = tregTok;
    this.tregBaseURL = parseSafeGatewayBaseURL(config.tregBaseURL, DEFAULT_TREG_BASE_URL, "TREG_BASE_URL");
    this.tregOrg = config.tregOrg?.trim() || undefined;
    this.tregUseFree = config.tregUseFree ?? true;
    this.fetchImpl = config.fetchImpl ?? fetch;
    this.resolveHostImpl = config.resolveHostImpl ?? defaultResolveHostAddresses;
    this.timeoutMs = Math.max(1_000, Math.min(MONID_MAX_TIMEOUT_MS, config.timeoutMs ?? MONID_DEFAULT_TIMEOUT_MS));
    this.pollIntervalMs = Math.max(10, Math.min(10_000, config.pollIntervalMs ?? DEFAULT_POLL_INTERVAL_MS));
    this.maxPollAttempts = Math.max(1, Math.min(30, config.maxPollAttempts ?? DEFAULT_MAX_POLL_ATTEMPTS));
    this.maxBudgetMicros = config.maxBudgetMicros;
    this.sleepImpl = config.sleep ?? ((ms) => new Promise((resolve) => setTimeout(resolve, ms)));
  }

  get totalSpentMicros(): number {
    return this.spentMicros;
  }

  get totalCalls(): number {
    return this.callCount;
  }

  private reserveBudget(reserveMicros: number): number {
    const amount = Math.max(0, Math.round(reserveMicros));
    if (
      this.maxBudgetMicros !== undefined &&
      this.spentMicros + this.reservedMicros + amount > this.maxBudgetMicros
    ) {
      throw new MonidBudgetExceededError(this.spentMicros + this.reservedMicros, this.maxBudgetMicros);
    }
    this.reservedMicros += amount;
    return amount;
  }

  private releaseBudget(reserved: number): void {
    this.reservedMicros = Math.max(0, this.reservedMicros - reserved);
  }

  async run<T = unknown>(
    spec: MonidEndpointSpec,
    input: Record<string, unknown>,
  ): Promise<MonidRunResult<T>> {
    if (this.tregToken && spec.treg) {
      let tregResult: MonidRunResult<T> | undefined;
      try {
        tregResult = await this.runViaTreg<T>(spec, spec.treg, input);
      } catch (error) {
        if (error instanceof AnalysisControlError || error instanceof MonidBudgetExceededError) {
          throw error;
        }
        if (!this.apiKey) {
          throw error;
        }
        tregResult = undefined;
      }
      // Never ask another provider when Treg returned 451 (opted-out compliance refusal).
      if (tregResult?.ok || tregResult?.status === 451 || !this.apiKey) {
        return tregResult ?? {
          ok: false,
          status: 502,
          costMicros: 0,
          errorMessage: "Treg request failed",
        };
      }
      // Fall back to Monid when configured and Treg did not succeed (e.g. :free exhausted or upstream failure).
      const monidResult = await this.runViaMonid<T>(spec, input);
      const priorCost = tregResult?.costMicros ?? 0;
      return priorCost > 0
        ? { ...monidResult, costMicros: monidResult.costMicros + priorCost }
        : monidResult;
    }

    if (!this.apiKey) {
      return {
        ok: false,
        status: 501,
        costMicros: 0,
        errorMessage: `No Treg route configured for ${spec.provider}:${spec.endpoint}`,
      };
    }

    return this.runViaMonid<T>(spec, input);
  }

  private async runViaTreg<T>(
    spec: MonidEndpointSpec,
    tregSpec: TregEndpointSpec,
    input: Record<string, unknown>,
  ): Promise<MonidRunResult<T>> {
    const useFree = this.tregUseFree && tregSpec.supportsFree === true;
    const reserveMicros = useFree ? 0 : spec.estimatedMicros;
    const remainingBeforeMicros =
      this.maxBudgetMicros !== undefined
        ? Math.max(0, this.maxBudgetMicros - (this.spentMicros + this.reservedMicros))
        : undefined;
    const reserved = this.reserveBudget(reserveMicros);

    try {
      return await trackAnalysisOperation(
        { operation: "monid_social", reserveMicros },
        async () => {
          this.callCount += 1;
          const payload = tregSpec.mapInput ? tregSpec.mapInput(input) : input;
          const endpointSegment = useFree ? `${tregSpec.endpointId}:free` : tregSpec.endpointId;
          const url = new URL(`${this.tregBaseURL}/call/${endpointSegment}`);
          const headers: Record<string, string> = {
            "X-Treg-Token": this.tregToken,
            Accept: "application/json",
          };
          if (this.tregOrg) {
            headers["X-Treg-Org"] = this.tregOrg;
          }
          if (!useFree && remainingBeforeMicros !== undefined) {
            headers["X-Treg-Route-Max-Cost"] = (remainingBeforeMicros / 1_000_000).toFixed(6);
          }

          const init: RequestInit = { method: tregSpec.method, headers };
          if (tregSpec.method === "GET") {
            for (const [k, v] of Object.entries(payload)) {
              if (v === undefined || v === null || v === "") continue;
              url.searchParams.set(k, String(v));
            }
          } else {
            headers["Content-Type"] = "application/json";
            init.body = JSON.stringify(payload);
          }

          const response = await this.fetchJSON(url.toString(), init);
          const callId = nonEmptyString(response.headers.get("x-treg-call-id"));
          const rawCostHeader = response.headers.get("x-treg-cost-micro");
          const parsedHeaderCost = rawCostHeader !== null && rawCostHeader.trim() !== ""
            ? Number(rawCostHeader)
            : undefined;
          const roundedHeaderCost = parsedHeaderCost !== undefined ? Math.round(parsedHeaderCost) : undefined;
          const headerCostMicros =
            roundedHeaderCost !== undefined &&
            Number.isSafeInteger(roundedHeaderCost) &&
            roundedHeaderCost >= 0
              ? roundedHeaderCost
              : undefined;
          const resultState = response.headers.get("x-treg-result-state")?.trim().toLowerCase();

          if (response.status === 402) {
            const costMicros = headerCostMicros ?? 0;
            this.spentMicros += costMicros;
            return {
              ok: false,
              status: 402,
              runId: callId,
              costMicros,
              insufficientBalance: true,
              errorMessage: extractErrorMessage(response.body) ?? "Treg insufficient balance or cost cap exceeded",
            };
          }
          if (response.status === 429) {
            const costMicros = headerCostMicros ?? 0;
            this.spentMicros += costMicros;
            return {
              ok: false,
              status: 429,
              runId: callId,
              costMicros,
              rateLimited: true,
              errorMessage: extractErrorMessage(response.body) ?? "Treg rate limit or daily free quota reached",
            };
          }
          if (!response.ok) {
            const costMicros = headerCostMicros ?? 0;
            this.spentMicros += costMicros;
            return {
              ok: false,
              status: response.status,
              runId: callId,
              costMicros,
              errorMessage: extractErrorMessage(response.body) ?? `Treg HTTP ${response.status}`,
            };
          }

          const costMicros = headerCostMicros ?? (useFree ? 0 : spec.estimatedMicros);
          this.spentMicros += costMicros;

          if (resultState === "empty") {
            return {
              ok: false,
              status: 404,
              runId: callId,
              costMicros,
              errorMessage: "Treg returned empty result",
            };
          }

          const output = (tregSpec.unwrapOutput ? tregSpec.unwrapOutput(response.body) : response.body) as T;
          if (output === null || output === undefined) {
            return {
              ok: false,
              status: 404,
              runId: callId,
              costMicros,
              errorMessage: "Treg returned null output",
            };
          }
          return {
            ok: true,
            status: response.status,
            runId: callId,
            output,
            costMicros,
          };
        },
      );
    } finally {
      this.releaseBudget(reserved);
    }
  }

  private async runViaMonid<T>(
    spec: MonidEndpointSpec,
    input: Record<string, unknown>,
  ): Promise<MonidRunResult<T>> {
    const reserved = this.reserveBudget(spec.estimatedMicros);

    try {
      return await trackAnalysisOperation(
        { operation: "monid_social", reserveMicros: spec.estimatedMicros },
        async () => {
          this.callCount += 1;
          const response = await this.fetchJSON(`${this.baseURL}/v1/run`, {
            method: "POST",
            headers: {
              Authorization: `Bearer ${this.apiKey}`,
              "Content-Type": "application/json",
              Accept: "application/json",
            },
            body: JSON.stringify({
              provider: spec.provider,
              endpoint: spec.endpoint,
              input,
            }),
          });

          if (response.status === 402) {
            return {
              ok: false,
              status: 402,
              costMicros: 0,
              insufficientBalance: true,
              errorMessage: extractErrorMessage(response.body) ?? "Monid insufficient balance",
            };
          }
          if (response.status === 429) {
            return {
              ok: false,
              status: 429,
              costMicros: 0,
              rateLimited: true,
              errorMessage: extractErrorMessage(response.body) ?? "Monid rate limit reached",
            };
          }

          if (response.status === 202) {
            const runId = nonEmptyString(asRecord(response.body)?.runId);
            if (!runId) {
              return {
                ok: false,
                status: 502,
                costMicros: 0,
                errorMessage: "Monid async response missing runId",
              };
            }
            return this.pollRun<T>(runId, spec.estimatedMicros);
          }

          if (!response.ok) {
            return {
              ok: false,
              status: response.status,
              costMicros: 0,
              errorMessage: extractErrorMessage(response.body) ?? `Monid HTTP ${response.status}`,
            };
          }

          const record = asRecord(response.body);
          const providerHttpStatus = finiteNumber(asRecord(record?.providerResponse)?.httpStatus);
          const runStatus = nonEmptyString(record?.status);
          const costMicros = extractCostMicros(record) ?? spec.estimatedMicros;
          this.spentMicros += costMicros;

          if (runStatus && ["FAILED", "BLOCKED", "STOPPED", "TIMED_OUT"].includes(runStatus)) {
            return {
              ok: false,
              status: providerHttpStatus ?? 502,
              runId: nonEmptyString(record?.runId),
              costMicros,
              errorMessage: nonEmptyString(record?.reason) ?? `Monid run ${runStatus}`,
            };
          }

          if (providerHttpStatus !== undefined && providerHttpStatus >= 400) {
            return {
              ok: false,
              status: providerHttpStatus,
              runId: nonEmptyString(record?.runId),
              costMicros,
              rateLimited: providerHttpStatus === 429,
              errorMessage: `Monid upstream provider HTTP ${providerHttpStatus}`,
            };
          }

          const output = (record && "output" in record ? record.output : response.body) as T;
          return {
            ok: true,
            status: providerHttpStatus ?? response.status,
            runId: nonEmptyString(record?.runId),
            output,
            costMicros,
          };
        },
      );
    } finally {
      this.releaseBudget(reserved);
    }
  }

  private async pollRun<T>(runId: string, estimatedMicros: number): Promise<MonidRunResult<T>> {
    for (let attempt = 0; attempt < this.maxPollAttempts; attempt += 1) {
      await this.sleepImpl(this.pollIntervalMs);
      const poll = await this.fetchJSON(
        `${this.baseURL}/v1/runs/${encodeURIComponent(runId)}`,
        {
          method: "GET",
          headers: {
            Authorization: `Bearer ${this.apiKey}`,
            Accept: "application/json",
          },
        },
      );
      if (!poll.ok) {
        return {
          ok: false,
          status: poll.status,
          runId,
          costMicros: 0,
          rateLimited: poll.status === 429,
          errorMessage: extractErrorMessage(poll.body) ?? `Monid poll HTTP ${poll.status}`,
        };
      }
      const record = asRecord(poll.body);
      const status = nonEmptyString(record?.status);
      if (status === "COMPLETED") {
        const providerHttpStatus = finiteNumber(asRecord(record?.providerResponse)?.httpStatus) ?? 200;
        const costMicros = extractCostMicros(record) ?? estimatedMicros;
        this.spentMicros += costMicros;
        if (providerHttpStatus >= 400) {
          return {
            ok: false,
            status: providerHttpStatus,
            runId,
            costMicros,
            rateLimited: providerHttpStatus === 429,
            errorMessage: `Monid upstream provider HTTP ${providerHttpStatus}`,
          };
        }
        return {
          ok: true,
          status: providerHttpStatus,
          runId,
          output: record?.output as T,
          costMicros,
        };
      }
      if (status && ["FAILED", "BLOCKED", "STOPPED", "TIMED_OUT"].includes(status)) {
        const costMicros = extractCostMicros(record) ?? 0;
        this.spentMicros += costMicros;
        return {
          ok: false,
          status: 502,
          runId,
          costMicros,
          errorMessage: nonEmptyString(record?.reason) ?? `Monid run ${status}`,
        };
      }
    }
    return {
      ok: false,
      status: 504,
      runId,
      costMicros: 0,
      errorMessage: "Monid async run timed out while polling",
    };
  }

  private async assertPublicGatewayHost(url: string): Promise<void> {
    const parsed = new URL(url);
    const host = parsed.hostname.toLowerCase().replace(/^\[/, "").replace(/\]$/, "");
    if (DEFAULT_GATEWAY_HOSTS.has(host)) return;
    const addresses = await this.resolveHostImpl(host);
    if (addresses.length === 0 || addresses.some((address) => isPrivateIPForMonid(address))) {
      throw new Error(`Blocked non-public gateway host: ${host}`);
    }
  }

  private async fetchJSON(
    url: string,
    init: RequestInit,
  ): Promise<{ ok: boolean; status: number; body: unknown; headers: Headers }> {
    await this.assertPublicGatewayHost(url);
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    try {
      const response = await this.fetchImpl(url, { ...init, signal: controller.signal });
      const contentLength = Number(response.headers.get("content-length") ?? 0);
      if (Number.isFinite(contentLength) && contentLength > MAX_RESPONSE_BYTES) {
        await response.body?.cancel().catch(() => {});
        throw new Error("Monid response exceeds size limit");
      }
      const text = await readBoundedText(response, MAX_RESPONSE_BYTES);
      let body: unknown = undefined;
      if (text.trim()) {
        try {
          body = JSON.parse(text);
        } catch {
          body = { raw: text.slice(0, 500) };
        }
      }
      return { ok: response.ok, status: response.status, body, headers: response.headers };
    } finally {
      clearTimeout(timer);
    }
  }
}

function parseOptionalBoolEnv(raw: string | undefined, defaultValue: boolean): boolean {
  if (raw === undefined) return defaultValue;
  const normalized = raw.trim().toLowerCase();
  if (normalized === "0" || normalized === "false" || normalized === "off" || normalized === "no") {
    return false;
  }
  if (normalized === "1" || normalized === "true" || normalized === "on" || normalized === "yes") {
    return true;
  }
  return defaultValue;
}

export function createMonidClientFromEnv(
  env: NodeJS.ProcessEnv = process.env,
  overrides: Partial<MonidClientConfig> = {},
): MonidClient | undefined {
  const apiKey = overrides.apiKey?.trim() ?? env.MONID_API_KEY?.trim();
  const tregToken = overrides.tregToken?.trim() ?? env.TREG_TOKEN?.trim();
  if (!apiKey && !tregToken) return undefined;
  return new MonidClient({
    apiKey,
    baseURL: overrides.baseURL ?? env.MONID_API_BASE_URL,
    tregToken,
    tregBaseURL: overrides.tregBaseURL ?? env.TREG_BASE_URL,
    tregOrg: overrides.tregOrg ?? env.TREG_ORG,
    tregUseFree: overrides.tregUseFree ?? parseOptionalBoolEnv(env.TREG_USE_FREE, true),
    fetchImpl: overrides.fetchImpl,
    timeoutMs: overrides.timeoutMs,
    pollIntervalMs: overrides.pollIntervalMs,
    maxPollAttempts: overrides.maxPollAttempts,
    maxBudgetMicros: overrides.maxBudgetMicros,
    sleep: overrides.sleep,
  });
}

export type MonidStructuredPOI = {
  name: string;
  address?: string;
  city?: string;
  district?: string;
  latitude?: number;
  longitude?: number;
  amapId?: string;
  douyinPoiId?: string;
};

export type MonidResolvedSocialPost = {
  platform: MonidSocialPlatform;
  originalURL: string;
  resolvedURL: string;
  canonicalContentID?: string;
  title?: string;
  caption: string;
  transcript?: string;
  comments: string[];
  poi?: MonidStructuredPOI;
  authorHandle?: string;
  authorDisplayName?: string;
  publishedAt?: string;
  thumbnailURL?: string;
  engagement: {
    likes: number | null;
    replies: number | null;
    reposts: number | null;
    views: number | null;
    saves: number | null;
  };
  antiShillFlags: AntiShillFlag[];
  costMicros: number;
};

export type ResolveMonidPostOptions = {
  client?: MonidClient;
  env?: NodeJS.ProcessEnv;
  fetchComments?: boolean;
  fetchTranscript?: boolean;
  redirectFetchImpl?: typeof fetch;
  isSafePublicURL?: (url: URL) => Promise<boolean>;
};

export function detectAntiShillFlags(
  text: string,
  options: { isBrandSelfAccount?: boolean; isNewUnverifiedAccount?: boolean } = {},
): AntiShillFlag[] {
  const flags = new Set<AntiShillFlag>();
  const normalized = text.trim();
  if (/(?:#(?:ad|ads|sponsored|gifted|partner|paidpartnership)\b|#(?:广告|廣告|合作|探店合作|推广|推廣|恰饭|業配|合作邀約)(?=[\s#，。！!、.,]|$)|\[(?:广告|廣告|業配)\]|赞助合作|商業合作|商业合作)/i.test(normalized)) {
    flags.add("sponsored_hashtag");
  }
  if (/(?:左下角(?:团购|團購|链接|連結)|点击左下角|點擊左下角|团购券|團購券|优惠券码|優惠券碼|折扣码|折扣碼|promo\s*code|use\s+code\s+[a-z0-9_-]{3,}|affiliate\s+link|报我名字打折|報我名字打折)/i.test(normalized)) {
    flags.add("promo_code_or_affiliate_shill");
  }
  if (/(?:新店开业.{0,12}(?:福利|特价|免单|半价|打卡送)|試營運.{0,12}(?:打卡送|免費送)|grand\s+opening\s+promo)/i.test(normalized)) {
    flags.add("opening_promo_burst");
  }
  if (options.isBrandSelfAccount) {
    flags.add("brand_self_promo");
  }
  if (options.isNewUnverifiedAccount) {
    flags.add("unverified_new_account");
  }
  return [...flags];
}

export async function resolveMonidSocialPost(
  rawUrl: string,
  options: ResolveMonidPostOptions = {},
): Promise<MonidResolvedSocialPost | undefined> {
  const classified = classifyMonidSourceURL(rawUrl);
  if (!classified) return undefined;

  const client = options.client ?? createMonidClientFromEnv(options.env);
  if (!client) return undefined;

  const fetchComments = options.fetchComments ?? true;
  const fetchTranscript = options.fetchTranscript ?? true;

  try {
    switch (classified.platform) {
      case "douyin":
        return await resolveDouyinPost(classified, client, fetchComments);
      case "xiaohongshu":
        return await resolveXiaohongshuPost(classified, client, fetchComments);
      case "tiktok":
        return await resolveTikTokPost(
          classified,
          client,
          fetchTranscript,
          fetchComments,
          {
            redirectFetchImpl: options.redirectFetchImpl,
            isSafePublicURL: options.isSafePublicURL,
          },
        );
      case "youtube":
        return await resolveYouTubePost(classified, client, fetchTranscript);
      case "reddit":
        return await resolveRedditPost(classified, client, fetchComments);
    }
  } catch (error) {
    if (error instanceof AnalysisControlError || error instanceof MonidBudgetExceededError) {
      throw error;
    }
    return undefined;
  }
}

async function resolveDouyinPost(
  classified: ClassifiedMonidURL,
  client: MonidClient,
  fetchComments: boolean,
): Promise<MonidResolvedSocialPost | undefined> {
  let totalCost = 0;
  const videoRun = classified.contentId
    ? await client.run(MONID_ENDPOINTS.douyinVideoById, { aweme_id: classified.contentId })
    : await client.run(MONID_ENDPOINTS.douyinVideoByShareUrl, { share_url: classified.originalURL });
  totalCost += videoRun.costMicros;
  if (!videoRun.ok || !videoRun.output) return undefined;

  const detail = unwrapDouyinAweme(videoRun.output);
  if (!detail) return undefined;

  const awemeId = nonEmptyString(detail.aweme_id) ?? classified.contentId;
  const desc = nonEmptyString(detail.desc) ?? "";
  const poi = extractDouyinPOI(detail);
  const author = asRecord(detail.author);
  const stats = asRecord(detail.statistics);
  const comments: string[] = [];

  if (fetchComments && awemeId && (!poi || desc.length < 60)) {
    const commentsRun = await client.run(MONID_ENDPOINTS.douyinVideoComments, {
      aweme_id: awemeId,
      cursor: 0,
      count: 15,
    });
    totalCost += commentsRun.costMicros;
    if (commentsRun.ok && commentsRun.output) {
      comments.push(...extractCommentTexts(commentsRun.output, 15));
    }
  }

  const caption = assembleNormalizedCaption({
    title: nonEmptyString(detail.preview_title) ?? undefined,
    body: desc,
    poi,
    comments,
  });
  if (!caption) return undefined;

  const resolvedURL = awemeId
    ? `https://www.douyin.com/video/${awemeId}`
    : classified.originalURL;
  const handle = normalizeCreatorHandle(
    nonEmptyString(author?.unique_id) ?? nonEmptyString(author?.short_id) ?? nonEmptyString(author?.uid),
  );
  return {
    platform: "douyin",
    originalURL: classified.originalURL,
    resolvedURL,
    canonicalContentID: awemeId,
    title: nonEmptyString(detail.preview_title) ?? firstLine(desc, 120),
    caption,
    comments,
    poi,
    authorHandle: handle,
    authorDisplayName: nonEmptyString(author?.nickname),
    publishedAt: parseUnixOrIsoTimestamp(detail.create_time),
    thumbnailURL: firstHttpUrl(
      asRecord(asRecord(detail.video)?.cover)?.url_list,
      asRecord(asRecord(detail.video)?.origin_cover)?.url_list,
    ),
    engagement: {
      likes: finiteNumber(stats?.digg_count) ?? null,
      replies: finiteNumber(stats?.comment_count) ?? null,
      reposts: finiteNumber(stats?.share_count) ?? null,
      views: finiteNumber(stats?.play_count) ?? null,
      saves: finiteNumber(stats?.collect_count) ?? null,
    },
    antiShillFlags: detectAntiShillFlags(`${desc}\n${comments.join("\n")}`),
    costMicros: totalCost,
  };
}

async function resolveXiaohongshuPost(
  classified: ClassifiedMonidURL,
  client: MonidClient,
  fetchComments: boolean,
): Promise<MonidResolvedSocialPost | undefined> {
  let totalCost = 0;
  const input = classified.contentId
    ? { note_id: classified.contentId, url: classified.originalURL }
    : { url: classified.originalURL };

  let noteRun = await client.run(MONID_ENDPOINTS.xiaohongshuNoteDetail, input);
  totalCost += noteRun.costMicros;
  if ((!noteRun.ok || !noteRun.output) && classified.contentId) {
    const fallback = await client.run(MONID_ENDPOINTS.xiaohongshuNoteFallback, {
      noteId: classified.contentId,
    });
    totalCost += fallback.costMicros;
    if (fallback.ok && fallback.output) {
      noteRun = fallback;
    }
  }
  if (!noteRun.ok || !noteRun.output) return undefined;

  const note = unwrapXiaohongshuNote(noteRun.output);
  if (!note) return undefined;

  const noteId = nonEmptyString(note.note_id) ?? nonEmptyString(note.id) ?? classified.contentId;
  const title = nonEmptyString(note.title) ?? nonEmptyString(note.display_title);
  const desc = nonEmptyString(note.desc) ?? nonEmptyString(note.content) ?? "";
  const poi = extractXiaohongshuPOI(note);
  const user = asRecord(note.user) ?? asRecord(note.author);
  const interact = asRecord(note.interact_info) ?? asRecord(note.statistics);
  const comments: string[] = [];

  if (fetchComments && noteId) {
    const commentsRun = await client.run(MONID_ENDPOINTS.xiaohongshuNoteComments, {
      note_id: noteId,
    });
    totalCost += commentsRun.costMicros;
    if (commentsRun.ok && commentsRun.output) {
      comments.push(...extractCommentTexts(commentsRun.output, 15));
    }
  }

  const caption = assembleNormalizedCaption({
    title,
    body: desc,
    poi,
    comments,
  });
  if (!caption) return undefined;

  const resolvedURL = noteId
    ? `https://www.xiaohongshu.com/explore/${noteId}`
    : classified.originalURL;

  return {
    platform: "xiaohongshu",
    originalURL: classified.originalURL,
    resolvedURL,
    canonicalContentID: noteId,
    title,
    caption,
    comments,
    poi,
    authorHandle: normalizeCreatorHandle(
      nonEmptyString(user?.red_id) ?? nonEmptyString(user?.user_id) ?? nonEmptyString(user?.id),
    ),
    authorDisplayName: nonEmptyString(user?.nickname) ?? nonEmptyString(user?.name),
    publishedAt: parseUnixOrIsoTimestamp(note.time ?? note.create_time ?? note.published_at),
    thumbnailURL: firstHttpUrl(
      asRecord(note.cover)?.url_default,
      asRecord(note.cover)?.url,
      Array.isArray(note.image_list) ? asRecord(note.image_list[0])?.url_default : undefined,
      Array.isArray(note.images) ? note.images[0] : undefined,
    ),
    engagement: {
      likes: parseCountLike(interact?.liked_count ?? note.likes),
      replies: parseCountLike(interact?.comment_count ?? note.comments_count),
      reposts: parseCountLike(interact?.share_count ?? note.shares),
      views: parseCountLike(interact?.view_count ?? note.views),
      saves: parseCountLike(interact?.collected_count ?? note.saves),
    },
    antiShillFlags: detectAntiShillFlags(`${title ?? ""}\n${desc}\n${comments.join("\n")}`),
    costMicros: totalCost,
  };
}

export function isAllowedTikTokRedirectURL(url: URL): boolean {
  if (url.protocol !== "https:") return false;
  if (url.username || url.password || url.port) return false;
  const host = url.hostname.toLowerCase().replace(/^\[/, "").replace(/\]$/, "");
  if (!host || isIP(host)) return false;
  return host === "tiktok.com" || host.endsWith(".tiktok.com");
}

function parseIPv4Uint32ForMonid(host: string): number | undefined {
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

function isPrivateIPv4Uint32ForMonid(value: number): boolean {
  return (
    (value & 0xff000000) >>> 0 === 0x00000000 ||
    (value & 0xff000000) >>> 0 === 0x0a000000 ||
    (value & 0xffc00000) >>> 0 === 0x64400000 ||
    (value & 0xff000000) >>> 0 === 0x7f000000 ||
    (value & 0xffff0000) >>> 0 === 0xa9fe0000 ||
    (value & 0xfff00000) >>> 0 === 0xac100000 ||
    (value & 0xffffff00) >>> 0 === 0xc0000000 ||
    (value & 0xffffff00) >>> 0 === 0xc0000200 ||
    (value & 0xffffff00) >>> 0 === 0xc0586300 ||
    (value & 0xffff0000) >>> 0 === 0xc0a80000 ||
    (value & 0xfffe0000) >>> 0 === 0xc6120000 ||
    (value & 0xffffff00) >>> 0 === 0xc6336400 ||
    (value & 0xffffff00) >>> 0 === 0xcb007100 ||
    (value & 0xe0000000) >>> 0 === 0xe0000000
  );
}

function parseIPv6WordsForMonid(host: string): number[] | undefined {
  let normalized = host.toLowerCase();
  const lastColon = normalized.lastIndexOf(":");
  if (lastColon >= 0 && normalized.slice(lastColon + 1).includes(".")) {
    const ipv4 = parseIPv4Uint32ForMonid(normalized.slice(lastColon + 1));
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
  if (halves.length === 1) return left.length === 8 ? left : undefined;
  const right = parsePart(halves[1] ?? "");
  if (!right) return undefined;
  const missing = 8 - (left.length + right.length);
  if (missing < 1) return undefined;
  return [...left, ...Array<number>(missing).fill(0), ...right];
}

function isPrivateIPForMonid(address: string): boolean {
  const trimmed = address.trim().replace(/^\[/, "").replace(/\]$/, "");
  if (!trimmed || trimmed.includes("%")) return true;
  const family = isIP(trimmed);
  if (family === 4) {
    const ipv4 = parseIPv4Uint32ForMonid(trimmed);
    return ipv4 === undefined || isPrivateIPv4Uint32ForMonid(ipv4);
  }
  if (family === 6) {
    const words = parseIPv6WordsForMonid(trimmed);
    if (!words) return true;
    const [w0, w1, w2, w3, w4, w5] = words;
    if (w0 === 0 && w1 === 0 && w2 === 0 && w3 === 0 && w4 === 0 && w5 === 0) return true;
    if (w0 === 0 && w1 === 0 && w2 === 0 && w3 === 0 && w4 === 0 && w5 === 0xffff) return true;
    if (w0 === 0 && w1 === 0 && w2 === 0 && w3 === 0 && w4 === 0xffff && w5 === 0) return true;
    if (w0 === 0x0064 && w1 === 0xff9b) return true;
    if (w0 === 0x0100 && w1 === 0 && w2 === 0 && w3 === 0) return true;
    if (w0 === 0x2001 && (w1 === 0x0000 || (w1 === 0x0002 && w2 === 0x0000) || w1 === 0x0db8)) return true;
    if (w0 === 0x2002) return true;
    if ((w0 & 0xfff0) === 0x3ff0) return true;
    if ((w0 & 0xfe00) === 0xfc00) return true;
    if ((w0 & 0xffc0) === 0xfe80) return true;
    if ((w0 & 0xffc0) === 0xfec0) return true;
    if ((w0 & 0xff00) === 0xff00) return true;
    return false;
  }
  return true;
}

async function defaultIsSafePublicTikTokURL(url: URL): Promise<boolean> {
  if (!isAllowedTikTokRedirectURL(url)) return false;
  const host = url.hostname.toLowerCase().replace(/^\[/, "").replace(/\]$/, "");
  try {
    const addresses = await lookup(host, { all: true, verbatim: true });
    return addresses.length > 0 && addresses.every((addr) => !isPrivateIPForMonid(addr.address));
  } catch {
    return false;
  }
}

export async function unwrapTikTokShortURL(
  rawUrl: string,
  options: {
    fetchImpl?: typeof fetch;
    isSafePublicURL?: (url: URL) => Promise<boolean>;
    maxHops?: number;
    timeoutMs?: number;
  } = {},
): Promise<{ resolvedURL: string; contentId: string } | undefined> {
  let currentURL: URL;
  try {
    currentURL = new URL(rawUrl.trim());
  } catch {
    return undefined;
  }
  if (!isAllowedTikTokRedirectURL(currentURL)) return undefined;

  const alreadyClassified = classifyMonidSourceURL(currentURL.toString());
  if (alreadyClassified?.platform === "tiktok" && alreadyClassified.contentId) {
    return {
      resolvedURL: alreadyClassified.originalURL,
      contentId: alreadyClassified.contentId,
    };
  }

  const fetchImpl = options.fetchImpl ?? fetch;
  const isSafePublicURL = options.isSafePublicURL ?? defaultIsSafePublicTikTokURL;
  const maxHops = Math.max(1, Math.min(MAX_TIKTOK_REDIRECT_HOPS, options.maxHops ?? MAX_TIKTOK_REDIRECT_HOPS));
  const timeoutMs = Math.max(500, Math.min(10_000, options.timeoutMs ?? TIKTOK_UNWRAP_TIMEOUT_MS));

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const visited = new Set<string>([currentURL.toString()]);

  try {
    for (let hop = 0; hop < maxHops; hop += 1) {
      if (!isAllowedTikTokRedirectURL(currentURL) || !(await isSafePublicURL(currentURL))) {
        return undefined;
      }

      const response = await fetchImpl(currentURL.toString(), {
        method: "GET",
        headers: {
          "User-Agent": "Savvy social metadata fetcher/1.0",
          Accept: "text/html,application/xhtml+xml",
        },
        redirect: "manual",
        signal: controller.signal,
      });
      await response.body?.cancel().catch(() => {});

      if (response.status < 300 || response.status >= 400) {
        return undefined;
      }
      const location = response.headers.get("location")?.trim();
      if (!location || location.length > MAX_URL_LENGTH) {
        return undefined;
      }

      let nextURL: URL;
      try {
        nextURL = new URL(location, currentURL);
      } catch {
        return undefined;
      }
      if (!isAllowedTikTokRedirectURL(nextURL)) {
        return undefined;
      }

      const nextStr = nextURL.toString();
      if (nextStr.length > MAX_URL_LENGTH) return undefined;

      const classifiedNext = classifyMonidSourceURL(nextStr);
      if (classifiedNext?.platform === "tiktok" && classifiedNext.contentId) {
        return {
          resolvedURL: classifiedNext.originalURL,
          contentId: classifiedNext.contentId,
        };
      }

      if (visited.has(nextStr)) return undefined;
      visited.add(nextStr);
      currentURL = nextURL;
    }
    return undefined;
  } catch (error) {
    if (error instanceof AnalysisControlError) throw error;
    return undefined;
  } finally {
    clearTimeout(timer);
  }
}

function tiktokSftVideoTarget(contentId: string | undefined, fallbackURL: string): string {
  // sft /free/tiktok/* schema requires video string length 15..500; pure numeric snowflake IDs are 19 digits.
  if (contentId && /^\d{15,25}$/.test(contentId)) {
    return contentId;
  }
  return fallbackURL;
}

function hasTikTokPostFields(root: Record<string, unknown> | undefined): root is Record<string, unknown> {
  if (!root) return false;
  return Boolean(
    nonEmptyString(root.text) ??
    nonEmptyString(root.desc) ??
    nonEmptyString(root.description) ??
    nonEmptyString(root.title) ??
    nonEmptyString(root.id) ??
    nonEmptyString(root.aweme_id) ??
    nonEmptyString(root.post_id),
  );
}

async function resolveTikTokPost(
  classified: ClassifiedMonidURL,
  client: MonidClient,
  fetchTranscript: boolean,
  fetchComments: boolean,
  options: {
    redirectFetchImpl?: typeof fetch;
    isSafePublicURL?: (url: URL) => Promise<boolean>;
  } = {},
): Promise<MonidResolvedSocialPost | undefined> {
  let totalCost = 0;
  let effectiveURL = classified.originalURL;
  let effectiveContentId = classified.contentId;

  if (!effectiveContentId) {
    const unwrapped = await unwrapTikTokShortURL(classified.originalURL, {
      fetchImpl: options.redirectFetchImpl,
      isSafePublicURL: options.isSafePublicURL,
    });
    if (unwrapped) {
      effectiveURL = unwrapped.resolvedURL;
      effectiveContentId = unwrapped.contentId;
    }
  }

  const sftTarget = tiktokSftVideoTarget(effectiveContentId, effectiveURL);
  let videoRun: MonidRunResult | undefined;
  try {
    videoRun = await client.run(MONID_ENDPOINTS.tiktokVideoFree, {
      video: sftTarget,
    });
    totalCost += videoRun.costMicros;
  } catch (error) {
    if (error instanceof AnalysisControlError || error instanceof MonidBudgetExceededError) {
      throw error;
    }
    videoRun = undefined;
  }
  let sftRateLimited = videoRun?.rateLimited === true;

  let root = videoRun?.ok && videoRun.output ? unwrapSingleObject(videoRun.output) : undefined;
  if (!hasTikTokPostFields(root)) {
    const fallbackInput =
      effectiveContentId && /^\d{1,25}$/.test(effectiveContentId)
        ? { video_id: effectiveContentId }
        : { url: effectiveURL };
    const fallbackRun = await client.run(MONID_ENDPOINTS.tiktokVideoFallback, fallbackInput);
    totalCost += fallbackRun.costMicros;
    if (fallbackRun.ok && fallbackRun.output) {
      videoRun = fallbackRun;
      root = unwrapSingleObject(fallbackRun.output);
    }
  }
  if (!hasTikTokPostFields(root)) return undefined;

  const videoId = nonEmptyString(root.id) ?? nonEmptyString(root.aweme_id) ?? nonEmptyString(root.post_id) ?? effectiveContentId;
  const desc = nonEmptyString(root.text) ?? nonEmptyString(root.desc) ?? nonEmptyString(root.description) ?? nonEmptyString(root.title) ?? "";
  let transcript: string | undefined;
  const secondarySftTarget = tiktokSftVideoTarget(videoId, effectiveURL);

  if (fetchTranscript && !sftRateLimited && desc.length < TIKTOK_TRANSCRIPT_DESC_THRESHOLD) {
    try {
      const transcriptRun = await client.run(MONID_ENDPOINTS.tiktokTranscriptFree, {
        video: secondarySftTarget,
      });
      totalCost += transcriptRun.costMicros;
      if (transcriptRun.rateLimited) {
        sftRateLimited = true;
      }
      if (transcriptRun.ok && transcriptRun.output) {
        transcript = extractTranscriptText(transcriptRun.output);
      }
    } catch (error) {
      if (error instanceof AnalysisControlError || error instanceof MonidBudgetExceededError) {
        throw error;
      }
    }
  }

  const comments: string[] = [];
  if (fetchComments && !sftRateLimited && !transcript && desc.length < 80) {
    try {
      const commentsRun = await client.run(MONID_ENDPOINTS.tiktokCommentsFree, {
        video: secondarySftTarget,
        limit: 15,
      });
      totalCost += commentsRun.costMicros;
      if (commentsRun.ok && commentsRun.output) {
        comments.push(...extractCommentTexts(commentsRun.output, 15));
      }
    } catch (error) {
      if (error instanceof AnalysisControlError || error instanceof MonidBudgetExceededError) {
        throw error;
      }
    }
  }

  const caption = assembleNormalizedCaption({
    body: desc,
    transcript,
    comments,
  });
  if (!caption) return undefined;

  const author = asRecord(root.author);
  const stats = asRecord(root.stats) ?? asRecord(root.statistics);
  const resolvedURL =
    firstHttpUrl(root.url) ??
    (effectiveURL !== classified.originalURL
      ? effectiveURL
      : classified.contentId
        ? classified.originalURL
        : videoId
          ? `https://www.tiktok.com/@/video/${videoId}`
          : classified.originalURL);

  return {
    platform: "tiktok",
    originalURL: classified.originalURL,
    resolvedURL,
    canonicalContentID: videoId,
    title: firstLine(desc, 120),
    caption,
    transcript,
    comments,
    authorHandle: normalizeCreatorHandle(
      nonEmptyString(author?.handle) ?? nonEmptyString(author?.uniqueId) ?? nonEmptyString(author?.unique_id) ?? nonEmptyString(author?.username) ?? nonEmptyString(root.authorHandle),
    ),
    authorDisplayName: nonEmptyString(author?.displayName) ?? nonEmptyString(author?.nickname) ?? nonEmptyString(author?.name) ?? nonEmptyString(root.authorName),
    publishedAt: parseUnixOrIsoTimestamp(root.postedAt ?? root.createTime ?? root.create_time ?? root.created_at ?? root.publishedAt),
    thumbnailURL: firstHttpUrl(
      root.thumbnailUrl,
      asRecord(root.video)?.cover,
      asRecord(root.video)?.originCover,
      asRecord(root.video)?.dynamicCover,
      root.cover,
      root.thumbnail,
    ),
    engagement: {
      likes: parseCountLike(stats?.diggCount ?? stats?.likes ?? root.likes),
      replies: parseCountLike(stats?.commentCount ?? stats?.comments ?? root.comments),
      reposts: parseCountLike(stats?.shareCount ?? stats?.shares ?? root.shares),
      views: parseCountLike(stats?.playCount ?? stats?.plays ?? stats?.views ?? root.views),
      saves: parseCountLike(stats?.collectCount ?? stats?.saves ?? root.saves),
    },
    antiShillFlags: detectAntiShillFlags(`${desc}\n${transcript ?? ""}`),
    costMicros: totalCost,
  };
}

async function resolveYouTubePost(
  classified: ClassifiedMonidURL,
  client: MonidClient,
  fetchTranscript: boolean,
): Promise<MonidResolvedSocialPost | undefined> {
  let totalCost = 0;
  const videoRun = await client.run(MONID_ENDPOINTS.youtubeVideoFree, {
    video: classified.originalURL,
  });
  totalCost += videoRun.costMicros;
  if (!videoRun.ok || !videoRun.output) return undefined;

  const root = unwrapSingleObject(videoRun.output);
  if (!root) return undefined;

  const videoId = nonEmptyString(root.id) ?? nonEmptyString(root.videoId) ?? classified.contentId;
  const title = nonEmptyString(root.title);
  const description = nonEmptyString(root.text) ?? nonEmptyString(root.description) ?? "";
  let transcript: string | undefined;

  if (fetchTranscript && description.length < 400) {
    const transcriptRun = await client.run(MONID_ENDPOINTS.youtubeTranscriptFree, {
      video: classified.originalURL,
    });
    totalCost += transcriptRun.costMicros;
    if (transcriptRun.ok && transcriptRun.output) {
      transcript = extractTranscriptText(transcriptRun.output);
    }
  }

  const caption = assembleNormalizedCaption({
    title,
    body: description,
    transcript,
  });
  if (!caption) return undefined;

  const channel = asRecord(root.channel) ?? asRecord(root.author);
  const author = asRecord(root.author);
  const resolvedURL = videoId
    ? `https://www.youtube.com/watch?v=${videoId}`
    : classified.originalURL;

  return {
    platform: "youtube",
    originalURL: classified.originalURL,
    resolvedURL,
    canonicalContentID: videoId,
    title,
    caption,
    transcript,
    comments: [],
    authorHandle: normalizeCreatorHandle(
      nonEmptyString(author?.handle) ?? nonEmptyString(channel?.handle) ?? nonEmptyString(channel?.id) ?? nonEmptyString(root.channelId),
    ),
    authorDisplayName: nonEmptyString(author?.displayName) ?? nonEmptyString(channel?.name) ?? nonEmptyString(root.channelTitle) ?? nonEmptyString(root.authorName),
    publishedAt: parseUnixOrIsoTimestamp(root.postedAt ?? root.publishedAt ?? root.uploadDate),
    thumbnailURL: firstHttpUrl(
      root.thumbnailUrl,
      root.thumbnail,
      Array.isArray(root.thumbnails) ? asRecord(root.thumbnails[0])?.url : undefined,
    ),
    engagement: {
      likes: parseCountLike(root.likeCount ?? root.likes),
      replies: parseCountLike(root.commentCount ?? root.comments),
      reposts: null,
      views: parseCountLike(root.viewCount ?? root.views),
      saves: null,
    },
    antiShillFlags: detectAntiShillFlags(`${title ?? ""}\n${description}`),
    costMicros: totalCost,
  };
}

async function resolveRedditPost(
  classified: ClassifiedMonidURL,
  client: MonidClient,
  fetchComments: boolean,
): Promise<MonidResolvedSocialPost | undefined> {
  let totalCost = 0;
  const postRun = await client.run(MONID_ENDPOINTS.redditPostFree, {
    post: classified.originalURL,
  });
  totalCost += postRun.costMicros;
  if (!postRun.ok || !postRun.output) return undefined;

  const root = unwrapSingleObject(postRun.output);
  if (!root) return undefined;

  const title = nonEmptyString(root.title);
  const body = nonEmptyString(root.text) ?? nonEmptyString(root.selftext) ?? nonEmptyString(root.body) ?? "";
  const comments: string[] = [];

  if (fetchComments) {
    const commentsRun = await client.run(MONID_ENDPOINTS.redditCommentsFree, {
      post: classified.originalURL,
      limit: 25,
    });
    totalCost += commentsRun.costMicros;
    if (commentsRun.ok && commentsRun.output) {
      comments.push(...extractCommentTexts(commentsRun.output, 20));
    }
  }

  const caption = assembleNormalizedCaption({
    title,
    body,
    comments,
  });
  if (!caption) return undefined;

  const authorObj = asRecord(root.author);
  const authorRaw = nonEmptyString(authorObj?.handle) ?? nonEmptyString(root.author);
  const resolvedURL = nonEmptyString(root.permalink)
    ? `https://www.reddit.com${nonEmptyString(root.permalink)!.startsWith("/") ? "" : "/"}${nonEmptyString(root.permalink)}`
    : nonEmptyString(root.url) ?? classified.originalURL;

  return {
    platform: "reddit",
    originalURL: classified.originalURL,
    resolvedURL,
    canonicalContentID: nonEmptyString(root.id) ?? classified.contentId,
    title,
    caption,
    comments,
    authorHandle: normalizeCreatorHandle(authorRaw),
    authorDisplayName: nonEmptyString(authorObj?.displayName) ?? authorRaw,
    publishedAt: parseUnixOrIsoTimestamp(root.postedAt ?? root.created_utc ?? root.createdAt),
    thumbnailURL: firstHttpUrl(root.thumbnailUrl, root.thumbnail, root.image),
    engagement: {
      likes: parseCountLike(root.score ?? root.ups ?? root.likes),
      replies: parseCountLike(root.num_comments ?? root.commentCount ?? root.comments),
      reposts: null,
      views: null,
      saves: null,
    },
    antiShillFlags: detectAntiShillFlags(`${title ?? ""}\n${body}`),
    costMicros: totalCost,
  };
}

export type MonidCitySearchOptions = {
  cityName: string;
  cityQueryTerms?: string[];
  jurisdiction: RegionJurisdiction;
  platforms?: readonly MonidSocialPlatform[];
  limitPerPlatform?: number;
  client: MonidClient;
};

export async function searchMonidCitySocialPosts(
  options: MonidCitySearchOptions,
): Promise<MonidResolvedSocialPost[]> {
  const routing = regionalSocialRouting(options.jurisdiction);
  const platforms = options.platforms ?? routing.monidSearchPlatforms;
  const limit = Math.max(1, Math.min(25, options.limitPerPlatform ?? 10));
  const queries = options.cityQueryTerms?.length
    ? options.cityQueryTerms
    : defaultCitySearchQueries(options.cityName, options.jurisdiction);

  const effectiveQueries = queries
    .map((q) => q.trim())
    .filter((q) => q.length > 0);
  const queriesToRun = effectiveQueries.length > 0 ? [...new Set(effectiveQueries)] : [options.cityName];

  const results: MonidResolvedSocialPost[] = [];
  const seenUrls = new Set<string>();

  for (const platform of platforms) {
    for (const query of queriesToRun) {
      const posts = await searchSinglePlatform(platform, query, limit, options.client);
      for (const post of posts) {
        if (seenUrls.has(post.resolvedURL)) continue;
        seenUrls.add(post.resolvedURL);
        results.push(post);
      }
    }
  }

  return results;
}

function defaultCitySearchQueries(cityName: string, jurisdiction: RegionJurisdiction): string[] {
  if (jurisdiction === "CN_MAINLAND") {
    return [`${cityName} 必吃美食 避雷 探店`];
  }
  if (jurisdiction === "TW") {
    return [`${cityName} 美食 推薦 咖啡廳`];
  }
  return [`${cityName} best local food restaurants hidden gems`];
}

async function searchSinglePlatform(
  platform: MonidSocialPlatform,
  query: string,
  limit: number,
  client: MonidClient,
): Promise<MonidResolvedSocialPost[]> {
  switch (platform) {
    case "douyin": {
      const run = await client.run(MONID_ENDPOINTS.douyinSearch, {
        keyword: query,
        count: limit,
      });
      if (!run.ok || !run.output) return [];
      return extractDouyinSearchPosts(run.output, limit, run.costMicros);
    }
    case "xiaohongshu": {
      let run = await client.run(MONID_ENDPOINTS.xiaohongshuSearchFallback, {
        query,
      });
      if (!run.ok || !run.output) {
        const fallback = await client.run(MONID_ENDPOINTS.xiaohongshuSearch, {
          keyword: query,
          page: 1,
        });
        if (fallback.ok && fallback.output) run = fallback;
      }
      if (!run.ok || !run.output) return [];
      return extractXiaohongshuSearchPosts(run.output, limit, run.costMicros);
    }
    case "reddit": {
      const redditQuery = query.split(/\s+/).slice(0, 3).join(" ");
      const run = await client.run(MONID_ENDPOINTS.redditSearchFree, {
        query: redditQuery,
        limit: Math.min(limit, 10),
        sort: "top",
        postedWithin: "this-year",
      });
      if (!run.ok || !run.output) return [];
      return extractRedditSearchPosts(run.output, limit, run.costMicros);
    }
    case "youtube": {
      const run = await client.run(MONID_ENDPOINTS.youtubeSearchFree, {
        query,
        limit: Math.min(limit, 10),
      });
      if (!run.ok || !run.output) return [];
      return extractYouTubeSearchPosts(run.output, limit, run.costMicros);
    }
    case "tiktok": {
      const run = await client.run(MONID_ENDPOINTS.tiktokSearchFree, {
        query,
        limit: Math.min(limit, 20),
      });
      if (!run.ok || !run.output) return [];
      return extractTikTokSearchPosts(run.output, limit, run.costMicros);
    }
  }
}

function extractDouyinSearchPosts(
  output: unknown,
  limit: number,
  totalCost: number,
): MonidResolvedSocialPost[] {
  const items = extractArrayField(output, ["videos", "data", "aweme_list", "items", "list"]);
  const posts: MonidResolvedSocialPost[] = [];
  for (const raw of items) {
    if (posts.length >= limit) break;
    const rec = asRecord(raw);
    const aweme = asRecord(rec?.aweme_info) ?? rec;
    if (!aweme) continue;
    const awemeId = nonEmptyString(aweme.aweme_id) ?? nonEmptyString(aweme.id);
    const desc = nonEmptyString(aweme.desc) ?? "";
    const poi = extractDouyinPOI(aweme);
    const caption = assembleNormalizedCaption({ body: desc, poi });
    if (!awemeId || !caption) continue;
    const author = asRecord(aweme.author);
    const stats = asRecord(aweme.statistics);
    const url = `https://www.douyin.com/video/${awemeId}`;
    posts.push({
      platform: "douyin",
      originalURL: url,
      resolvedURL: url,
      canonicalContentID: awemeId,
      title: firstLine(desc, 120),
      caption,
      comments: [],
      poi,
      authorHandle: normalizeCreatorHandle(
        nonEmptyString(author?.unique_id) ?? nonEmptyString(author?.short_id) ?? nonEmptyString(author?.uid),
      ),
      authorDisplayName: nonEmptyString(author?.nickname),
      publishedAt: parseUnixOrIsoTimestamp(aweme.create_time),
      thumbnailURL: firstHttpUrl(asRecord(asRecord(aweme.video)?.cover)?.url_list),
      engagement: {
        likes: finiteNumber(stats?.digg_count) ?? null,
        replies: finiteNumber(stats?.comment_count) ?? null,
        reposts: finiteNumber(stats?.share_count) ?? null,
        views: finiteNumber(stats?.play_count) ?? null,
        saves: finiteNumber(stats?.collect_count) ?? null,
      },
      antiShillFlags: detectAntiShillFlags(desc),
      costMicros: posts.length === 0 ? totalCost : 0,
    });
  }
  return posts;
}

function extractXiaohongshuSearchPosts(
  output: unknown,
  limit: number,
  totalCost: number,
): MonidResolvedSocialPost[] {
  const items = extractArrayField(output, ["items", "notes", "data", "list"]);
  const posts: MonidResolvedSocialPost[] = [];
  for (const raw of items) {
    if (posts.length >= limit) break;
    const rec = asRecord(raw);
    const note = asRecord(rec?.note_card) ?? asRecord(rec?.note) ?? rec;
    if (!note) continue;
    const noteId = nonEmptyString(note.noteId) ?? nonEmptyString(note.note_id) ?? nonEmptyString(note.id) ?? nonEmptyString(rec?.id);
    const title = nonEmptyString(note.display_title) ?? nonEmptyString(note.title);
    const desc = nonEmptyString(note.description) ?? nonEmptyString(note.desc) ?? nonEmptyString(note.content) ?? "";
    const poi = extractXiaohongshuPOI(note);
    const caption = assembleNormalizedCaption({ title, body: desc, poi });
    if (!noteId || !caption) continue;
    const user = asRecord(note.user) ?? asRecord(note.author);
    const interact = asRecord(note.interact_info) ?? asRecord(note.statistics);
    const url = `https://www.xiaohongshu.com/explore/${noteId}`;
    posts.push({
      platform: "xiaohongshu",
      originalURL: url,
      resolvedURL: url,
      canonicalContentID: noteId,
      title,
      caption,
      comments: [],
      poi,
      authorHandle: normalizeCreatorHandle(
        nonEmptyString(note.authorUserId) ?? nonEmptyString(user?.red_id) ?? nonEmptyString(user?.user_id) ?? nonEmptyString(user?.id),
      ),
      authorDisplayName: nonEmptyString(note.authorNickname) ?? nonEmptyString(user?.nickname) ?? nonEmptyString(user?.name),
      publishedAt: parseUnixOrIsoTimestamp(note.createdUtc ?? note.time ?? note.create_time ?? note.published_at),
      thumbnailURL: firstHttpUrl(note.image, asRecord(note.cover)?.url_default, asRecord(note.cover)?.url),
      engagement: {
        likes: parseCountLike(note.likeCount ?? interact?.liked_count ?? note.likes),
        replies: parseCountLike(note.commentCount ?? interact?.comment_count ?? note.comments_count),
        reposts: parseCountLike(note.shareCount ?? interact?.share_count ?? note.shares),
        views: parseCountLike(interact?.view_count ?? note.views),
        saves: parseCountLike(note.collectCount ?? interact?.collected_count ?? note.saves),
      },
      antiShillFlags: detectAntiShillFlags(`${title ?? ""}\n${desc}`),
      costMicros: posts.length === 0 ? totalCost : 0,
    });
  }
  return posts;
}

function extractRedditSearchPosts(
  output: unknown,
  limit: number,
  totalCost: number,
): MonidResolvedSocialPost[] {
  const items = extractArrayField(output, ["posts", "items", "results", "data"]);
  const posts: MonidResolvedSocialPost[] = [];
  for (const raw of items) {
    if (posts.length >= limit) break;
    const rec = asRecord(raw);
    if (!rec) continue;
    const id = nonEmptyString(rec.id);
    const title = nonEmptyString(rec.title);
    const body = nonEmptyString(rec.text) ?? nonEmptyString(rec.selftext) ?? nonEmptyString(rec.body) ?? "";
    const permalink = nonEmptyString(rec.permalink);
    const url = permalink
      ? `https://www.reddit.com${permalink.startsWith("/") ? "" : "/"}${permalink}`
      : firstHttpUrl(rec.url);
    const caption = assembleNormalizedCaption({ title, body });
    if (!url || !caption) continue;
    const authorObj = asRecord(rec.author);
    const authorRaw = nonEmptyString(authorObj?.handle) ?? nonEmptyString(rec.author);
    posts.push({
      platform: "reddit",
      originalURL: url,
      resolvedURL: url,
      canonicalContentID: id,
      title,
      caption,
      comments: [],
      authorHandle: normalizeCreatorHandle(authorRaw),
      authorDisplayName: nonEmptyString(authorObj?.displayName) ?? authorRaw,
      publishedAt: parseUnixOrIsoTimestamp(rec.postedAt ?? rec.created_utc ?? rec.createdAt),
      engagement: {
        likes: parseCountLike(rec.score ?? rec.ups ?? rec.likes),
        replies: parseCountLike(rec.num_comments ?? rec.commentCount ?? rec.comments),
        reposts: null,
        views: null,
        saves: null,
      },
      antiShillFlags: detectAntiShillFlags(`${title ?? ""}\n${body}`),
      costMicros: posts.length === 0 ? totalCost : 0,
    });
  }
  return posts;
}

function extractYouTubeSearchPosts(
  output: unknown,
  limit: number,
  totalCost: number,
): MonidResolvedSocialPost[] {
  const items = extractArrayField(output, ["videos", "items", "results", "data"]);
  const posts: MonidResolvedSocialPost[] = [];
  for (const raw of items) {
    if (posts.length >= limit) break;
    const rec = asRecord(raw);
    if (!rec) continue;
    const videoId = nonEmptyString(rec.videoId) ?? nonEmptyString(rec.id);
    const title = nonEmptyString(rec.title);
    const body = nonEmptyString(rec.text) ?? nonEmptyString(rec.description) ?? nonEmptyString(rec.snippet) ?? "";
    const url = videoId
      ? `https://www.youtube.com/watch?v=${videoId}`
      : firstHttpUrl(rec.url);
    const caption = assembleNormalizedCaption({ title, body });
    if (!url || !caption) continue;
    const channel = asRecord(rec.channel);
    const author = asRecord(rec.author);
    posts.push({
      platform: "youtube",
      originalURL: url,
      resolvedURL: url,
      canonicalContentID: videoId,
      title,
      caption,
      comments: [],
      authorHandle: normalizeCreatorHandle(nonEmptyString(author?.handle) ?? nonEmptyString(channel?.handle) ?? nonEmptyString(rec.channelId)),
      authorDisplayName: nonEmptyString(author?.displayName) ?? nonEmptyString(channel?.name) ?? nonEmptyString(rec.channelTitle),
      publishedAt: parseUnixOrIsoTimestamp(rec.postedAt ?? rec.publishedAt ?? rec.uploadDate),
      thumbnailURL: firstHttpUrl(rec.thumbnailUrl, rec.thumbnail),
      engagement: {
        likes: parseCountLike(rec.likeCount ?? rec.likes),
        replies: parseCountLike(rec.commentCount ?? rec.comments),
        reposts: null,
        views: parseCountLike(rec.viewCount ?? rec.views),
        saves: null,
      },
      antiShillFlags: detectAntiShillFlags(`${title ?? ""}\n${body}`),
      costMicros: posts.length === 0 ? totalCost : 0,
    });
  }
  return posts;
}

function extractTikTokSearchPosts(
  output: unknown,
  limit: number,
  totalCost: number,
): MonidResolvedSocialPost[] {
  const items = extractArrayField(output, ["videos", "items", "results", "data"]);
  const posts: MonidResolvedSocialPost[] = [];
  for (const raw of items) {
    if (posts.length >= limit) break;
    const rec = asRecord(raw);
    if (!rec) continue;
    const videoId = nonEmptyString(rec.id) ?? nonEmptyString(rec.aweme_id) ?? nonEmptyString(rec.post_id);
    const desc = nonEmptyString(rec.text) ?? nonEmptyString(rec.desc) ?? nonEmptyString(rec.description) ?? nonEmptyString(rec.title) ?? "";
    const author = asRecord(rec.author);
    const handle = nonEmptyString(author?.handle) ?? nonEmptyString(author?.uniqueId) ?? nonEmptyString(author?.unique_id) ?? nonEmptyString(author?.username);
    const url = firstHttpUrl(rec.url) ?? (videoId && handle ? `https://www.tiktok.com/@${handle}/video/${videoId}` : undefined);
    const caption = assembleNormalizedCaption({ body: desc });
    if (!url || !caption) continue;
    const stats = asRecord(rec.stats) ?? asRecord(rec.statistics);
    posts.push({
      platform: "tiktok",
      originalURL: url,
      resolvedURL: url,
      canonicalContentID: videoId,
      title: firstLine(desc, 120),
      caption,
      comments: [],
      authorHandle: normalizeCreatorHandle(handle),
      authorDisplayName: nonEmptyString(author?.displayName) ?? nonEmptyString(author?.nickname) ?? nonEmptyString(author?.name),
      publishedAt: parseUnixOrIsoTimestamp(rec.postedAt ?? rec.createTime ?? rec.create_time ?? rec.created_at),
      thumbnailURL: firstHttpUrl(rec.thumbnailUrl, asRecord(rec.video)?.cover, rec.cover),
      engagement: {
        likes: parseCountLike(stats?.diggCount ?? stats?.likes ?? rec.likes),
        replies: parseCountLike(stats?.commentCount ?? stats?.comments ?? rec.comments),
        reposts: parseCountLike(stats?.shareCount ?? stats?.shares ?? rec.shares),
        views: parseCountLike(stats?.playCount ?? stats?.plays ?? stats?.views ?? rec.views),
        saves: parseCountLike(stats?.collectCount ?? stats?.saves ?? rec.saves),
      },
      antiShillFlags: detectAntiShillFlags(desc),
      costMicros: posts.length === 0 ? totalCost : 0,
    });
  }
  return posts;
}

function unwrapDouyinAweme(output: unknown): Record<string, unknown> | undefined {
  const rec = asRecord(output);
  if (!rec) return undefined;
  const data = asRecord(rec.data) ?? rec;
  if (asRecord(data.aweme_detail)) return asRecord(data.aweme_detail);
  if (Array.isArray(data.aweme_list) && asRecord(data.aweme_list[0])) {
    return asRecord(data.aweme_list[0]);
  }
  if (asRecord(data.item_info)) return asRecord(data.item_info);
  return data;
}

function unwrapXiaohongshuNote(output: unknown): Record<string, unknown> | undefined {
  const rec = asRecord(output);
  if (!rec) return undefined;
  const data = asRecord(rec.data) ?? rec;
  if (Array.isArray(data.items) && asRecord(data.items[0])) {
    const first = asRecord(data.items[0])!;
    return asRecord(first.note_card) ?? first;
  }
  return asRecord(data.note_card) ?? asRecord(data.note) ?? data;
}

function unwrapSingleObject(output: unknown): Record<string, unknown> | undefined {
  const rec = asRecord(output);
  if (!rec) return undefined;
  const data = asRecord(rec.data);
  return (
    asRecord(data?.item) ??
    asRecord(rec.item) ??
    asRecord(asRecord(rec.itemInfo)?.itemStruct) ??
    data ??
    asRecord(rec.video) ??
    asRecord(rec.post) ??
    rec
  );
}

function extractDouyinPOI(detail: Record<string, unknown>): MonidStructuredPOI | undefined {
  const poi = asRecord(detail.poi_info) ?? asRecord(detail.poi_data);
  if (!poi) return undefined;
  const name = nonEmptyString(poi.poi_name) ?? nonEmptyString(poi.name);
  if (!name) return undefined;
  const addrInfo = asRecord(poi.address_info);
  const address =
    nonEmptyString(addrInfo?.simple_addr) ??
    nonEmptyString(addrInfo?.address) ??
    nonEmptyString(poi.address);
  const lat = finiteNumber(poi.poi_latitude ?? poi.latitude ?? poi.lat);
  const lng = finiteNumber(poi.poi_longitude ?? poi.longitude ?? poi.lng);
  return {
    name,
    ...(address ? { address } : {}),
    ...(nonEmptyString(addrInfo?.city) ? { city: nonEmptyString(addrInfo?.city) } : {}),
    ...(nonEmptyString(addrInfo?.district) ? { district: nonEmptyString(addrInfo?.district) } : {}),
    ...(lat !== undefined && lng !== undefined && Math.abs(lat) <= 90 && Math.abs(lng) <= 180
      ? { latitude: lat, longitude: lng }
      : {}),
    ...(nonEmptyString(poi.poi_id) ? { douyinPoiId: nonEmptyString(poi.poi_id) } : {}),
  };
}

function extractXiaohongshuPOI(note: Record<string, unknown>): MonidStructuredPOI | undefined {
  const poi = asRecord(note.poi) ?? asRecord(note.location) ?? asRecord(note.geo);
  if (!poi) return undefined;
  const name = nonEmptyString(poi.name) ?? nonEmptyString(poi.poi_name) ?? nonEmptyString(poi.title);
  if (!name) return undefined;
  const address = nonEmptyString(poi.address) ?? nonEmptyString(poi.full_address);
  const lat = finiteNumber(poi.latitude ?? poi.lat);
  const lng = finiteNumber(poi.longitude ?? poi.lng);
  return {
    name,
    ...(address ? { address } : {}),
    ...(nonEmptyString(poi.city) ? { city: nonEmptyString(poi.city) } : {}),
    ...(lat !== undefined && lng !== undefined && Math.abs(lat) <= 90 && Math.abs(lng) <= 180
      ? { latitude: lat, longitude: lng }
      : {}),
  };
}

function extractTranscriptText(output: unknown): string | undefined {
  if (typeof output === "string") return output.trim() || undefined;
  const rec = asRecord(output);
  if (!rec) return undefined;
  const direct = nonEmptyString(rec.transcript) ?? nonEmptyString(rec.text) ?? nonEmptyString(asRecord(rec.data)?.transcript);
  if (direct) return direct;
  const segments = extractArrayField(output, ["segments", "captions", "items", "transcript"]);
  const joined = segments
    .map((item) => {
      if (typeof item === "string") return item.trim();
      const entry = asRecord(item);
      return nonEmptyString(entry?.text) ?? nonEmptyString(entry?.content) ?? "";
    })
    .filter(Boolean)
    .join(" ");
  return joined.trim() || undefined;
}

function extractCommentTexts(output: unknown, limit: number): string[] {
  const items = extractArrayField(output, ["comments", "items", "data", "list"]);
  const out: string[] = [];
  for (const raw of items) {
    if (out.length >= limit) break;
    if (typeof raw === "string") {
      const cleaned = raw.trim();
      if (cleaned.length >= 4) out.push(cleaned.slice(0, 400));
      continue;
    }
    const rec = asRecord(raw);
    const text =
      nonEmptyString(rec?.text) ??
      nonEmptyString(rec?.content) ??
      nonEmptyString(rec?.body);
    if (text && text.length >= 4) {
      out.push(text.slice(0, 400));
    }
  }
  return out;
}

function assembleNormalizedCaption(parts: {
  title?: string;
  body?: string;
  poi?: MonidStructuredPOI;
  transcript?: string;
  comments?: string[];
}): string {
  const sections: string[] = [];
  if (parts.title?.trim()) {
    sections.push(parts.title.trim());
  }
  if (parts.poi?.name) {
    const poiLine = parts.poi.address
      ? `📍 ${parts.poi.name} (${parts.poi.address})`
      : `📍 ${parts.poi.name}`;
    sections.push(poiLine);
  }
  if (parts.body?.trim()) {
    const body = parts.body.trim();
    if (!parts.title || body !== parts.title.trim()) {
      sections.push(body);
    }
  }
  if (parts.transcript?.trim()) {
    sections.push(`Transcript:\n${parts.transcript.trim()}`);
  }
  if (parts.comments && parts.comments.length > 0) {
    sections.push(`Top comments:\n${parts.comments.map((c) => `- ${c}`).join("\n")}`);
  }
  const combined = sections.join("\n\n").trim();
  if (combined.length <= MAX_CAPTION_CHARS) return combined;
  return combined.slice(0, MAX_CAPTION_CHARS);
}

function extractArrayField(output: unknown, keys: string[]): unknown[] {
  if (Array.isArray(output)) return output;
  const rec = asRecord(output);
  if (!rec) return [];
  for (const key of keys) {
    if (Array.isArray(rec[key])) return rec[key] as unknown[];
  }
  const nested = asRecord(rec.data);
  if (nested) {
    for (const key of keys) {
      if (Array.isArray(nested[key])) return nested[key] as unknown[];
    }
  }
  return [];
}

export function extractCostMicros(record: Record<string, unknown> | undefined): number | undefined {
  const billing = asRecord(record?.billing);
  const reportedCost = asRecord(billing?.reportedCost);
  if (reportedCost) {
    const amount = finiteNumber(reportedCost.value ?? reportedCost.amount);
    if (amount !== undefined && amount >= 0) {
      const unit = nonEmptyString(reportedCost.unit)?.toUpperCase();
      if (unit === "MICRO_DOLLAR" || unit === "MICRO_USD" || unit === "MICROS") {
        return Math.round(amount);
      }
      if (unit === "CENT" || unit === "CENTS") {
        return Math.round(amount * 10_000);
      }
      return Math.round(amount * 1_000_000);
    }
  }

  const cost = asRecord(record?.cost);
  const usd = finiteNumber(cost?.value ?? cost?.amount ?? record?.costUsd);
  if (usd === undefined || usd < 0) return undefined;
  const costUnit = nonEmptyString(cost?.unit)?.toUpperCase();
  if (costUnit === "MICRO_DOLLAR" || costUnit === "MICRO_USD" || costUnit === "MICROS") {
    return Math.round(usd);
  }
  return Math.round(usd * 1_000_000);
}

function extractErrorMessage(body: unknown): string | undefined {
  const rec = asRecord(body);
  return nonEmptyString(rec?.message) ?? nonEmptyString(rec?.error);
}

async function readBoundedText(response: Response, maxBytes: number): Promise<string> {
  const reader = response.body?.getReader();
  if (!reader) return "";
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value.byteLength > maxBytes - total) {
        throw new Error("Monid response exceeds size limit");
      }
      chunks.push(value);
      total += value.byteLength;
    }
    return Buffer.concat(chunks).toString("utf8");
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

function normalizeCreatorHandle(raw: string | undefined): string | undefined {
  if (!raw) return undefined;
  const cleaned = raw
    .trim()
    .replace(/^@+/, "")
    .replace(/[^A-Za-z0-9._-]/g, "_")
    .replace(/_+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 60);
  if (!cleaned) return undefined;
  return `@${cleaned}`;
}

function parseUnixOrIsoTimestamp(value: unknown): string | undefined {
  if (typeof value === "number" && Number.isFinite(value) && value > 0) {
    const ms = value < 1e12 ? value * 1_000 : value;
    const date = new Date(ms);
    return Number.isNaN(date.getTime()) ? undefined : date.toISOString();
  }
  if (typeof value === "string" && value.trim()) {
    if (/^\d{10,13}$/.test(value.trim())) {
      return parseUnixOrIsoTimestamp(Number(value.trim()));
    }
    const parsed = Date.parse(value.trim());
    return Number.isFinite(parsed) ? new Date(parsed).toISOString() : undefined;
  }
  return undefined;
}

function parseCountLike(value: unknown): number | null {
  if (typeof value === "number" && Number.isFinite(value) && value >= 0) {
    return Math.round(value);
  }
  if (typeof value === "string") {
    const cleaned = value.trim().replace(/,/g, "");
    const wanMatch = cleaned.match(/^([\d.]+)\s*万$/);
    if (wanMatch) return Math.round(Number(wanMatch[1]) * 10_000);
    const kMatch = cleaned.match(/^([\d.]+)\s*[kK]$/);
    if (kMatch) return Math.round(Number(kMatch[1]) * 1_000);
    const mMatch = cleaned.match(/^([\d.]+)\s*[mM]$/);
    if (mMatch) return Math.round(Number(mMatch[1]) * 1_000_000);
    const num = Number(cleaned);
    if (Number.isFinite(num) && num >= 0) return Math.round(num);
  }
  return null;
}

function firstHttpUrl(...candidates: unknown[]): string | undefined {
  for (const candidate of candidates) {
    if (Array.isArray(candidate)) {
      const found = firstHttpUrl(...candidate);
      if (found) return found;
    } else if (typeof candidate === "string") {
      const trimmed = candidate.trim();
      if (/^https:\/\//i.test(trimmed) && trimmed.length <= MAX_URL_LENGTH) {
        return trimmed;
      }
    }
  }
  return undefined;
}

function firstLine(text: string, maxLen: number): string | undefined {
  const line = text
    .split(/\r?\n/)
    .map((l) => l.trim())
    .find(Boolean);
  return line ? line.slice(0, maxLen) : undefined;
}

function asRecord(value: unknown): Record<string, unknown> | undefined {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
}

function nonEmptyString(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

function finiteNumber(value: unknown): number | undefined {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (typeof value === "string" && value.trim()) {
    const parsed = Number(value.trim());
    if (Number.isFinite(parsed)) return parsed;
  }
  return undefined;
}
