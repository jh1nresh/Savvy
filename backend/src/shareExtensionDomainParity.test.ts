import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  normalizeShareAnalyzeInput,
  ShareExtensionSessionError,
  shareExtensionSocialDomains,
} from "./shareExtensionSessions.js";

function extractSwiftIsSocialURLDomains(swiftSource: string): string[] {
  const fnStart = swiftSource.indexOf("private func isSocialURL(");
  assert.ok(fnStart >= 0, "ShareViewController.swift must define private func isSocialURL(_:)");
  const fnSlice = swiftSource.slice(fnStart, fnStart + 1_200);
  const domainsMatch = fnSlice.match(/let\s+domains\s*=\s*\[([\s\S]*?)\]/);
  assert.ok(domainsMatch, "isSocialURL(_:) must define a literal domains array");
  const literals = [...domainsMatch[1].matchAll(/"([^"]+)"/g)].map(match => match[1].trim().toLowerCase());
  assert.ok(literals.length > 0, "isSocialURL(_:) domains array must not be empty");
  return literals;
}

test("iOS ShareViewController.isSocialURL and backend shareExtensionSocialDomains have exact domain parity", () => {
  const swiftPath = new URL("../../SAV-EShareExtension/ShareViewController.swift", import.meta.url);
  const swiftSource = readFileSync(swiftPath, "utf8");
  const iosDomains = extractSwiftIsSocialURLDomains(swiftSource);
  const backendDomains = [...shareExtensionSocialDomains].map(domain => domain.trim().toLowerCase());

  assert.equal(new Set(iosDomains).size, iosDomains.length, "iOS isSocialURL domains must not contain duplicates");
  assert.equal(new Set(backendDomains).size, backendDomains.length, "backend shareExtensionSocialDomains must not contain duplicates");

  const sortedIos = [...iosDomains].sort();
  const sortedBackend = [...backendDomains].sort();
  assert.deepEqual(
    sortedIos,
    sortedBackend,
    `iOS isSocialURL and backend shareExtensionSocialDomains drifted.\niOS-only: ${sortedIos.filter(d => !sortedBackend.includes(d)).join(", ")}\nBackend-only: ${sortedBackend.filter(d => !sortedIos.includes(d)).join(", ")}`,
  );

  const requiredDomains = [
    "instagram.com",
    "threads.net",
    "threads.com",
    "x.com",
    "twitter.com",
    "tiktok.com",
    "youtube.com",
    "youtu.be",
    "xiaohongshu.com",
    "xhslink.com",
    "douyin.com",
    "iesdouyin.com",
    "dpurl.cn",
    "dianping.com",
    "meituan.com",
    "ele.me",
  ];
  for (const domain of requiredDomains) {
    assert.ok(sortedBackend.includes(domain), `expected required social domain ${domain}`);
  }
});

test("normalizeShareAnalyzeInput accepts apex and subdomains for every allowlisted social domain and rejects spoofs", () => {
  const id = randomUUID();
  for (const domain of shareExtensionSocialDomains) {
    const apex = normalizeShareAnalyzeInput({ source_url: `https://${domain}/fixture/123`, analysis_id: id });
    assert.ok(apex.sourceUrl.startsWith("https://"), `expected apex ${domain} to normalize`);

    const sub = normalizeShareAnalyzeInput({ source_url: `https://m.${domain}/fixture/123`, analysis_id: id });
    assert.ok(sub.sourceUrl.startsWith("https://"), `expected subdomain m.${domain} to normalize`);

    assert.throws(
      () => normalizeShareAnalyzeInput({ source_url: `https://not${domain}/fixture/123`, analysis_id: id }),
      ShareExtensionSessionError,
      `prefix spoof not${domain} must be rejected`,
    );
    assert.throws(
      () => normalizeShareAnalyzeInput({ source_url: `https://${domain}.evil.test/fixture/123`, analysis_id: id }),
      ShareExtensionSessionError,
      `suffix spoof ${domain}.evil.test must be rejected`,
    );
    assert.throws(
      () => normalizeShareAnalyzeInput({ source_url: `http://${domain}/fixture/123`, analysis_id: id }),
      ShareExtensionSessionError,
      `non-HTTPS ${domain} must be rejected`,
    );
  }
});
