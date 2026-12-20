#!/usr/bin/env node
/**
 * Deterministic cross-boundary iOS <-> Backend contract & static invariant gate.
 *
 * Zero external dependencies. Runs in <100ms on macOS and Linux CI.
 *
 * Checks:
 *  1. ShareQuickFacts & ShareSuggestedAction exact wire parity (TS <-> Swift) [HARD]
 *  2. places persistence schema parity (backend placeFields subset of iOS PlaceRow,
 *     memory_meta JSONB & PlaceMemoryMeta canonical fields)                   [HARD]
 *  3. Share Extension social URL domain allowlist parity (TS <-> Swift)       [RATCHET / --fail-on-drift]
 *  4. SourceSearchCandidate <-> ShareAnalysisCandidate wire parity &
 *     saveSocialSelection dishes handoff                                      [RATCHET / --fail-on-drift]
 *  5. AGENTS.md / DESIGN.md static guards:
 *     - No UIPasteboard.general string/url reads inside lifecycle hooks       [HARD]
 *     - No silent auto-confirm / direct /places write in Share Extension      [HARD]
 *     - No hardcoded API secret prefixes in shipping Swift or backend src     [HARD]
 *     - Bounded Google Places enrichment cooldown & enrichedAt persistence    [HARD]
 */

import { readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
export const DEFAULT_REPO_ROOT = resolve(__dirname, "../..");

/**
 * Known cross-boundary drift remaining after P0-1 integration.
 * (Social domain parity and saveSocialSelection dishes handoff were fixed in P0-1
 * and are now hard-enforced at 0 drift.)
 *
 * Ratchet semantics:
 * - Any NEW drift not listed here ALWAYS fails (exit 1).
 * - Shrinking/fixing listed drift ALWAYS passes.
 * - Running with `--fail-on-drift` (or `--strict`) fails on ALL drift,
 *   including entries still present from this baseline.
 */
export const KNOWN_DRIFT = Object.freeze({
  socialDomainsIosOnly: Object.freeze([]),
  socialDomainsBackendOnly: Object.freeze([]),
  candidateFieldsBackendOnly: Object.freeze([
    "googlePlaceId",
    "mapUrl",
    "placeProvider",
    "semanticSource",
  ]),
  candidateFieldsIosOnly: Object.freeze([
    "coordinateSystem",
    "locationProvider",
    "providerMapUrl",
  ]),
  shareExtensionHardcodedEmptyDishes: false,
});

export const REQUIRED_MEMORY_META_FIELDS = Object.freeze([
  "v",
  "evidence",
  "highlights",
  "recommended",
  "vibe",
  "access",
]);

const SWIFT_SHIPPING_DIRS = [
  "SAV-E",
  "SAV-EShareExtension",
  "SAV-EClip",
  "SAV-EShared",
  "Prototypes/DatePlanDemo/Main",
];

const SWIFT_EXCLUDED_SEGMENTS = new Set([
  ".build",
  "DerivedData",
  "DebugBridge",
  "DebugBridgeGenerated",
  "Testing",
]);

const SECRET_LITERAL_PATTERNS = [
  { label: "PostHog project key (phc_)", re: /["'`]phc_[A-Za-z0-9]{16,}["'`]/g },
  { label: "Google API key (AIza)", re: /["'`]AIza[0-9A-Za-z_-]{20,}["'`]/g },
  { label: "GitHub PAT (ghp_)", re: /["'`]ghp_[0-9A-Za-z]{20,}["'`]/g },
  { label: "OpenAI / Anthropic key (sk-proj-/sk-ant-)", re: /["'`]sk-(?:proj|ant)-[0-9A-Za-z_-]{16,}["'`]/g },
  { label: "Slack bot token (xoxb-)", re: /["'`]xoxb-[0-9A-Za-z-]{15,}["'`]/g },
];

// ---------------------------------------------------------------------------
// Lexers / Comment & Block Strippers (preserve line counts for diagnostics)
// ---------------------------------------------------------------------------

/**
 * Strip Swift line (`//`) and nested block (`slash-star ... star-slash`) comments while
 * preserving string literals (including `"""..."""` multiline strings) and newlines.
 */
export function stripSwiftComments(text) {
  const parts = [];
  let chunkStart = 0;
  let i = 0;
  const n = text.length;
  let inString = false;
  let inMultilineString = false;
  let escaped = false;
  let blockDepth = 0;

  while (i < n) {
    const ch = text[i];
    const next = i + 1 < n ? text[i + 1] : "";

    if (blockDepth > 0) {
      if (ch === "/" && next === "*") {
        blockDepth += 1;
        i += 2;
      } else if (ch === "*" && next === "/") {
        blockDepth -= 1;
        i += 2;
        if (blockDepth === 0) chunkStart = i;
      } else {
        if (ch === "\n") parts.push("\n");
        i += 1;
      }
    } else if (inMultilineString) {
      if (escaped) {
        escaped = false;
        i += 1;
      } else if (ch === "\\") {
        escaped = true;
        i += 1;
      } else if (ch === '"' && next === '"' && text[i + 2] === '"') {
        inMultilineString = false;
        i += 3;
      } else {
        i += 1;
      }
    } else if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === "\\") {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      i += 1;
    } else {
      if (ch === '"' && next === '"' && text[i + 2] === '"') {
        inMultilineString = true;
        i += 3;
      } else if (ch === '"') {
        inString = true;
        i += 1;
      } else if (ch === "/" && next === "/") {
        if (i > chunkStart) parts.push(text.slice(chunkStart, i));
        i += 2;
        while (i < n && text[i] !== "\n") i += 1;
        chunkStart = i;
      } else if (ch === "/" && next === "*") {
        if (i > chunkStart) parts.push(text.slice(chunkStart, i));
        blockDepth = 1;
        i += 2;
      } else {
        i += 1;
      }
    }
  }
  if (blockDepth === 0 && chunkStart < n) {
    parts.push(text.slice(chunkStart));
  }
  return parts.join("");
}

/**
 * Remove `#Preview ... { ... }` blocks while preserving newlines.
 */
export function stripSwiftPreviewBlocks(text) {
  let out = "";
  let i = 0;
  const n = text.length;
  const previewRe = /^[ \t]*#Preview\b/gm;

  while (i < n) {
    previewRe.lastIndex = i;
    const match = previewRe.exec(text);
    if (!match) {
      out += text.slice(i);
      break;
    }
    out += text.slice(i, match.index);
    const braceStart = text.indexOf("{", match.index + match[0].length);
    if (braceStart === -1) {
      out += text.slice(match.index);
      break;
    }
    const braceEnd = findMatchingBrace(text, braceStart);
    if (braceEnd === -1) {
      out += text.slice(match.index);
      break;
    }
    // Preserve newline count so line numbers remain exact.
    const removed = text.slice(match.index, braceEnd + 1);
    out += removed.replace(/[^\n]/g, "");
    i = braceEnd + 1;
  }
  return out;
}

export function shippingSwiftCode(text) {
  return stripSwiftPreviewBlocks(stripSwiftComments(text));
}

export function stripTsComments(text) {
  const parts = [];
  let chunkStart = 0;
  let i = 0;
  const n = text.length;
  let quote = "";
  let escaped = false;
  let inBlock = false;

  while (i < n) {
    const ch = text[i];
    const next = i + 1 < n ? text[i + 1] : "";

    if (inBlock) {
      if (ch === "*" && next === "/") {
        inBlock = false;
        i += 2;
        chunkStart = i;
      } else {
        if (ch === "\n") parts.push("\n");
        i += 1;
      }
    } else if (quote) {
      if (escaped) {
        escaped = false;
      } else if (ch === "\\") {
        escaped = true;
      } else if (ch === quote) {
        quote = "";
      }
      i += 1;
    } else {
      if (ch === '"' || ch === "'" || ch === "`") {
        quote = ch;
        i += 1;
      } else if (ch === "/" && next === "/") {
        if (i > chunkStart) parts.push(text.slice(chunkStart, i));
        i += 2;
        while (i < n && text[i] !== "\n") i += 1;
        chunkStart = i;
      } else if (ch === "/" && next === "*") {
        if (i > chunkStart) parts.push(text.slice(chunkStart, i));
        inBlock = true;
        i += 2;
      } else {
        i += 1;
      }
    }
  }
  if (!inBlock && chunkStart < n) {
    parts.push(text.slice(chunkStart));
  }
  return parts.join("");
}

/**
 * Given index of `{` in comment-stripped code, return index of matching `}`.
 */
export function findMatchingBrace(text, openIndex) {
  let depth = 0;
  let inString = false;
  let escaped = false;
  for (let i = openIndex; i < text.length; i += 1) {
    const ch = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === "\\") {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      continue;
    }
    if (ch === '"') {
      inString = true;
    } else if (ch === "{") {
      depth += 1;
    } else if (ch === "}") {
      depth -= 1;
      if (depth === 0) return i;
    }
  }
  return -1;
}

function lineNumberAt(text, index) {
  let line = 1;
  for (let i = 0; i < index && i < text.length; i += 1) {
    if (text[i] === "\n") line += 1;
  }
  return line;
}

// ---------------------------------------------------------------------------
// Parsers (TS & Swift)
// ---------------------------------------------------------------------------

/**
 * Extract top-level field names from a TypeScript `export type Name = { ... };`
 * or `type Name = { ... };`. Ignores nested object literal properties.
 */
export function extractTsObjectTypeFields(tsSource, typeName) {
  const clean = stripTsComments(tsSource);
  const declRe = new RegExp(`\\b(?:export\\s+)?(?:type\\s+${typeName}\\s*=\\s*|interface\\s+${typeName}\\s*)\\{`);
  const match = declRe.exec(clean);
  if (!match) return null;
  const openIdx = match.index + match[0].length - 1;
  const closeIdx = findMatchingBrace(clean, openIdx);
  if (closeIdx === -1) return null;

  const body = clean.slice(openIdx + 1, closeIdx);
  const fields = [];
  let depth = 0;
  for (const rawLine of body.split("\n")) {
    const trimmed = rawLine.trim();
    if (depth === 0) {
      const propMatch = /^([A-Za-z_][A-Za-z0-9_]*)\??\s*:/.exec(trimmed);
      if (propMatch) fields.push(propMatch[1]);
    }
    for (const ch of rawLine) {
      if (ch === "{" || ch === "(" || ch === "[") depth += 1;
      else if (ch === "}" || ch === ")" || ch === "]") depth = Math.max(0, depth - 1);
    }
  }
  return fields;
}

/**
 * Extract string union members from `export type Name = "a" | "b";`.
 */
export function extractTsStringUnion(tsSource, typeName) {
  const clean = stripTsComments(tsSource);
  const declRe = new RegExp(`\\b(?:export\\s+)?type\\s+${typeName}\\s*=([\\s\\S]*?);`);
  const match = declRe.exec(clean);
  if (!match) return null;
  const values = [];
  const strRe = /"([^"]+)"|'([^']+)'/g;
  let m;
  while ((m = strRe.exec(match[1])) !== null) {
    values.push(m[1] ?? m[2]);
  }
  return values;
}

/**
 * Extract string literals from a TS array or Set declaration like
 * `const name = [...]` or `const name = new Set([...])`.
 */
export function extractTsStringArray(tsSource, varName) {
  const clean = stripTsComments(tsSource);
  const declRe = new RegExp(`\\b(?:export\\s+)?const\\s+${varName}\\b[^=]*=\\s*(?:new\\s+Set\\s*\\()?\\s*\\[([\\s\\S]*?)\\]`);
  const match = declRe.exec(clean);
  if (!match) return null;
  const values = [];
  const strRe = /"([^"]+)"|'([^']+)'/g;
  let m;
  while ((m = strRe.exec(match[1])) !== null) {
    values.push(m[1] ?? m[2]);
  }
  return values;
}

/**
 * Extract stored properties from a Swift `struct Name ... { ... }`.
 * Ignores `static`, computed properties (`var x: T { ... }`), nested types, and funcs.
 */
export function extractSwiftStructStoredFields(swiftSource, structName) {
  const clean = stripSwiftComments(swiftSource);
  const declRe = new RegExp(`\\bstruct\\s+${structName}\\b[^{]*\\{`);
  const match = declRe.exec(clean);
  if (!match) return null;
  const openIdx = match.index + match[0].length - 1;
  const closeIdx = findMatchingBrace(clean, openIdx);
  if (closeIdx === -1) return null;

  const body = clean.slice(openIdx + 1, closeIdx);
  const fields = [];
  let depth = 0;
  for (const rawLine of body.split("\n")) {
    const trimmed = rawLine.trim();
    if (depth === 0) {
      const propMatch = /^(?:(?:public|internal|private|fileprivate|nonisolated)\s+)*(?:var|let)\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.+)$/.exec(trimmed);
      if (propMatch && !/^\s*(?:static|class)\b/.test(trimmed)) {
        const rhs = propMatch[2];
        // Computed properties have `{` without an initializing `=` before `{`.
        const eqIdx = rhs.indexOf("=");
        const braceIdx = rhs.indexOf("{");
        const isComputed = braceIdx !== -1 && (eqIdx === -1 || braceIdx < eqIdx);
        if (!isComputed) {
          fields.push(propMatch[1]);
        }
      }
    }
    for (const ch of rawLine) {
      if (ch === "{") depth += 1;
      else if (ch === "}") depth = Math.max(0, depth - 1);
    }
  }
  return fields;
}

/**
 * Extract raw string case values from a Swift `enum Name: String ... { case foo = "bar" }`.
 */
export function extractSwiftStringEnumRawValues(swiftSource, enumName) {
  const clean = stripSwiftComments(swiftSource);
  const declRe = new RegExp(`\\benum\\s+${enumName}\\s*:\\s*String\\b[^{]*\\{`);
  const match = declRe.exec(clean);
  if (!match) return null;
  const openIdx = match.index + match[0].length - 1;
  const closeIdx = findMatchingBrace(clean, openIdx);
  if (closeIdx === -1) return null;

  const body = clean.slice(openIdx + 1, closeIdx);
  const values = [];
  const caseRe = /^\s*case\s+[A-Za-z_][A-Za-z0-9_]*\s*=\s*"([^"]+)"/gm;
  let m;
  while ((m = caseRe.exec(body)) !== null) {
    values.push(m[1]);
  }
  return values;
}

/**
 * Extract domain array inside Swift `func isSocialURL(_ url: URL) -> Bool { ... }`.
 */
export function extractSwiftSocialDomains(swiftSource) {
  const clean = stripSwiftComments(swiftSource);
  const fnRe = /\bfunc\s+isSocialURL\s*\([^)]*\)\s*->\s*Bool\s*\{/;
  const match = fnRe.exec(clean);
  if (!match) return null;
  const openIdx = match.index + match[0].length - 1;
  const closeIdx = findMatchingBrace(clean, openIdx);
  if (closeIdx === -1) return null;

  const body = clean.slice(openIdx + 1, closeIdx);
  const arrMatch = /\bdomains\s*=\s*\[([\s\S]*?)\]/.exec(body);
  if (!arrMatch) return null;
  const values = [];
  const strRe = /"([^"]+)"/g;
  let m;
  while ((m = strRe.exec(arrMatch[1])) !== null) {
    values.push(m[1].trim().toLowerCase());
  }
  return values;
}

// ---------------------------------------------------------------------------
// Check 1: ShareQuickFacts & ShareSuggestedAction Exact Wire Parity (HARD)
// ---------------------------------------------------------------------------

export function checkShareQuickFactsParity({ tsSource, swiftSource }) {
  const errors = [];
  const tsQuickFacts = extractTsObjectTypeFields(tsSource, "ShareQuickFacts");
  const swiftQuickFacts = extractSwiftStructStoredFields(swiftSource, "ShareQuickFacts");
  if (!tsQuickFacts) errors.push("Could not parse TS type `ShareQuickFacts`");
  if (!swiftQuickFacts) errors.push("Could not parse Swift struct `ShareQuickFacts`");

  if (tsQuickFacts && swiftQuickFacts) {
    const tsSet = new Set(tsQuickFacts);
    const swSet = new Set(swiftQuickFacts);
    const tsOnly = [...tsSet].filter((k) => !swSet.has(k)).sort();
    const swOnly = [...swSet].filter((k) => !tsSet.has(k)).sort();
    if (tsOnly.length > 0) {
      errors.push(`ShareQuickFacts fields in backend TS missing from iOS Swift: ${tsOnly.join(", ")}`);
    }
    if (swOnly.length > 0) {
      errors.push(`ShareQuickFacts fields in iOS Swift missing from backend TS: ${swOnly.join(", ")}`);
    }
  }

  const tsActions = extractTsStringUnion(tsSource, "ShareSuggestedAction");
  const swiftActions = extractSwiftStringEnumRawValues(swiftSource, "ShareSuggestedAction");
  if (!tsActions) errors.push("Could not parse TS union `ShareSuggestedAction`");
  if (!swiftActions) errors.push("Could not parse Swift enum `ShareSuggestedAction`");

  if (tsActions && swiftActions) {
    const tsSet = new Set(tsActions);
    const swSet = new Set(swiftActions);
    const tsOnly = [...tsSet].filter((k) => !swSet.has(k)).sort();
    const swOnly = [...swSet].filter((k) => !tsSet.has(k)).sort();
    if (tsOnly.length > 0) {
      errors.push(`ShareSuggestedAction values in backend TS missing from iOS Swift: ${tsOnly.join(", ")}`);
    }
    if (swOnly.length > 0) {
      errors.push(`ShareSuggestedAction values in iOS Swift missing from backend TS: ${swOnly.join(", ")}`);
    }
  }

  return {
    id: "share_quick_facts_parity",
    errors,
    warnings: [],
    summary: {
      tsQuickFactsCount: tsQuickFacts?.length ?? 0,
      swiftQuickFactsCount: swiftQuickFacts?.length ?? 0,
      tsActionsCount: tsActions?.length ?? 0,
      swiftActionsCount: swiftActions?.length ?? 0,
    },
  };
}

// ---------------------------------------------------------------------------
// Check 2: places Persistence & memory_meta Schema Parity (HARD)
// ---------------------------------------------------------------------------

export function checkPlacePersistenceSchemaParity({ serverTs, supabaseSwift, placeSwift }) {
  const errors = [];
  const placeFields = extractTsStringArray(serverTs, "placeFields");
  const jsonbFields = extractTsStringArray(serverTs, "jsonbFields");
  const placeRowFields = extractSwiftStructStoredFields(supabaseSwift, "PlaceRow");
  const memoryMetaFields = extractSwiftStructStoredFields(placeSwift, "PlaceMemoryMeta");

  if (!placeFields || placeFields.length === 0) {
    errors.push("Could not parse `placeFields` from backend/src/server.ts");
  }
  if (!jsonbFields || jsonbFields.length === 0) {
    errors.push("Could not parse `jsonbFields` from backend/src/server.ts");
  }
  if (!placeRowFields || placeRowFields.length === 0) {
    errors.push("Could not parse `struct PlaceRow` from SAV-E/Services/SupabaseService.swift");
  }
  if (!memoryMetaFields || memoryMetaFields.length === 0) {
    errors.push("Could not parse `struct PlaceMemoryMeta` from SAV-E/Models/Place.swift");
  }

  if (placeFields && placeRowFields) {
    const rowSet = new Set(placeRowFields);
    const missingInIos = placeFields.filter((col) => !rowSet.has(col)).sort();
    if (missingInIos.length > 0) {
      errors.push(
        `Backend placeFields missing from iOS SupabaseService.PlaceRow (silently dropped on decode): ${missingInIos.join(", ")}`,
      );
    }
    if (!placeFields.includes("memory_meta")) {
      errors.push("Backend placeFields missing `memory_meta`");
    }
    if (!rowSet.has("memory_meta")) {
      errors.push("iOS PlaceRow missing `memory_meta`");
    }
  }

  if (jsonbFields && !jsonbFields.includes("memory_meta")) {
    errors.push("Backend jsonbFields missing `memory_meta` (would corrupt JSONB writes)");
  }

  if (memoryMetaFields) {
    const metaSet = new Set(memoryMetaFields);
    const missingMeta = REQUIRED_MEMORY_META_FIELDS.filter((f) => !metaSet.has(f));
    if (missingMeta.length > 0) {
      errors.push(
        `iOS PlaceMemoryMeta missing canonical field(s): ${missingMeta.join(", ")}`,
      );
    }
  }

  return {
    id: "place_persistence_schema_parity",
    errors,
    warnings: [],
    summary: {
      backendPlaceFieldsCount: placeFields?.length ?? 0,
      iosPlaceRowFieldsCount: placeRowFields?.length ?? 0,
      iosMemoryMetaFieldsCount: memoryMetaFields?.length ?? 0,
    },
  };
}

// ---------------------------------------------------------------------------
// Check 3: Social Domain Parity (RATCHET + --fail-on-drift)
// ---------------------------------------------------------------------------

export function checkSocialDomainParity({
  backendSessionsTs,
  shareViewControllerSwift,
  failOnDrift = false,
  knownIosOnly = KNOWN_DRIFT.socialDomainsIosOnly,
  knownBackendOnly = KNOWN_DRIFT.socialDomainsBackendOnly,
}) {
  const errors = [];
  const warnings = [];

  const backendRaw =
    extractTsStringArray(backendSessionsTs, "shareExtensionSocialDomains") ??
    extractTsStringArray(backendSessionsTs, "socialDomains");
  const iosRaw = extractSwiftSocialDomains(shareViewControllerSwift);

  if (!backendRaw || backendRaw.length === 0) {
    errors.push("Could not parse `shareExtensionSocialDomains` / `socialDomains` from backend/src/shareExtensionSessions.ts");
  }
  if (!iosRaw || iosRaw.length === 0) {
    errors.push("Could not parse `isSocialURL` domains from SAV-EShareExtension/ShareViewController.swift");
  }

  let iosOnly = [];
  let backendOnly = [];

  if (backendRaw && iosRaw) {
    const backendSet = new Set(backendRaw.map((d) => d.trim().toLowerCase()));
    const iosSet = new Set(iosRaw.map((d) => d.trim().toLowerCase()));
    const knownIosSet = new Set(knownIosOnly);
    const knownBackendSet = new Set(knownBackendOnly);

    iosOnly = [...iosSet].filter((d) => !backendSet.has(d)).sort();
    backendOnly = [...backendSet].filter((d) => !iosSet.has(d)).sort();

    const newIosOnly = iosOnly.filter((d) => !knownIosSet.has(d));
    const newBackendOnly = backendOnly.filter((d) => !knownBackendSet.has(d));

    if (newIosOnly.length > 0) {
      errors.push(
        `NEW unbudgeted social domain drift (iOS ShareViewController.isSocialURL sends to backend -> HTTP 400): ${newIosOnly.join(", ")}`,
      );
    }
    if (newBackendOnly.length > 0) {
      errors.push(
        `NEW unbudgeted social domain drift (backend socialDomains accepted, but iOS ShareViewController.isSocialURL skips): ${newBackendOnly.join(", ")}`,
      );
    }

    const trackedIosOnly = iosOnly.filter((d) => knownIosSet.has(d));
    const trackedBackendOnly = backendOnly.filter((d) => knownBackendSet.has(d));

    if (trackedIosOnly.length > 0 || trackedBackendOnly.length > 0) {
      const msg =
        `Known social domain drift (${trackedIosOnly.length} iOS-only: [${trackedIosOnly.join(", ")}]; ` +
        `${trackedBackendOnly.length} backend-only: [${trackedBackendOnly.join(", ")}])`;
      if (failOnDrift) {
        errors.push(`[strict] ${msg}`);
      } else {
        warnings.push(msg);
      }
    }
  }

  return {
    id: "share_extension_social_domain_parity",
    errors,
    warnings,
    summary: {
      iosCount: iosRaw?.length ?? 0,
      backendCount: backendRaw?.length ?? 0,
      iosOnly,
      backendOnly,
    },
  };
}

// ---------------------------------------------------------------------------
// Check 4: ShareAnalysisCandidate Wire Parity & Dishes Handoff (RATCHET)
// ---------------------------------------------------------------------------

export function checkShareCandidateContractParity({
  sourceSearchWorkerTs,
  shareAnalysisClientSwift,
  shareViewControllerSwift,
  failOnDrift = false,
  knownBackendOnly = KNOWN_DRIFT.candidateFieldsBackendOnly,
  knownIosOnly = KNOWN_DRIFT.candidateFieldsIosOnly,
  allowKnownEmptyDishes = KNOWN_DRIFT.shareExtensionHardcodedEmptyDishes,
}) {
  const errors = [];
  const warnings = [];

  const tsFields = extractTsObjectTypeFields(sourceSearchWorkerTs, "SourceSearchCandidate");
  const swiftFields = extractSwiftStructStoredFields(shareAnalysisClientSwift, "ShareAnalysisCandidate");

  if (!tsFields || tsFields.length === 0) {
    errors.push("Could not parse TS type `SourceSearchCandidate` from backend/src/sourceSearchWorker.ts");
  }
  if (!swiftFields || swiftFields.length === 0) {
    errors.push("Could not parse Swift struct `ShareAnalysisCandidate` from SAV-EShared/ShareAnalysisClient.swift");
  }

  let backendOnly = [];
  let iosOnly = [];

  if (tsFields && swiftFields) {
    const tsSet = new Set(tsFields);
    const swSet = new Set(swiftFields);
    const knownBeSet = new Set(knownBackendOnly);
    const knownIosSet = new Set(knownIosOnly);

    backendOnly = [...tsSet].filter((k) => !swSet.has(k)).sort();
    iosOnly = [...swSet].filter((k) => !tsSet.has(k)).sort();

    const newBeOnly = backendOnly.filter((k) => !knownBeSet.has(k));
    const newIosOnly = iosOnly.filter((k) => !knownIosSet.has(k));

    if (newBeOnly.length > 0) {
      errors.push(
        `NEW unbudgeted SourceSearchCandidate field(s) emitted by backend but not decoded by iOS ShareAnalysisCandidate: ${newBeOnly.join(", ")}`,
      );
    }
    if (newIosOnly.length > 0) {
      errors.push(
        `NEW unbudgeted ShareAnalysisCandidate field(s) expected by iOS but not declared on backend SourceSearchCandidate: ${newIosOnly.join(", ")}`,
      );
    }

    const trackedBe = backendOnly.filter((k) => knownBeSet.has(k));
    const trackedIos = iosOnly.filter((k) => knownIosSet.has(k));
    if (trackedBe.length > 0 || trackedIos.length > 0) {
      const msg =
        `Known ShareAnalysisCandidate wire drift (backend-only: [${trackedBe.join(", ")}]; ` +
        `iOS-only: [${trackedIos.join(", ")}])`;
      if (failOnDrift) {
        errors.push(`[strict] ${msg}`);
      } else {
        warnings.push(msg);
      }
    }
  }

  // Check saveSocialSelection() for hardcoded `dishes: []` inside PendingSharedPlace(...)
  if (typeof shareViewControllerSwift === "string") {
    const clean = shippingSwiftCode(shareViewControllerSwift);
    const fnMatch = /\bfunc\s+saveSocialSelection\s*\([^)]*\)\s*\{/.exec(clean);
    if (!fnMatch) {
      errors.push("Could not locate `func saveSocialSelection()` in ShareViewController.swift");
    } else {
      const openIdx = fnMatch.index + fnMatch[0].length - 1;
      const closeIdx = findMatchingBrace(clean, openIdx);
      const body = closeIdx !== -1 ? clean.slice(openIdx, closeIdx + 1) : "";
      if (/\bPendingSharedPlace\s*\([\s\S]*?\bdishes\s*:\s*\[\s*\]/.test(body)) {
        const msg = "ShareViewController.saveSocialSelection() hardcodes `dishes: []` when constructing PendingSharedPlace";
        if (failOnDrift || !allowKnownEmptyDishes) {
          errors.push(failOnDrift ? `[strict] ${msg}` : msg);
        } else {
          warnings.push(`Known drift: ${msg}`);
        }
      }
    }
  }

  return {
    id: "share_candidate_wire_parity",
    errors,
    warnings,
    summary: {
      backendFieldCount: tsFields?.length ?? 0,
      iosFieldCount: swiftFields?.length ?? 0,
      backendOnly,
      iosOnly,
    },
  };
}

// ---------------------------------------------------------------------------
// Check 5: AGENTS.md / DESIGN.md Static Invariant Guards (HARD)
// ---------------------------------------------------------------------------

/**
 * Detect reads (not assignments!) of UIPasteboard.general.{string,strings,url,urls}.
 * Non-prompting APIs (`hasStrings`, `hasURLs`, `detectPatterns`) are explicitly allowed.
 * Writes (`UIPasteboard.general.string = ...`) are allowed; equality checks (`==`) are reads.
 */
const PASTEBOARD_READ_RE = /\bUIPasteboard\.general\.(?:string|strings|url|urls)\b(?!\s*=(?!=))/g;

const LIFECYCLE_CLOSURE_PATTERNS = [
  { label: ".onAppear", re: /\.onAppear\s*\{/g },
  { label: ".task", re: /\.task(?:\s*\([^)\n]*\))?\s*\{/g },
  { label: ".onChange(of: scenePhase)", re: /\.onChange\s*\(\s*of\s*:\s*[^)\n]*\bscenePhase\b[^)\n]*\)\s*\{/g },
  { label: ".onReceive(didBecomeActive/willEnterForeground)", re: /\.onReceive\s*\([^)\n]*(?:didBecomeActiveNotification|willEnterForegroundNotification)[^)\n]*\)\s*\{/g },
  { label: "applicationDidBecomeActive/sceneDidBecomeActive", re: /\bfunc\s+(?:applicationDidBecomeActive|sceneDidBecomeActive|sceneWillEnterForeground)\s*\([^)]*\)\s*\{/g },
];

const ON_APPEAR_PERFORM_RE = /\.onAppear\s*\(\s*perform\s*:\s*(?:self\.)?([A-Za-z_][A-Za-z0-9_]*)\s*\)/g;

function extractSwiftFunctionBody(cleanCode, fnName) {
  const fnRe = new RegExp(`\\bfunc\\s+${fnName}\\s*\\(`);
  const match = fnRe.exec(cleanCode);
  if (!match) return null;
  // Walk balanced parentheses to handle default-argument calls like `now: Date = Date()`.
  let parenDepth = 0;
  let i = match.index + match[0].length - 1;
  for (; i < cleanCode.length; i += 1) {
    const ch = cleanCode[i];
    if (ch === "(") parenDepth += 1;
    else if (ch === ")") {
      parenDepth -= 1;
      if (parenDepth === 0) break;
    }
  }
  if (parenDepth !== 0) return null;
  const openIdx = cleanCode.indexOf("{", i + 1);
  if (openIdx === -1) return null;
  const closeIdx = findMatchingBrace(cleanCode, openIdx);
  if (closeIdx === -1) return null;
  return {
    body: cleanCode.slice(openIdx, closeIdx + 1),
    start: openIdx,
  };
}

export function checkNoPasteboardReadInLifecycle(swiftSourcesByRelPath) {
  const errors = [];

  for (const [relPath, rawSource] of Object.entries(swiftSourcesByRelPath).sort(([a], [b]) => a.localeCompare(b))) {
    // Sound fast-path: stripping comments/previews can only remove tokens, never add UIPasteboard.
    if (!rawSource.includes("UIPasteboard")) continue;
    const clean = shippingSwiftCode(rawSource);
    if (!clean.includes("UIPasteboard")) continue;

    for (const { label, re } of LIFECYCLE_CLOSURE_PATTERNS) {
      re.lastIndex = 0;
      let match;
      while ((match = re.exec(clean)) !== null) {
        const openIdx = match.index + match[0].length - 1;
        const closeIdx = findMatchingBrace(clean, openIdx);
        if (closeIdx === -1) continue;
        const block = clean.slice(openIdx, closeIdx + 1);
        PASTEBOARD_READ_RE.lastIndex = 0;
        const hit = PASTEBOARD_READ_RE.exec(block);
        if (hit) {
          const line = lineNumberAt(clean, openIdx + hit.index);
          errors.push(
            `${relPath}:${line}: forbidden UIPasteboard.general read (${hit[0]}) inside lifecycle handler ${label} (triggers iOS paste permission alert; use PasteButton or detectPatterns)`,
          );
        }
      }
    }

    // Also trace 1-hop `.onAppear(perform: helperName)` handlers in the same file.
    ON_APPEAR_PERFORM_RE.lastIndex = 0;
    let performMatch;
    while ((performMatch = ON_APPEAR_PERFORM_RE.exec(clean)) !== null) {
      const fnName = performMatch[1];
      const fn = extractSwiftFunctionBody(clean, fnName);
      if (!fn) continue;
      PASTEBOARD_READ_RE.lastIndex = 0;
      const hit = PASTEBOARD_READ_RE.exec(fn.body);
      if (hit) {
        const line = lineNumberAt(clean, fn.start + hit.index);
        errors.push(
          `${relPath}:${line}: forbidden UIPasteboard.general read (${hit[0]}) inside .onAppear(perform: ${fnName})`,
        );
      }
    }
  }

  return {
    id: "no_lifecycle_pasteboard_read",
    errors,
    warnings: [],
    summary: { scannedFiles: Object.keys(swiftSourcesByRelPath).length },
  };
}

export function checkShareExtensionExplicitConfirmationBoundary(shareExtensionSourcesByRelPath) {
  const errors = [];
  const directPlacesWriteRe = /["'][^"'\n]*(?:\/v0\/places\b|\/rest\/v1\/places\b)["']/g;
  const autoSaveSelectionCallRe = /\bsaveSocialSelection\s*\(/g;

  for (const [relPath, rawSource] of Object.entries(shareExtensionSourcesByRelPath).sort(([a], [b]) => a.localeCompare(b))) {
    const clean = shippingSwiftCode(rawSource);

    // 1. Share Extension must NEVER write directly to /v0/places or /rest/v1/places.
    directPlacesWriteRe.lastIndex = 0;
    let writeHit;
    while ((writeHit = directPlacesWriteRe.exec(clean)) !== null) {
      const line = lineNumberAt(clean, writeHit.index);
      errors.push(
        `${relPath}:${line}: Share Extension references direct places write endpoint ${writeHit[0]} (must route via App Group handoff after explicit user confirmation)`,
      );
    }

    // 2. saveSocialSelection() must NEVER be auto-invoked inside lifecycle hooks or analysis completion.
    const forbiddenAutoScopes = [
      ...LIFECYCLE_CLOSURE_PATTERNS,
      {
        label: "analysis/extraction handler",
        re: /\bfunc\s+(?:analyzeSharedSocialURL|extractAndParse|analyzeShareLink|analyzeSocialLink|parseInput|loadSharedContent)\s*\([^)]*\)(?:\s*async)?(?:\s*throws)?\s*\{/g,
      },
    ];
    for (const { label, re } of forbiddenAutoScopes) {
      re.lastIndex = 0;
      let match;
      while ((match = re.exec(clean)) !== null) {
        const openIdx = match.index + match[0].length - 1;
        const closeIdx = findMatchingBrace(clean, openIdx);
        if (closeIdx === -1) continue;
        const block = clean.slice(openIdx, closeIdx + 1);
        autoSaveSelectionCallRe.lastIndex = 0;
        const callHit = autoSaveSelectionCallRe.exec(block);
        if (callHit) {
          const line = lineNumberAt(clean, openIdx + callHit.index);
          errors.push(
            `${relPath}:${line}: silent auto-confirm violation — saveSocialSelection() called inside ${label}`,
          );
        }
      }
    }
  }

  return {
    id: "share_extension_explicit_confirmation",
    errors,
    warnings: [],
    summary: { scannedFiles: Object.keys(shareExtensionSourcesByRelPath).length },
  };
}

const SECRET_FAST_PRECHECK_RE = /phc_|AIza|ghp_|sk-(?:proj|ant)-|xoxb-/;

export function checkNoHardcodedSecretLiterals(sourcesByRelPath) {
  const errors = [];

  for (const [relPath, rawSource] of Object.entries(sourcesByRelPath).sort(([a], [b]) => a.localeCompare(b))) {
    // Sound fast-path: stripping comments/previews can never introduce a new secret prefix.
    if (!SECRET_FAST_PRECHECK_RE.test(rawSource)) continue;
    const clean = relPath.endsWith(".swift")
      ? shippingSwiftCode(rawSource)
      : stripTsComments(rawSource);

    for (const { label, re } of SECRET_LITERAL_PATTERNS) {
      re.lastIndex = 0;
      let match;
      while ((match = re.exec(clean)) !== null) {
        const line = lineNumberAt(clean, match.index);
        errors.push(`${relPath}:${line}: hardcoded secret literal detected (${label})`);
      }
    }
  }

  return {
    id: "no_hardcoded_secret_literals",
    errors,
    warnings: [],
    summary: { scannedFiles: Object.keys(sourcesByRelPath).length },
  };
}

// ---------------------------------------------------------------------------
// Check 6: Bounded Google Places Enrichment & Cooldown Guard (HARD)
// ---------------------------------------------------------------------------

export function checkBoundedGooglePlacesEnrichment({ enricherSwift, placeSwift }) {
  const errors = [];

  const memoryMetaFields = extractSwiftStructStoredFields(placeSwift, "PlaceMemoryMeta");
  if (!memoryMetaFields || memoryMetaFields.length === 0) {
    errors.push("Could not parse `struct PlaceMemoryMeta` from SAV-E/Models/Place.swift");
  } else if (!memoryMetaFields.includes("enrichedAt")) {
    errors.push(
      "iOS PlaceMemoryMeta missing `enrichedAt` persistence key (required for cross-session 30-day Google Places enrichment cooldown)",
    );
  }

  const cleanEnricher = shippingSwiftCode(enricherSwift);
  const needsEnrichmentFn = extractSwiftFunctionBody(cleanEnricher, "needsEnrichment");
  if (!needsEnrichmentFn) {
    errors.push("Could not parse `func needsEnrichment` from SAV-E/Services/PlaceBusinessEnricher.swift");
  } else {
    const body = needsEnrichmentFn.body;
    if (!/\benrichedAt\b/.test(body)) {
      errors.push(
        "PlaceBusinessEnricher.needsEnrichment must check `enrichedAt` to prevent repeat Google Places calls on every detail open",
      );
    }
    if (!/\b(?:enrichmentCooldown|isWithinEnrichmentCooldown)\b/.test(body)) {
      errors.push(
        "PlaceBusinessEnricher.needsEnrichment must enforce enrichment cooldown (`enrichmentCooldown` / `isWithinEnrichmentCooldown`)",
      );
    }
    if (/\bpriceRange\s*==\s*nil\b/.test(body)) {
      errors.push(
        "PlaceBusinessEnricher.needsEnrichment must not trigger unbounded re-enrichment on `priceRange == nil` (loops forever on small shops without Google price tier)",
      );
    }
    if (/\bgoogleRating\s*==\s*nil\b/.test(body)) {
      errors.push(
        "PlaceBusinessEnricher.needsEnrichment must not trigger unbounded re-enrichment on `googleRating == nil` (loops forever on unrated stalls)",
      );
    }
    if (/\bbusinessPhotoURLStrings\.count\s*<\s*(?:desiredPhotoDepth|[2-9]|\d{2,})\b/.test(body)) {
      errors.push(
        "PlaceBusinessEnricher.needsEnrichment must not pad photos with `businessPhotoURLStrings.count < desiredPhotoDepth` (burns paid Google Photo API quota when free photos exist)",
      );
    }
  }

  if (!/\bactor\s+PlaceEnrichmentSessionCache\b/.test(cleanEnricher)) {
    errors.push(
      "SAV-E/Services/PlaceBusinessEnricher.swift must define actor-isolated `PlaceEnrichmentSessionCache` for session caching and concurrent request coalescing",
    );
  }

  return {
    id: "bounded_google_places_enrichment",
    errors,
    warnings: [],
    summary: {
      hasMemoryMetaEnrichedAt: Boolean(memoryMetaFields?.includes("enrichedAt")),
      hasNeedsEnrichmentCooldown: Boolean(
        needsEnrichmentFn &&
          /\benrichedAt\b/.test(needsEnrichmentFn.body) &&
          /\b(?:enrichmentCooldown|isWithinEnrichmentCooldown)\b/.test(needsEnrichmentFn.body),
      ),
      hasActorSessionCache: /\bactor\s+PlaceEnrichmentSessionCache\b/.test(cleanEnricher),
    },
  };
}

// ---------------------------------------------------------------------------
// Check 6: AssistantQueryRequest & Nearby Wire Parity (HARD)
// ---------------------------------------------------------------------------

export function checkAssistantQueryContractParity({ assistantQueryTs, supabaseSwift }) {
  const errors = [];
  const tsRequest = extractTsObjectTypeFields(assistantQueryTs, "AssistantQueryRequest");
  const swiftRequest = extractSwiftStructStoredFields(supabaseSwift, "SaveAssistantQueryRequest");
  const tsLatLng = extractTsObjectTypeFields(assistantQueryTs, "AssistantLatLng");
  const swiftNearby = extractSwiftStructStoredFields(supabaseSwift, "Nearby");

  if (!tsRequest || tsRequest.length === 0) {
    errors.push("Could not parse TS type `AssistantQueryRequest` from backend/src/assistantQuery.ts");
  }
  if (!swiftRequest || swiftRequest.length === 0) {
    errors.push("Could not parse Swift struct `SaveAssistantQueryRequest` from SAV-E/Services/SupabaseService.swift");
  }
  if (!tsLatLng || tsLatLng.length === 0) {
    errors.push("Could not parse TS type `AssistantLatLng` from backend/src/assistantQuery.ts");
  }
  if (!swiftNearby || swiftNearby.length === 0) {
    errors.push("Could not parse Swift struct `SaveAssistantQueryRequest.Nearby` from SAV-E/Services/SupabaseService.swift");
  }

  if (tsRequest && swiftRequest) {
    const tsSet = new Set(tsRequest);
    const swSet = new Set(swiftRequest);
    const tsOnly = [...tsSet].filter((k) => !swSet.has(k)).sort();
    const swOnly = [...swSet].filter((k) => !tsSet.has(k)).sort();
    if (tsOnly.length > 0) {
      errors.push(`AssistantQueryRequest fields in backend TS missing from iOS SaveAssistantQueryRequest: ${tsOnly.join(", ")}`);
    }
    if (swOnly.length > 0) {
      errors.push(`SaveAssistantQueryRequest fields in iOS Swift missing from backend TS AssistantQueryRequest: ${swOnly.join(", ")}`);
    }
  }

  if (tsLatLng && swiftNearby) {
    const tsSet = new Set(tsLatLng);
    const swSet = new Set(swiftNearby);
    const tsOnly = [...tsSet].filter((k) => !swSet.has(k)).sort();
    const swOnly = [...swSet].filter((k) => !tsSet.has(k)).sort();
    if (tsOnly.length > 0) {
      errors.push(`AssistantLatLng fields in backend TS missing from iOS Nearby: ${tsOnly.join(", ")}`);
    }
    if (swOnly.length > 0) {
      errors.push(`SaveAssistantQueryRequest.Nearby fields in iOS Swift missing from backend TS AssistantLatLng: ${swOnly.join(", ")}`);
    }
  }

  return {
    id: "assistant_query_wire_parity",
    errors,
    warnings: [],
    summary: {
      tsRequestCount: tsRequest?.length ?? 0,
      swiftRequestCount: swiftRequest?.length ?? 0,
      tsLatLngCount: tsLatLng?.length ?? 0,
      swiftNearbyCount: swiftNearby?.length ?? 0,
    },
  };
}

// ---------------------------------------------------------------------------
// File Discovery & Runner
// ---------------------------------------------------------------------------

function walkFiles(dirPath, predicate, out = []) {
  let entries;
  try {
    entries = readdirSync(dirPath, { withFileTypes: true });
  } catch {
    return out;
  }
  for (const entry of entries) {
    if (SWIFT_EXCLUDED_SEGMENTS.has(entry.name)) continue;
    const full = join(dirPath, entry.name);
    if (entry.isDirectory()) {
      walkFiles(full, predicate, out);
    } else if (entry.isFile() && predicate(full)) {
      out.push(full);
    }
  }
  return out;
}

function loadFilesMap(repoRoot, absPaths) {
  const map = {};
  for (const abs of absPaths.sort()) {
    map[relative(repoRoot, abs)] = readFileSync(abs, "utf8");
  }
  return map;
}

export function runAllContractChecks({ repoRoot = DEFAULT_REPO_ROOT, failOnDrift = false } = {}) {
  const t0 = performance.now();

  const read = (rel) => readFileSync(join(repoRoot, rel), "utf8");

  const shareQuickFactsTs = read("backend/src/shareQuickFacts.ts");
  const shareAnalysisClientSwift = read("SAV-EShared/ShareAnalysisClient.swift");
  const serverTs = read("backend/src/server.ts");
  const supabaseSwift = read("SAV-E/Services/SupabaseService.swift");
  const placeSwift = read("SAV-E/Models/Place.swift");
  const enricherSwift = read("SAV-E/Services/PlaceBusinessEnricher.swift");
  const shareSessionsTs = read("backend/src/shareExtensionSessions.ts");
  const shareViewControllerSwift = read("SAV-EShareExtension/ShareViewController.swift");
  const sourceSearchWorkerTs = read("backend/src/sourceSearchWorker.ts");
  const assistantQueryTs = read("backend/src/assistantQuery.ts");

  const swiftAbsFiles = [];
  for (const dir of SWIFT_SHIPPING_DIRS) {
    const abs = join(repoRoot, dir);
    try {
      if (statSync(abs).isDirectory()) {
        walkFiles(abs, (f) => f.endsWith(".swift"), swiftAbsFiles);
      }
    } catch {
      // Directory optional in minimal fixture repos.
    }
  }
  const swiftMap = loadFilesMap(repoRoot, swiftAbsFiles);

  const shareExtMap = Object.fromEntries(
    Object.entries(swiftMap).filter(([rel]) => rel.startsWith("SAV-EShareExtension/")),
  );

  const backendProdTsAbs = walkFiles(
    join(repoRoot, "backend/src"),
    (f) => f.endsWith(".ts") && !f.endsWith(".test.ts"),
  );
  const secretScanMap = {
    ...swiftMap,
    ...loadFilesMap(repoRoot, backendProdTsAbs),
  };

  const results = [
    checkShareQuickFactsParity({ tsSource: shareQuickFactsTs, swiftSource: shareAnalysisClientSwift }),
    checkPlacePersistenceSchemaParity({ serverTs, supabaseSwift, placeSwift }),
    checkSocialDomainParity({
      backendSessionsTs: shareSessionsTs,
      shareViewControllerSwift,
      failOnDrift,
    }),
    checkShareCandidateContractParity({
      sourceSearchWorkerTs,
      shareAnalysisClientSwift,
      shareViewControllerSwift,
      failOnDrift,
    }),
    checkNoPasteboardReadInLifecycle(swiftMap),
    checkShareExtensionExplicitConfirmationBoundary(shareExtMap),
    checkNoHardcodedSecretLiterals(secretScanMap),
    checkBoundedGooglePlacesEnrichment({ enricherSwift, placeSwift }),
    checkAssistantQueryContractParity({ assistantQueryTs, supabaseSwift }),
  ];

  const totalErrors = results.reduce((sum, r) => sum + r.errors.length, 0);
  const totalWarnings = results.reduce((sum, r) => sum + r.warnings.length, 0);
  const durationMs = Number((performance.now() - t0).toFixed(2));

  return {
    ok: totalErrors === 0,
    failOnDrift,
    durationMs,
    totalErrors,
    totalWarnings,
    results,
  };
}

function parseCliArgs(argv) {
  let failOnDrift = false;
  let json = false;
  let repoRoot = DEFAULT_REPO_ROOT;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--fail-on-drift" || arg === "--strict") {
      failOnDrift = true;
    } else if (arg === "--json") {
      json = true;
    } else if (arg === "--root" && argv[i + 1]) {
      repoRoot = resolve(argv[i + 1]);
      i += 1;
    } else if (arg === "--help" || arg === "-h") {
      console.log(
        "Usage: node scripts/check-ios-backend-contracts.mjs [--fail-on-drift|--strict] [--json] [--root <path>]",
      );
      process.exit(0);
    } else {
      console.error(`Unknown argument: ${arg}`);
      process.exit(2);
    }
  }
  return { failOnDrift, json, repoRoot };
}

const isDirectRun =
  process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url;

if (isDirectRun) {
  const opts = parseCliArgs(process.argv.slice(2));
  const report = runAllContractChecks(opts);

  if (opts.json) {
    console.log(JSON.stringify(report, null, 2));
  } else {
    for (const check of report.results) {
      const status = check.errors.length > 0 ? "FAIL" : check.warnings.length > 0 ? "WARN" : "PASS";
      console.log(`[${status}] ${check.id}`);
      for (const err of check.errors) console.error(`  ERROR: ${err}`);
      for (const warn of check.warnings) console.warn(`  WARN:  ${warn}`);
    }
    console.log(
      `Summary: ${report.ok ? "OK" : "FAILED"} (${report.results.length} checks, ${report.totalErrors} errors, ${report.totalWarnings} tracked-drift warnings, ${report.durationMs}ms)`,
    );
  }
  process.exit(report.ok ? 0 : 1);
}
