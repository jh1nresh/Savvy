import { createPrivateKey, sign, type KeyObject } from "node:crypto";
import * as http2 from "node:http2";

export const APNS_DEFAULT_BUNDLE_ID = "com.wanderly.app";
export const APNS_PRODUCTION_HOST = "https://api.push.apple.com";
export const APNS_SANDBOX_HOST = "https://api.sandbox.push.apple.com";

const DEVICE_TOKEN_PATTERN = /^[0-9a-f]{32,256}$/i;
const TOKEN_TTL_MS = 45 * 60 * 1_000;
const DEFAULT_APNS_TIMEOUT_MS = 10_000;
const INVALID_TOKEN_REASONS = new Set([
  "BadDeviceToken",
  "Unregistered",
  "DeviceTokenNotForTopic",
]);

export type ApnsEnvironment = "production" | "sandbox";
export type DevicePushPlatform = "ios";

export type ApnsConfig = {
  keyP8: string;
  keyId: string;
  teamId: string;
  bundleId: string;
};

export type DevicePushTokenInput = {
  deviceToken: string;
  platform: DevicePushPlatform;
  environment: ApnsEnvironment;
};

export type DevicePushTokenRecord = DevicePushTokenInput & {
  userId: string;
  updatedAt: string | null;
};

export type ApnsNotificationPayload = {
  aps: {
    alert: {
      title: string;
      body: string;
    };
    sound: string;
  };
  deepLink: string;
  jobId: string;
  placeCount: number;
  type: "share_async_job_ready";
};

export type ApnsSendRequest = {
  deviceToken: string;
  environment: ApnsEnvironment;
  payload: ApnsNotificationPayload;
};

export type ApnsTransportRequest = {
  host: string;
  path: string;
  headers: Record<string, string>;
  body: string;
  timeoutMs: number;
};

export type ApnsTransportResponse = {
  statusCode: number;
  apnsId?: string;
  body: string;
};

export type ApnsTransport = (request: ApnsTransportRequest) => Promise<ApnsTransportResponse>;

export type ApnsDeliveryResult = {
  ok: boolean;
  status: "sent" | "noop_unconfigured" | "invalid_token" | "failed";
  statusCode?: number;
  apnsId?: string;
  reason?: string;
};

export class DevicePushTokenError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
  }
}

type QueryResult = { rows: Array<Record<string, unknown>>; rowCount?: number | null };
type Queryable = { query(sql: string, values?: unknown[]): Promise<QueryResult> };

export function normalizePemNewlines(raw: string): string {
  return raw.includes("\\n") && !raw.includes("\n") ? raw.replace(/\\n/g, "\n") : raw;
}

export function readApnsConfigFromEnv(env: NodeJS.ProcessEnv = process.env): ApnsConfig | null {
  const rawKey = env.APNS_KEY_P8?.trim() ?? "";
  const keyId = env.APNS_KEY_ID?.trim() ?? "";
  const teamId = env.APNS_TEAM_ID?.trim() ?? "";
  if (!rawKey || !keyId || !teamId) return null;
  const bundleId = env.APNS_BUNDLE_ID?.trim() || APNS_DEFAULT_BUNDLE_ID;
  return {
    keyP8: normalizePemNewlines(rawKey),
    keyId,
    teamId,
    bundleId,
  };
}

export function normalizeDevicePushTokenValue(value: unknown): string {
  if (typeof value !== "string") {
    throw new DevicePushTokenError(400, "device_token must be a hex string");
  }
  if (value.length > 512 || /[\u0000-\u001f\u007f]/.test(value)) {
    throw new DevicePushTokenError(400, "Invalid device_token format");
  }
  const normalized = value.trim().replace(/[\s<>-]/g, "").toLowerCase();
  if (!DEVICE_TOKEN_PATTERN.test(normalized) || normalized.length % 2 !== 0) {
    throw new DevicePushTokenError(400, "Invalid device_token format");
  }
  return normalized;
}

export function normalizeDevicePushTokenInput(body: Record<string, unknown>): DevicePushTokenInput {
  const allowedKeys = new Set(["device_token", "deviceToken", "platform", "environment"]);
  for (const key of Object.keys(body)) {
    if (!allowedKeys.has(key)) {
      throw new DevicePushTokenError(400, `Unsupported field: ${key}`);
    }
  }
  if (
    body.device_token !== undefined
    && body.deviceToken !== undefined
    && body.device_token !== body.deviceToken
  ) {
    throw new DevicePushTokenError(400, "Conflicting device_token fields");
  }
  const rawToken = body.device_token ?? body.deviceToken;
  const deviceToken = normalizeDevicePushTokenValue(rawToken);

  const rawPlatform = body.platform;
  let platform: DevicePushPlatform = "ios";
  if (rawPlatform !== undefined && rawPlatform !== null) {
    if (rawPlatform !== "ios") {
      throw new DevicePushTokenError(400, "platform must be 'ios'");
    }
    platform = rawPlatform;
  }

  const rawEnv = body.environment;
  let environment: ApnsEnvironment = "production";
  if (rawEnv !== undefined && rawEnv !== null) {
    if (rawEnv !== "production" && rawEnv !== "sandbox") {
      throw new DevicePushTokenError(400, "environment must be 'production' or 'sandbox'");
    }
    environment = rawEnv;
  }

  return { deviceToken, platform, environment };
}

export function shareJobReviewDeepLink(jobId: string): string {
  return `savvy://review-job/${jobId}`;
}

export function buildShareJobReadyNotification(input: {
  jobId: string;
  placeCount: number;
}): ApnsNotificationPayload {
  const safeCount = Math.max(0, Math.floor(Number.isFinite(input.placeCount) ? input.placeCount : 0));
  const body = safeCount > 0
    ? `這篇 ${safeCount} 家店已解析完成，點此確認釘上地圖`
    : "這篇貼文已解析完成，點此檢視並確認地點";
  return {
    aps: {
      alert: {
        title: "Savvy",
        body,
      },
      sound: "default",
    },
    deepLink: shareJobReviewDeepLink(input.jobId),
    jobId: input.jobId,
    placeCount: safeCount,
    type: "share_async_job_ready",
  };
}

function base64UrlJson(value: Record<string, unknown>): string {
  return Buffer.from(JSON.stringify(value), "utf8").toString("base64url");
}

export function signApnsJwt(
  config: Pick<ApnsConfig, "keyP8" | "keyId" | "teamId">,
  nowSeconds = Math.floor(Date.now() / 1_000),
  privateKey?: KeyObject,
): string {
  const header = base64UrlJson({ alg: "ES256", kid: config.keyId });
  const claims = base64UrlJson({ iss: config.teamId, iat: nowSeconds });
  const signingInput = `${header}.${claims}`;
  const keyObject = privateKey ?? createPrivateKey(normalizePemNewlines(config.keyP8));
  const signature = sign("sha256", Buffer.from(signingInput, "utf8"), {
    key: keyObject,
    dsaEncoding: "ieee-p1363",
  });
  return `${signingInput}.${signature.toString("base64url")}`;
}

export function defaultApnsHttp2Transport(request: ApnsTransportRequest): Promise<ApnsTransportResponse> {
  return new Promise((resolve, reject) => {
    const client = http2.connect(request.host);
    let settled = false;
    const finish = (fn: () => void) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      client.close();
      fn();
    };

    const timer = setTimeout(() => {
      finish(() => {
        client.destroy();
        reject(new Error("APNs HTTP/2 request timed out"));
      });
    }, request.timeoutMs);

    client.on("error", (error) => {
      finish(() => reject(error));
    });

    const stream = client.request({
      ":method": "POST",
      ":path": request.path,
      ...request.headers,
    });

    let statusCode = 0;
    let apnsId: string | undefined;
    const chunks: Buffer[] = [];
    let totalBytes = 0;

    stream.on("response", (headers) => {
      const statusHeader = headers[":status"];
      statusCode = typeof statusHeader === "number" ? statusHeader : Number(statusHeader ?? 0);
      const idHeader = headers["apns-id"];
      if (typeof idHeader === "string" && idHeader) apnsId = idHeader;
    });

    stream.on("data", (chunk: Buffer) => {
      totalBytes += chunk.length;
      if (totalBytes <= 16_384) chunks.push(chunk);
    });

    stream.on("error", (error) => {
      finish(() => reject(error));
    });

    stream.on("end", () => {
      finish(() => resolve({
        statusCode,
        ...(apnsId ? { apnsId } : {}),
        body: Buffer.concat(chunks).toString("utf8"),
      }));
    });

    stream.end(request.body, "utf8");
  });
}

function parseApnsErrorReason(body: string): string | undefined {
  if (!body.trim()) return undefined;
  try {
    const parsed = JSON.parse(body) as { reason?: unknown };
    return typeof parsed.reason === "string" && parsed.reason ? parsed.reason : undefined;
  } catch {
    return undefined;
  }
}

function defaultStructuredLogger(event: Record<string, unknown>): void {
  console.info(JSON.stringify(event));
}

export class ApnsNotifier {
  private readonly config: ApnsConfig | null;
  private readonly transport: ApnsTransport;
  private readonly logger: (event: Record<string, unknown>) => void;
  private readonly now: () => number;
  private readonly timeoutMs: number;
  private cachedKey?: KeyObject;
  private cachedJwt?: { token: string; issuedAtMs: number };

  constructor(options: {
    config?: ApnsConfig | null;
    transport?: ApnsTransport;
    logger?: (event: Record<string, unknown>) => void;
    now?: () => number;
    timeoutMs?: number;
  } = {}) {
    this.config = options.config !== undefined ? options.config : readApnsConfigFromEnv();
    this.transport = options.transport ?? defaultApnsHttp2Transport;
    this.logger = options.logger ?? defaultStructuredLogger;
    this.now = options.now ?? (() => Date.now());
    this.timeoutMs = options.timeoutMs ?? DEFAULT_APNS_TIMEOUT_MS;
  }

  get configured(): boolean {
    return this.config !== null;
  }

  private bearerJwt(): string {
    if (!this.config) throw new Error("APNs is not configured");
    const nowMs = this.now();
    if (this.cachedJwt && nowMs - this.cachedJwt.issuedAtMs < TOKEN_TTL_MS) {
      return this.cachedJwt.token;
    }
    this.cachedKey ??= createPrivateKey(normalizePemNewlines(this.config.keyP8));
    const token = signApnsJwt(this.config, Math.floor(nowMs / 1_000), this.cachedKey);
    this.cachedJwt = { token, issuedAtMs: nowMs };
    return token;
  }

  async send(request: ApnsSendRequest): Promise<ApnsDeliveryResult> {
    const tokenPrefix = request.deviceToken.slice(0, 8);
    if (!this.config) {
      this.logger({
        event: "apns_noop_unconfigured",
        jobId: request.payload.jobId,
        environment: request.environment,
        placeCount: request.payload.placeCount,
        tokenPrefix,
      });
      return { ok: true, status: "noop_unconfigured" };
    }

    let jwt: string;
    try {
      jwt = this.bearerJwt();
    } catch (error) {
      const reason = error instanceof Error ? error.message : "jwt_sign_failed";
      this.logger({
        event: "apns_jwt_error",
        jobId: request.payload.jobId,
        environment: request.environment,
        reason,
      });
      return { ok: false, status: "failed", reason: "jwt_sign_failed" };
    }

    const host = request.environment === "sandbox" ? APNS_SANDBOX_HOST : APNS_PRODUCTION_HOST;
    const path = `/3/device/${encodeURIComponent(request.deviceToken)}`;
    const body = JSON.stringify(request.payload);

    try {
      const response = await this.transport({
        host,
        path,
        headers: {
          authorization: `bearer ${jwt}`,
          "apns-topic": this.config.bundleId,
          "apns-push-type": "alert",
          "apns-priority": "10",
          "content-type": "application/json",
        },
        body,
        timeoutMs: this.timeoutMs,
      });
      if (response.statusCode === 200) {
        this.logger({
          event: "apns_sent",
          jobId: request.payload.jobId,
          environment: request.environment,
          tokenPrefix,
          ...(response.apnsId ? { apnsId: response.apnsId } : {}),
        });
        return {
          ok: true,
          status: "sent",
          statusCode: response.statusCode,
          ...(response.apnsId ? { apnsId: response.apnsId } : {}),
        };
      }

      const reason = parseApnsErrorReason(response.body);
      const isInvalidToken = response.statusCode === 410 || (reason !== undefined && INVALID_TOKEN_REASONS.has(reason));
      this.logger({
        event: isInvalidToken ? "apns_invalid_token" : "apns_delivery_failed",
        jobId: request.payload.jobId,
        environment: request.environment,
        tokenPrefix,
        statusCode: response.statusCode,
        ...(reason ? { reason } : {}),
      });
      return {
        ok: false,
        status: isInvalidToken ? "invalid_token" : "failed",
        statusCode: response.statusCode,
        ...(response.apnsId ? { apnsId: response.apnsId } : {}),
        ...(reason ? { reason } : {}),
      };
    } catch (error) {
      const reason = error instanceof Error ? error.message : "transport_error";
      this.logger({
        event: "apns_transport_error",
        jobId: request.payload.jobId,
        environment: request.environment,
        tokenPrefix,
        reason,
      });
      return { ok: false, status: "failed", reason };
    }
  }
}

export class DevicePushTokenStore {
  constructor(private readonly db: Queryable) {}

  async upsert(userId: string, input: DevicePushTokenInput): Promise<DevicePushTokenRecord> {
    if (!userId.trim()) throw new DevicePushTokenError(401, "Authenticated user id is required");
    const { rows } = await this.db.query(
      `/* push-tokens:upsert */
       insert into device_push_tokens (user_id, device_token, platform, environment, updated_at)
       values ($1, $2, $3, $4, now())
       on conflict (user_id, device_token) do update set
         platform = excluded.platform,
         environment = excluded.environment,
         updated_at = now()
       returning user_id, device_token, platform, environment, updated_at`,
      [userId, input.deviceToken, input.platform, input.environment],
    );
    return deviceTokenRecordFromRow(rows[0]);
  }

  async remove(userId: string, deviceToken: string): Promise<boolean> {
    if (!userId.trim()) throw new DevicePushTokenError(401, "Authenticated user id is required");
    const normalized = normalizeDevicePushTokenValue(deviceToken);
    const result = await this.db.query(
      `/* push-tokens:delete */
       delete from device_push_tokens
       where user_id = $1 and device_token = $2
       returning device_token`,
      [userId, normalized],
    );
    return (result.rowCount ?? result.rows.length) > 0;
  }

  async listForUser(userId: string): Promise<DevicePushTokenRecord[]> {
    if (!userId.trim()) return [];
    const { rows } = await this.db.query(
      `/* push-tokens:list */
       select user_id, device_token, platform, environment, updated_at
       from device_push_tokens
       where user_id = $1
       order by updated_at desc
       limit 20`,
      [userId],
    );
    return rows.map(deviceTokenRecordFromRow);
  }
}

function deviceTokenRecordFromRow(row: Record<string, unknown> | undefined): DevicePushTokenRecord {
  if (!row || typeof row.user_id !== "string" || typeof row.device_token !== "string") {
    throw new Error("Invalid device_push_tokens row");
  }
  const platform: DevicePushPlatform = "ios";
  const environment: ApnsEnvironment = row.environment === "sandbox" ? "sandbox" : "production";
  const updatedAt = row.updated_at instanceof Date
    ? row.updated_at.toISOString().replace(/\.\d{3}Z$/, "Z")
    : typeof row.updated_at === "string"
      ? new Date(row.updated_at).toISOString().replace(/\.\d{3}Z$/, "Z")
      : null;
  return {
    userId: row.user_id,
    deviceToken: row.device_token,
    platform,
    environment,
    updatedAt,
  };
}
