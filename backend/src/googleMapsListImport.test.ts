import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  buildEntityListUrl,
  createGoogleMapsListImportRateLimiter,
  executeGoogleMapsListImport,
  extractGoogleCollectionListId,
  extractGoogleMapsListId,
  GOOGLE_MAPS_LIST_MAX_ENTRIES,
  parseGoogleCollectionHtmlPayload,
  parseGoogleMapsEntityListPayload,
  parseTrustedGoogleMapsUrl,
} from "./googleMapsListImport.js";

function makeEntityListPayload(
  listId: string,
  title: string,
  entries: Array<{ name: string; address: string; lat: number; lng: number; ids?: [string, string] }>,
  totalOverride?: number,
): string {
  const rows = entries.map((e) => [
    null,
    [null, null, null, null, e.address, [null, null, e.lat, e.lng], e.ids ?? []],
    e.name,
  ]);
  const list = new Array(13).fill(null);
  list[0] = [listId];
  list[4] = title;
  list[8] = rows;
  list[12] = totalOverride ?? entries.length;
  return `)]}'\n${JSON.stringify([list])}`;
}

test("short-link redirect (maps.app.goo.gl) expands safely, fetches entitylist/getlist without cookies, and parses places", async () => {
  const listId = "abcDEF1234567890_list";
  const seenRequests: Array<{ url: string; headers: HeadersInit | undefined; redirect: RequestRedirect | undefined }> = [];

  const res = await executeGoogleMapsListImport(
    { url: "https://maps.app.goo.gl/ShortListCode123" },
    {
      fetchImpl: async (input, init) => {
        const url = String(input);
        seenRequests.push({ url, headers: init?.headers, redirect: init?.redirect });
        if (url === "https://maps.app.goo.gl/ShortListCode123") {
          return new Response(null, {
            status: 302,
            headers: { location: `https://www.google.com/maps/placelists/list/${listId}?g_st=ic` },
          });
        }
        if (url === buildEntityListUrl(listId).toString()) {
          return new Response(
            makeEntityListPayload(listId, "台北必吃清單", [
              {
                name: "興波咖啡",
                address: "台北市中正區忠孝東路二段27號",
                lat: 25.0439,
                lng: 121.5294,
                ids: ["0x3442a97", "0x123456"],
              },
              {
                name: "阿仁炒飯",
                address: "台北市大安區復興南路二段",
                lat: 25.0261,
                lng: 121.5433,
              },
            ]),
            { status: 200, headers: { "content-type": "application/json; charset=utf-8" } },
          );
        }
        return new Response("unexpected", { status: 404 });
      },
    },
  );

  assert.equal(res.statusCode, 200);
  assert.equal(seenRequests.length, 2);
  assert.equal(seenRequests[0]!.redirect, "manual");
  assert.equal(seenRequests[1]!.redirect, "error");
  // Ensure no Cookie header is ever forwarded
  for (const req of seenRequests) {
    const hdrs = new Headers(req.headers);
    assert.equal(hdrs.get("cookie"), null);
  }

  if (res.statusCode === 200) {
    assert.equal(res.body.title, "台北必吃清單");
    assert.equal(res.body.totalCount, 2);
    assert.equal(res.body.places.length, 2);
    assert.equal(res.body.places[0]!.name, "興波咖啡");
    assert.equal(res.body.places[0]!.placeKey, "0x3442a97:0x123456");
    assert.equal(res.body.places[1]!.latitude, 25.0261);
  }
});

test("full list URLs (placelists & /maps/@/data=...!11m1!2s) skip redirect hops and parse up to 500 entries", async () => {
  const listId = "DataListID_9876543210";
  const fullUrl = `https://www.google.com/maps/@/data=!3m1!4b1!4m3!11m2!1sfoo!2s${listId}!5e0`;
  const dataUrl = `https://www.google.com/maps/@/data=!4m2!11m1!2s${listId}`;
  assert.equal(extractGoogleMapsListId(parseTrustedGoogleMapsUrl(dataUrl)), listId);
  assert.equal(
    extractGoogleMapsListId(parseTrustedGoogleMapsUrl(`https://maps.google.com/maps/placelists/list/${listId}/`)),
    listId,
  );
  assert.equal(extractGoogleMapsListId(parseTrustedGoogleMapsUrl(fullUrl)), null);

  const entries = Array.from({ length: 505 }, (_, i) => ({
    name: `Venue ${i + 1}`,
    address: `Road ${i + 1}, Taipei`,
    lat: 25.0 + i * 0.0001,
    lng: 121.5 + i * 0.0001,
    ids: [`0x1`, `0x${i + 1}`] as [string, string],
  }));

  let fetchCount = 0;
  const res = await executeGoogleMapsListImport(
    { url: dataUrl },
    {
      fetchImpl: async () => {
        fetchCount += 1;
        return new Response(makeEntityListPayload(listId, "Big Taipei List", entries, 505), { status: 200 });
      },
    },
  );
  assert.equal(fetchCount, 1);
  assert.equal(res.statusCode, 200);
  if (res.statusCode === 200) {
    assert.equal(res.body.places.length, GOOGLE_MAPS_LIST_MAX_ENTRIES);
    assert.equal(res.body.totalCount, 505);
  }
});

test("SSRF guard rejects non-Google hosts, http://, credentials, custom ports, and untrusted redirect targets", async () => {
  for (const badUrl of [
    "http://www.google.com/maps/placelists/list/abcDEF1234567890",
    "https://evil.example.com/maps/placelists/list/abcDEF1234567890",
    "https://169.254.169.254/latest/meta-data/",
    "https://127.0.0.1/maps/placelists/list/abcDEF1234567890",
    "https://google.com.evil.com/maps/placelists/list/abcDEF1234567890",
    "https://user:pass@www.google.com/maps/placelists/list/abcDEF1234567890",
    "https://www.google.com:8443/maps/placelists/list/abcDEF1234567890",
    "not-a-url",
  ]) {
    const res = await executeGoogleMapsListImport(
      { url: badUrl },
      { fetchImpl: async () => assert.fail(`fetch must NOT be called for ${badUrl}`) },
    );
    assert.equal(res.statusCode, 400, `Expected 400 for ${badUrl}`);
  }

  // Redirect from trusted maps.app.goo.gl -> untrusted internal/external host MUST be blocked (400)!
  const ssrfRedirect = await executeGoogleMapsListImport(
    { url: "https://maps.app.goo.gl/EvilRedirect123" },
    {
      fetchImpl: async () =>
        new Response(null, {
          status: 302,
          headers: { location: "http://169.254.169.254/latest/meta-data/" },
        }),
    },
  );
  assert.equal(ssrfRedirect.statusCode, 400);
});

test("private, empty, mismatched-ID, or malformed Google Maps list payloads fail closed with 422 and enforce rate limits", async () => {
  const listId = "PrivateList_1234567890";
  const url = `https://www.google.com/maps/placelists/list/${listId}`;

  for (const [label, handler] of [
    ["upstream 403/private", async () => new Response("Forbidden", { status: 403 })],
    ["malformed JSON", async () => new Response(")]}'\n<html>login</html>", { status: 200 })],
    ["mismatched list ID", async () => new Response(makeEntityListPayload("OtherList_9999999999", "Wrong", [{ name: "A", address: "B", lat: 25, lng: 121 }]), { status: 200 })],
    ["empty places", async () => new Response(makeEntityListPayload(listId, "Empty", []), { status: 200 })],
  ] as const) {
    const res = await executeGoogleMapsListImport({ url }, { fetchImpl: handler });
    assert.equal(res.statusCode, 422, `${label}: expected 422`);
  }

  assert.throws(
    () => parseGoogleMapsEntityListPayload(Buffer.from("not-json"), listId),
    /Could not read this Google Maps list/,
  );

  // Rate limiter returns 429 + Retry-After
  const limiter = createGoogleMapsListImportRateLimiter(1, 60_000, () => 1_000_000);
  const ok = await executeGoogleMapsListImport(
    { url },
    {
      consumeQuota: () => limiter.consume("owner-1"),
      fetchImpl: async () =>
        new Response(makeEntityListPayload(listId, "T", [{ name: "Spot", address: "Addr", lat: 25, lng: 121 }]), { status: 200 }),
    },
  );
  const limited = await executeGoogleMapsListImport(
    { url },
    {
      consumeQuota: () => limiter.consume("owner-1"),
      fetchImpl: async () => assert.fail("fetch must not run when rate-limited"),
    },
  );
  assert.equal(ok.statusCode, 200);
  assert.equal(limited.statusCode, 429);
});

test("server.ts registers POST /v0/import/google-maps-list behind resolveUserId, rate limiter, and private no-store headers", async () => {
  const source = await readFile(new URL("../src/server.ts", import.meta.url), "utf8");
  const authIdx = source.indexOf("const userId = await resolveUserId(request)");
  const routeIdx = source.indexOf('resource === "import" && id === "google-maps-list"');
  assert.ok(authIdx > 0 && routeIdx > authIdx, "POST /v0/import/google-maps-list must be behind resolveUserId");
  assert.match(source, /handleGoogleMapsListImport\(request, response, userId\)/);
  const handlerStart = source.indexOf("async function handleGoogleMapsListImport");
  assert.ok(handlerStart > 0);
  const handler = source.slice(handlerStart, handlerStart + 900);
  assert.match(handler, /request\.method !== "POST"/);
  assert.match(handler, /Cache-Control", "private, no-store"/);
  assert.match(handler, /Referrer-Policy", "no-referrer"/);
  assert.match(handler, /GOOGLE_MAPS_LIST_IMPORT_MAX_BODY_BYTES/);
  assert.match(handler, /googleMapsListImportRateLimiter\.consume\(userId\)/);
  assert.match(handler, /Retry-After/);
});

test("Google Saved / Collections share links (/collections/s/list & /interests/saved/list) try entitylist first and fall back cleanly to public HTML", async () => {
  const collectionId = "Gik0oLzvfLI3Vb58dO123";
  assert.equal(
    extractGoogleCollectionListId(parseTrustedGoogleMapsUrl(`https://www.google.com/collections/s/list/${collectionId}`)),
    collectionId,
  );
  assert.equal(
    extractGoogleCollectionListId(
      parseTrustedGoogleMapsUrl(`https://www.google.com.tw/interests/saved/list/${collectionId}/ShareToken999/`),
    ),
    collectionId,
  );
  // Maps placelist helper stays scoped to Maps placelist URLs.
  assert.equal(
    extractGoogleMapsListId(parseTrustedGoogleMapsUrl(`https://www.google.com/collections/s/list/${collectionId}`)),
    null,
  );

  // Case 1: search.app short link -> /collections/s/list/<id> -> entitylist succeeds directly
  const entityRes = await executeGoogleMapsListImport(
    { url: "https://search.app/SavedListToken" },
    {
      fetchImpl: async (input) => {
        const url = String(input);
        if (url === "https://search.app/SavedListToken") {
          return new Response(null, {
            status: 302,
            headers: { location: `https://www.google.com/collections/s/list/${collectionId}` },
          });
        }
        if (url === buildEntityListUrl(collectionId).toString()) {
          return new Response(
            makeEntityListPayload(collectionId, "東京咖啡巡禮", [
              {
                name: "Glitch Coffee & Roasters",
                address: "Chiyoda City, Tokyo",
                lat: 35.6938,
                lng: 139.7615,
                ids: ["0x60188c", "0x999"],
              },
            ]),
            { status: 200 },
          );
        }
        return new Response("unexpected", { status: 404 });
      },
    },
  );
  assert.equal(entityRes.statusCode, 200);
  if (entityRes.statusCode === 200) {
    assert.equal(entityRes.body.title, "東京咖啡巡禮");
    assert.equal(entityRes.body.places.length, 1);
    assert.equal(entityRes.body.places[0]!.name, "Glitch Coffee & Roasters");
  }

  // Case 2: entitylist returns 404 -> falls back to public Collection HTML (AF_initDataCallback + <a> links),
  // requires !3d!4d exact pin coordinates (rejects viewport-only @lat,lng,zoom), skips Null Island, and never bleeds coords across adjacent URLs.
  const collectionUrl = `https://www.google.com/collections/s/list/${collectionId}/tok_abc12345`;
  const collectionHtml = `
    <html>
      <head>
        <meta property="og:title" content="Taipei Late Night Eats - Google" />
      </head>
      <body>
        <script>
          AF_initDataCallback({data: [
            "https:\\u002F\\u002Fwww.google.com\\u002Fmaps\\u002Fplace\\u002FNoCoord+Noodles\\u002Fdata\\u003D!4m2!3m1!1s0x1:0x1",
            "https:\\u002F\\u002Fwww.google.com\\u002Fmaps\\u002Fplace\\u002FViewport+Only+Cafe\\u002F@25.0000,121.5000,10z",
            "https:\\u002F\\u002Fwww.google.com\\u002Fmaps\\u002Fplace\\u002F%E8%88%88%E6%B3%A2%E5%92%96%E5%95%A1\\u002F@25.0400,121.5200,17z\\u002Fdata\\u003D!3m1!1s0x3442a97:0x123!8m2!3d25.0439!4d121.5294",
            "https:\\u002F\\u002Fwww.google.com\\u002Fmaps\\u002Fplace\\u002FNull+Island+Trap\\u002Fdata\\u003D!8m2!3d0!4d0"
          ]});
        </script>
        <a href="https://www.google.com.tw/maps/place/Din+Tai+Fung/@25.0300,121.5200,17z/data=!8m2!3d25.0339!4d121.5299">Din Tai Fung</a>
      </body>
    </html>
  `;
  const htmlRes = await executeGoogleMapsListImport(
    { url: collectionUrl },
    {
      fetchImpl: async (input, init) => {
        const hdrs = new Headers(init?.headers);
        assert.equal(hdrs.get("cookie"), null);
        const url = String(input);
        if (url === buildEntityListUrl(collectionId).toString()) {
          return new Response("Not Found", { status: 404 });
        }
        if (url === collectionUrl) {
          return new Response(collectionHtml, { status: 200, headers: { "content-type": "text/html; charset=utf-8" } });
        }
        return new Response("unexpected", { status: 404 });
      },
    },
  );
  assert.equal(htmlRes.statusCode, 200);
  if (htmlRes.statusCode === 200) {
    assert.equal(htmlRes.body.title, "Taipei Late Night Eats");
    assert.deepEqual(
      htmlRes.body.places.map((p) => p.name),
      ["興波咖啡", "Din Tai Fung"],
    );
    // Exact pin !3d!4d beats viewport @lat,lng
    assert.equal(htmlRes.body.places[0]!.latitude, 25.0439);
    assert.equal(htmlRes.body.places[0]!.longitude, 121.5294);
    assert.equal(htmlRes.body.places[0]!.placeKey, "0x3442a97:0x123");
    assert.equal(htmlRes.body.places[1]!.latitude, 25.0339);
  }

  // Case 3: Private collection redirecting to accounts.google.com fails closed with 422 (never SSRF 200)
  const loginRes = await executeGoogleMapsListImport(
    { url: collectionUrl },
    {
      fetchImpl: async (input) => {
        const url = String(input);
        if (url === buildEntityListUrl(collectionId).toString()) {
          return new Response("Forbidden", { status: 403 });
        }
        return new Response(null, {
          status: 302,
          headers: { location: "https://accounts.google.com/ServiceLogin?continue=..." },
        });
      },
    },
  );
  assert.equal(loginRes.statusCode, 422);

  // Case 4: Collection HTML with no place links fails closed
  assert.throws(
    () => parseGoogleCollectionHtmlPayload(Buffer.from("<html><title>Sign in - Google Accounts</title></html>")),
    /Could not read this Google Saved collection/,
  );
});

test("Overlord grief seeds: \\x2f hex escapes, zero-width chars, evilmaps boundary, circular/login redirects, and 200-trial seeded HTML fuzz", async () => {
  // Seed B1 & B2: \x2f/\x3d escapes, malformed %ZZ slug, evilmaps non-boundary, viewport-only rejection, zero-width chars, astral emoji title
  const hostileHtml = `
    <html><head><title>${"A".repeat(199)}🍜\u200B - Google Collections</title></head><body>
      <script>
        var x = [
          "https:\\x2f\\x2fwww.google.com\\x2fmaps\\x2fplace\\x2fRamen+Nagi\\u200B\\x2f@35.6938,139.7034,17z\\x2fdata\\x3d!3m1!1s0x60188c:0xabc!8m2!3d35.6940!4d139.7039",
          "https://www.google.com/evilmaps/place/Fake+Boundary/data=!8m2!3d25.0!4d121.5",
          "https://www.google.com/maps/place/Viewport+Camera+Only/@25.0,121.5,10z",
          "https://www.google.com/maps/place/Joe's+Cafe/data=!8m2!3d25.035!4d121.545",
          "https://www.google.com/maps/place/100%ZZ+Cafe/data=!8m2!3d25.03!4d121.55"
        ];
      </script>
    </body></html>
  `;
  const parsed = parseGoogleCollectionHtmlPayload(Buffer.from(hostileHtml, "utf8"));
  assert.equal(parsed.places.length, 3);
  assert.equal(parsed.places[0]!.name, "Ramen Nagi");
  assert.equal(parsed.places[0]!.latitude, 35.694);
  assert.equal(parsed.places[0]!.longitude, 139.7039);
  assert.equal(parsed.places[1]!.name, "Joe's Cafe");
  assert.equal(parsed.places[1]!.latitude, 25.035);
  assert.equal(parsed.places[1]!.longitude, 121.545);
  assert.equal(parsed.places[2]!.name, "100%ZZ Cafe");
  // Title clamping must never produce a lone UTF-16 surrogate
  const hasLoneSurrogate = (s: string) => /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?:^|[^\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(s);
  assert.equal(hasLoneSurrogate(parsed.title), false);
  assert.ok(!parsed.title.includes("\u200B"));

  // Seed B3: circular redirect terminates at max hops (422); login wall on short-link expansion returns 422; SSRF returns 400
  const loopRes = await executeGoogleMapsListImport(
    { url: "https://search.app/LoopA" },
    {
      fetchImpl: async (input) =>
        new Response(null, {
          status: 302,
          headers: { location: String(input).endsWith("LoopA") ? "https://search.app/LoopB" : "https://search.app/LoopA" },
        }),
    },
  );
  assert.equal(loopRes.statusCode, 422);

  const shortLoginRes = await executeGoogleMapsListImport(
    { url: "https://g.co/PrivateSavedList" },
    {
      fetchImpl: async () =>
        new Response(null, {
          status: 302,
          headers: { location: "https://accounts.google.com/ServiceLogin?continue=..." },
        }),
    },
  );
  assert.equal(shortLoginRes.statusCode, 422);

  const shortSsrfRes = await executeGoogleMapsListImport(
    { url: "https://search.app/EvilHop" },
    {
      fetchImpl: async () =>
        new Response(null, {
          status: 302,
          headers: { location: "http://169.254.169.254/latest/meta-data/" },
        }),
    },
  );
  assert.equal(shortSsrfRes.statusCode, 400);

  // Seed B4: 200-trial deterministic fuzz proving zero crashes, zero Null Island leaks, zero lone surrogates, and <= 500 cap
  let seed = 20261220;
  const nextRand = () => {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 0x100000000;
  };
  const separators = ["/", "\\/", "\\u002F", "\\x2f"];
  for (let trial = 0; trial < 200; trial += 1) {
    const sep = separators[trial % separators.length]!;
    const entries: string[] = [
      `"https:${sep}${sep}www.google.com${sep}maps${sep}place${sep}NullTrap${sep}data=!8m2!3d0!4d0"`,
      `"https:${sep}${sep}www.google.com${sep}maps${sep}place${sep}ViewportTrap${sep}@25.03,121.55,10z"`,
      `"https:${sep}${sep}www.google.com${sep}maps${sep}place${sep}OutOfRange${sep}data=!8m2!3d99.1!4d200.5"`,
      `"https:${sep}${sep}www.google.com${sep}maps${sep}place${sep}NoCoord${sep}data=!1s0x1:0x2"`,
    ];
    const validCount = 1 + Math.floor(nextRand() * 8);
    for (let i = 0; i < validCount; i += 1) {
      const lat = (24 + nextRand() * 2).toFixed(4);
      const lng = (120 + nextRand() * 2).toFixed(4);
      entries.push(
        `"https:${sep}${sep}www.google.com${sep}maps${sep}place${sep}Spot+${trial}+${i}🍜${sep}@24.0,120.0,12z${sep}data=!8m2!3d${lat}!4d${lng}"`,
      );
    }
    const res = parseGoogleCollectionHtmlPayload(
      Buffer.from(`<html><title>Fuzz ${trial} - Google</title><body>${entries.join(",")}</body></html>`, "utf8"),
    );
    assert.equal(res.places.length, validCount);
    for (const p of res.places) {
      assert.ok(p.latitude !== 0 || p.longitude !== 0, "Null Island must never survive");
      assert.ok(p.latitude >= -90 && p.latitude <= 90 && p.longitude >= -180 && p.longitude <= 180);
      assert.equal(hasLoneSurrogate(p.name), false);
    }
  }
});
