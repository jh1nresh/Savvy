import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";
import test from "node:test";
import {
  clipListSaveResponse,
  parkOverCapPlacesInReviewInbox,
  planClipListSave,
  UNPLACED_INBOX_MARKER,
} from "./clipListSave.js";
import {
  canDeleteListItem,
  deriveNormalizedPlaceKey,
  enrichListItemRows,
  formatListRow,
  formatPublicListPreview,
  listItemPayloadToPlaceCandidate,
  listItemVoteSummary,
  normalizeListCloneInput,
  normalizeListItemId,
  normalizeListVoteInput,
} from "./listContracts.js";

test("deriveNormalizedPlaceKey matches same google_place_id across different URLs/casing and falls back to normalized name + rounded coords", () => {
  // Same Google Place ID across different social sources and casing
  const keyGoogleA = deriveNormalizedPlaceKey({
    title: "阿城鵝肉",
    googlePlaceId: "ChIJN1t_tDeuEmsRUsoyG83frY4",
    sourceURL: "https://www.instagram.com/reel/aaa/",
    latitude: 25.0581,
    longitude: 121.5305,
  });
  const keyGoogleB = deriveNormalizedPlaceKey({
    name: "A-Cheng Goose",
    google_place_id: "chijn1t_tdeuemsrusoyg83fry4",
    source_url: "https://www.xiaohongshu.com/explore/bbb",
    latitude: 25.0582,
    longitude: 121.5304,
  });
  assert.equal(keyGoogleA, "gpid:chijn1t_tdeuemsrusoyg83fry4");
  assert.equal(keyGoogleA, keyGoogleB);

  // Promoted Google Place ID from sourceID / extraPlaceIds
  assert.equal(
    deriveNormalizedPlaceKey({ title: "Kato", sourceID: "ChIJ_KATO_LA" }),
    "gpid:chij_kato_la",
  );

  // Fallback normalized name + 3-decimal rounded coordinates across different source URLs
  const fallbackA = deriveNormalizedPlaceKey({
    title: "Café  Fika! ",
    latitude: 25.05214,
    longitude: 121.53411,
    sourceURL: "https://www.instagram.com/p/111/",
  });
  const fallbackB = deriveNormalizedPlaceKey({
    name: "cafe fika",
    lat: 25.05242,
    lng: 121.53389,
    source_url: "https://www.threads.net/@foo/post/222",
  });
  assert.equal(fallbackA, "loc:cafe fika|25.052|121.534");
  assert.equal(fallbackA, fallbackB);

  // Two distinct branches of same chain at different coordinates must NOT collide
  const branch1 = deriveNormalizedPlaceKey({
    name: "鼎泰豐",
    latitude: 25.0332,
    longitude: 121.5298,
  });
  const branch2 = deriveNormalizedPlaceKey({
    name: "鼎泰豐",
    latitude: 25.0338,
    longitude: 121.5645,
  });
  assert.notEqual(branch1, branch2);

  // Negative-zero coordinate rounding normalizes cleanly (-0.0001 and +0.0001 -> 0.000)
  assert.equal(
    deriveNormalizedPlaceKey({ name: "Equator Cafe", latitude: -0.0001, longitude: 121.5 }),
    deriveNormalizedPlaceKey({ name: "Equator Cafe", latitude: 0.0001, longitude: 121.5 }),
  );

  // Invalid / zero coordinates fall back to address or null
  assert.equal(
    deriveNormalizedPlaceKey({ name: "Hidden Bar", latitude: 0, longitude: 0, address: "No. 10 Lane 5" }),
    "addr:hidden bar|no 10 lane 5",
  );
  assert.equal(deriveNormalizedPlaceKey({ name: "No Coords No Address" }), null);
});

test("overlap detection counts distinct member user_ids only: single user saving twice never inflates overlapCount", () => {
  const listRow = {
    id: "550e8400-e29b-41d4-a716-446655440000",
    title: "Taipei Weekend",
    note: null,
    owner_id: "did:privy:alice",
    viewer_role: "owner",
    created_at: "2026-08-20T00:00:00Z",
    updated_at: "2026-08-20T01:00:00Z",
    items: [
      // Alice adds Shop A twice (different URLs, same google_place_id) -> overlapCount MUST remain 1!
      {
        id: "11111111-1111-4111-8111-111111111111",
        payload: { title: "Fika Fika", googlePlaceId: "ChIJ_FIKA", sourceURL: "https://instagram.com/p/1" },
        added_by: "did:privy:alice",
        normalized_place_key: "gpid:chij_fika",
        vote_count: 2,
        viewer_voted: true,
        created_at: "2026-08-20T00:01:00Z",
      },
      {
        id: "22222222-2222-4222-8222-222222222222",
        payload: { title: "Fika Fika Cafe", googlePlaceId: "ChIJ_FIKA", sourceURL: "https://threads.net/p/2" },
        added_by: "did:privy:alice",
        normalized_place_key: "gpid:chij_fika",
        vote_count: 0,
        viewer_voted: false,
        created_at: "2026-08-20T00:02:00Z",
      },
      // Alice and Bob both add Shop B via fallback name + rounded coords (legacy null normalized_place_key!)
      {
        id: "33333333-3333-4333-8333-333333333333",
        payload: { title: "阿城鵝肉", latitude: 25.0581, longitude: 121.5301 },
        added_by: "did:privy:alice",
        normalized_place_key: null,
        vote_count: 1,
        viewer_voted: false,
        created_at: "2026-08-20T00:03:00Z",
      },
      {
        id: "44444444-4444-4444-8444-444444444444",
        payload: { name: "阿城鵝肉", latitude: 25.0583, longitude: 121.5304 },
        added_by: "did:privy:bob",
        normalized_place_key: null,
        vote_count: 3,
        viewer_voted: true,
        created_at: "2026-08-20T00:04:00Z",
      },
    ],
  };

  const formatted = formatListRow(listRow);
  const items = formatted.items as Array<Record<string, unknown>>;
  assert.equal(items.length, 4);

  // Shop A added twice by Alice -> overlapCount === 1, isOverlapping === false
  assert.equal(items[0].normalizedPlaceKey, "gpid:chij_fika");
  assert.equal(items[0].overlapCount, 1);
  assert.deepEqual(items[0].coSaverUserIds, ["did:privy:alice"]);
  assert.equal(items[0].isOverlapping, false);
  assert.equal(items[0].voteCount, 2);
  assert.equal(items[0].viewerVoted, true);

  assert.equal(items[1].overlapCount, 1);
  assert.equal(items[1].isOverlapping, false);

  // Shop B added by Alice AND Bob -> overlapCount === 2, isOverlapping === true
  assert.equal(items[2].normalizedPlaceKey, "loc:阿城鵝肉|25.058|121.530");
  assert.equal(items[2].overlapCount, 2);
  assert.deepEqual(items[2].coSaverUserIds, ["did:privy:alice", "did:privy:bob"]);
  assert.equal(items[2].isOverlapping, true);
  assert.equal(items[3].overlapCount, 2);
  assert.equal(items[3].isOverlapping, true);
  assert.equal(items[3].voteCount, 3);
  assert.equal(items[3].viewerVoted, true);
});

test("public shared preview exposes overlapCount and voteCount without leaking member user IDs", () => {
  const preview = formatPublicListPreview({
    id: "550e8400-e29b-41d4-a716-446655440000",
    title: "Tokyo",
    note: null,
    viewer_role: "viewer",
    created_at: "2026-08-20T00:00:00Z",
    updated_at: "2026-08-20T00:00:00Z",
    items: [
      {
        id: "11111111-1111-4111-8111-111111111111",
        payload: { title: "Kikanbo", googlePlaceId: "ChIJ_KIKANBO" },
        normalized_place_key: "gpid:chij_kikanbo",
        overlap_count: 2,
        vote_count: 5,
        added_by: "did:privy:secret-member",
      },
    ],
  });
  const list = preview.list as Record<string, unknown>;
  const item = (list.items as Array<Record<string, unknown>>)[0];
  assert.equal(item.normalizedPlaceKey, "gpid:chij_kikanbo");
  assert.equal(item.overlapCount, 2);
  assert.equal(item.isOverlapping, true);
  assert.equal(item.voteCount, 5);
  assert.equal(item.viewerVoted, false);
  assert.deepEqual(item.coSaverUserIds, []);
  assert.equal(JSON.stringify(preview).includes("secret-member"), false);
});

test("property invariant + hot-path benchmark: overlap enrichment obeys distinct-saver invariants and stays fast at 200 items", () => {
  const users = ["did:privy:u1", "did:privy:u2", "did:privy:u3", "did:privy:u4"];
  const rawItems: Array<Record<string, unknown>> = [];
  for (let i = 0; i < 200; i += 1) {
    const placeBucket = i % 40;
    const user = users[i % users.length];
    rawItems.push({
      id: `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`,
      payload: placeBucket % 2 === 0
        ? { title: `Shop ${placeBucket}`, googlePlaceId: `ChIJ_BUCKET_${placeBucket}` }
        : { title: `Café ${placeBucket}`, latitude: 25.0 + placeBucket * 0.01, longitude: 121.5 },
      added_by: user,
      normalized_place_key: null,
      vote_count: i % 5,
      viewer_voted: i % 3 === 0,
      created_at: "2026-08-20T00:00:00Z",
    });
  }

  const start = performance.now();
  const enriched = enrichListItemRows(rawItems);
  const elapsedMs = performance.now() - start;

  assert.equal(enriched.length, 200);
  assert.ok(elapsedMs < 100, `200-item overlap enrichment took ${elapsedMs.toFixed(2)}ms (expected <100ms)`);

  // Verify invariants on every item
  for (const item of enriched) {
    const coSavers = item.coSaverUserIds as string[];
    const unique = new Set(coSavers);
    assert.equal(coSavers.length, unique.size, "coSaverUserIds must be deduplicated");
    assert.equal(item.overlapCount, unique.size, "overlapCount must equal distinct co-saver count");
    assert.equal(item.isOverlapping, (item.overlapCount as number) >= 2);
  }

  // Adding 5 duplicate rows by an existing saver never increases overlapCount for that key
  const bucket0Before = enriched[0].overlapCount as number;
  const withSelfDups = enrichListItemRows([
    ...rawItems,
    ...Array.from({ length: 5 }, (_, k) => ({
      id: `10000000-0000-4000-8000-${String(k).padStart(12, "0")}`,
      payload: { title: "Shop 0", googlePlaceId: "ChIJ_BUCKET_0" },
      added_by: "did:privy:u1",
      normalized_place_key: null,
      vote_count: 0,
      viewer_voted: false,
      created_at: "2026-08-20T00:00:00Z",
    })),
  ]);
  assert.equal(withSelfDups[0].overlapCount, bucket0Before);
});

test("item deletion authorization allows list owner and item adder, rejects other editors, viewers, and non-members", () => {
  assert.equal(canDeleteListItem({ viewerRole: "owner", viewerUserId: "alice", itemAddedBy: "bob" }), true);
  assert.equal(canDeleteListItem({ viewerRole: "owner", viewerUserId: "alice", itemAddedBy: null }), true);
  assert.equal(canDeleteListItem({ viewerRole: "editor", viewerUserId: "bob", itemAddedBy: "bob" }), true);
  assert.equal(canDeleteListItem({ viewerRole: "editor", viewerUserId: "bob", itemAddedBy: "alice" }), false);
  assert.equal(canDeleteListItem({ viewerRole: "viewer", viewerUserId: "carol", itemAddedBy: "alice" }), false);
  assert.equal(canDeleteListItem({ viewerRole: null, viewerUserId: "bob", itemAddedBy: "bob" }), false);
});

test("vote idempotency, toggle, and normalizers work cleanly", async () => {
  const listId = "550e8400-e29b-41d4-a716-446655440000";
  const itemId = "11111111-1111-4111-8111-111111111111";

  assert.deepEqual(normalizeListVoteInput({}), { toggle: false });
  assert.deepEqual(normalizeListVoteInput({ toggle: true }), { toggle: true });
  assert.throws(() => normalizeListVoteInput({ toggle: "yes" }), /toggle must be a boolean/);
  assert.equal(normalizeListItemId(itemId.toUpperCase()), itemId);
  assert.equal(normalizeListItemId("bad-id"), null);

  // In-memory vote table verifying idempotent add/remove across multiple members
  const votes = new Set<string>();
  const voteKey = (userId: string) => `${itemId}:${userId}`;
  const query = async (_sql: string, values: readonly unknown[]) => {
    const viewerId = String(values[2]);
    return {
      rows: [{
        vote_count: votes.size,
        viewer_voted: votes.has(voteKey(viewerId)),
      }],
    };
  };

  // Alice votes twice -> idempotent count = 1
  votes.add(voteKey("alice"));
  votes.add(voteKey("alice"));
  assert.deepEqual(await listItemVoteSummary(listId, itemId, "alice", query), {
    listId,
    itemId,
    voteCount: 1,
    viewerVoted: true,
  });

  // Bob votes -> count = 2
  votes.add(voteKey("bob"));
  assert.deepEqual(await listItemVoteSummary(listId, itemId, "bob", query), {
    listId,
    itemId,
    voteCount: 2,
    viewerVoted: true,
  });

  // Alice unvotes twice -> idempotent count = 1, viewerVoted = false
  votes.delete(voteKey("alice"));
  votes.delete(voteKey("alice"));
  assert.deepEqual(await listItemVoteSummary(listId, itemId, "alice", query), {
    listId,
    itemId,
    voteCount: 1,
    viewerVoted: false,
  });
});

test("clone-to-my-map payload conversion and 15-place free cap enforcement via planClipListSave", () => {
  assert.deepEqual(normalizeListCloneInput({}), {});
  assert.deepEqual(
    normalizeListCloneInput({
      itemIds: [
        "11111111-1111-4111-8111-111111111111",
        "11111111-1111-4111-8111-111111111111",
      ],
    }),
    { itemIds: ["11111111-1111-4111-8111-111111111111"] },
  );
  assert.throws(() => normalizeListCloneInput({ item_ids: [] }), /must not be empty/);
  assert.throws(() => normalizeListCloneInput({ item_ids: ["not-a-uuid"] }), /valid UUIDs/);

  const payloads = [
    {
      title: "Already Saved Cafe",
      subtitle: "Taipei",
      latitude: 25.033,
      longitude: 121.564,
      googlePlaceId: "ChIJ_EXISTING",
      photoURLs: ["https://example.com/1.jpg"],
      addedByDisplayName: "Bob",
    },
    {
      title: "New Ramen 1",
      subtitle: "Taipei",
      latitude: 25.041,
      longitude: 121.551,
      googlePlaceId: "ChIJ_NEW_1",
    },
    {
      title: "New Ramen 2",
      subtitle: "Taipei",
      latitude: 25.045,
      longitude: 121.552,
      googlePlaceId: "ChIJ_NEW_2",
    },
    {
      title: "Over Cap Ramen 3",
      subtitle: "Taipei",
      latitude: 25.049,
      longitude: 121.553,
      googlePlaceId: "ChIJ_NEW_3",
    },
  ];
  const candidates = payloads.map((payload) => listItemPayloadToPlaceCandidate(payload)).filter((p): p is Record<string, unknown> => p !== null);
  assert.equal(candidates.length, 4);
  assert.equal(candidates[0].name, "Already Saved Cafe");
  assert.equal(candidates[0].google_place_id, "ChIJ_EXISTING");
  assert.equal(candidates[0].recommender, "Bob");

  // Free user at 13/15 saved places: 1 already saved, 2 fit in cap, 1 over_cap
  const freePlan = planClipListSave({
    items: candidates,
    existingIdentities: ["g:chij_existing"],
    savedPlaceCount: 13,
  });
  assert.equal(freePlan.alreadySaved, 1);
  assert.equal(freePlan.newlySaved, 2);
  assert.equal(freePlan.overCap, 1);
  assert.equal(freePlan.remaining, 0);
  assert.equal(freePlan.limit, 15);

  // Pro user (savedPlaceCount: undefined) imports all 3 novel places with zero over_cap
  const proPlan = planClipListSave({
    items: candidates,
    existingIdentities: ["g:chij_existing"],
    savedPlaceCount: undefined,
  });
  assert.equal(proPlan.alreadySaved, 1);
  assert.equal(proPlan.newlySaved, 3);
  assert.equal(proPlan.overCap, 0);
  assert.equal(proPlan.limit, null);
});

test("server routes and SQL migration enforce membership 403 rejection, item deletion ACL, and clone-to-my-map", () => {
  const serverSource = readFileSync(new URL("../src/server.ts", import.meta.url), "utf8");
  const authGate = serverSource.indexOf("const userId = await resolveUserId(request);");
  assert.ok(authGate > 0);
  assert.ok(
    serverSource.indexOf('segments.length === 5 && segments[2] === "items" && segments[4] === "vote"') > authGate,
    "vote route must be registered after resolveUserId",
  );

  const voteHandler = serverSource.slice(
    serverSource.indexOf("async function handleListItemVote"),
    serverSource.indexOf("async function handleLists"),
  );
  assert.match(voteHandler, /if \(!role\) return sendJson\(response, \{ error: "You must be a member of this list to vote" \}, 403\)/);
  assert.match(voteHandler, /on conflict \(list_item_id, user_id\) do nothing/);
  assert.match(voteHandler, /delete from list_item_votes where list_id = \$1 and list_item_id = \$2 and user_id = \$3/);

  const listsHandler = serverSource.slice(
    serverSource.indexOf("async function handleLists"),
    serverSource.indexOf("async function handleListJoins"),
  );
  assert.match(listsHandler, /request\.method === "DELETE" && listId && sub === "items" && subId/);
  assert.match(listsHandler, /canDeleteListItem\(\{/);
  assert.match(listsHandler, /Only the list owner or item author can delete this item/);
  assert.match(listsHandler, /sub === "clone-to-my-map"/);
  assert.match(
    listsHandler,
    /saveClipListPlaces\(\s*response,\s*userId,\s*candidates,\s*\{ listId \},\s*\{ parkOverCap: true, listId \},\s*\)/,
  );
  const clipSaveHandler = serverSource.slice(
    serverSource.indexOf("async function saveClipListPlaces"),
    serverSource.indexOf("function providerCoordinateFieldError"),
  );
  assert.match(clipSaveHandler, /parkOverCapPlacesInReviewInbox/);
  assert.match(clipSaveHandler, /plan\.overCapItems\.length > 0/);

  const migration = readFileSync(
    new URL("../../supabase/migrations/20260820020000_collaborative_list_overlap_and_votes.sql", import.meta.url),
    "utf8",
  );
  assert.match(migration, /add column if not exists normalized_place_key text/i);
  assert.match(migration, /create table if not exists public\.list_item_votes/i);
  assert.match(migration, /primary key \(list_item_id, user_id\)/i);
  assert.match(migration, /alter table public\.list_item_votes enable row level security/i);
});

test("overlord hardening canonicalizes antimeridian ±180, guards control-char place IDs, and keeps pre-sorted coSaverUserIds isolated", () => {
  // Antimeridian ±180 and -0/+0 canonicalization
  const eastAnti = deriveNormalizedPlaceKey({ name: "Fiji Cove", latitude: -16.8, longitude: 179.9999 });
  const westAnti = deriveNormalizedPlaceKey({ name: "Fiji Cove", latitude: -16.8, longitude: -179.9999 });
  assert.equal(eastAnti, "loc:fiji cove|-16.800|180.000");
  assert.equal(eastAnti, westAnti);
  assert.equal(
    deriveNormalizedPlaceKey({ name: "Fiji Cove", latitude: -16.8, longitude: 180 }),
    deriveNormalizedPlaceKey({ name: "Fiji Cove", latitude: -16.8, longitude: -180 }),
  );
  assert.equal(
    deriveNormalizedPlaceKey({ name: "Equator Cafe", latitude: -0.0001, longitude: 0.0001 }),
    "loc:equator cafe|0.000|0.000",
  );

  // Hostile google_place_id or provider_place_id with control chars/whitespace/oversized length falls through safely
  assert.equal(
    deriveNormalizedPlaceKey({
      google_place_id: "ChIJ\u0000evil\r\n",
      name: "Clean Ramen",
      latitude: 25.033,
      longitude: 121.565,
    }),
    "loc:clean ramen|25.033|121.565",
  );
  assert.equal(
    deriveNormalizedPlaceKey({
      location_provider: "apple\tmaps",
      provider_place_id: "id-1",
      name: "Clean Ramen",
      latitude: 25.033,
      longitude: 121.565,
    }),
    "loc:clean ramen|25.033|121.565",
  );

  // Pre-sorted overlap cache returns independent array copies per enriched item
  const sharedPayload = { name: "Shared Ramen", latitude: 25.033, longitude: 121.565 };
  const enriched = enrichListItemRows([
    { id: "1", payload: sharedPayload, added_by: "user-b", created_at: "2026-12-14T00:00:00Z" },
    { id: "2", payload: sharedPayload, added_by: "user-a", created_at: "2026-12-14T00:01:00Z" },
  ]);
  assert.deepEqual(enriched[0].coSaverUserIds, ["user-a", "user-b"]);
  assert.deepEqual(enriched[1].coSaverUserIds, ["user-a", "user-b"]);
  assert.notEqual(enriched[0].coSaverUserIds, enriched[1].coSaverUserIds);
});

test("clone-to-my-map parks over-cap places in caller Review / Unplaced inbox without dropping or duplicating", async () => {
  const captures: Array<{
    id: string;
    user_id: string;
    source_type: string;
    title: string;
    raw_text: string;
    status: string;
  }> = [];
  const candidates: Array<{
    id: string;
    capture_id: string;
    name: string;
    address: string;
    city: string;
    latitude: number | null;
    longitude: number | null;
    evidence: Array<Record<string, unknown>>;
    confidence: number;
    missing_info: string[];
    status: string;
  }> = [];
  const placeWrites: string[] = [];

  const mockClient = {
    async query(sql: string, values: unknown[] = []) {
      if (/\binsert\s+into\s+places\b/i.test(sql)) {
        placeWrites.push(sql);
        throw new Error("Over-cap parking must never insert into places");
      }
      if (sql.includes("/* clip-list-save:existing-parked-candidates */")) {
        const [userId, marker] = values as [string, string];
        const ownedCaptures = new Set(
          captures.filter((c) => c.user_id === userId).map((c) => c.id),
        );
        const rows = candidates.filter(
          (pc) =>
            ownedCaptures.has(pc.capture_id)
            && pc.status === "review"
            && pc.missing_info.includes(marker),
        );
        return { rows: rows.map((row) => ({ ...row })) };
      }
      if (sql.includes("/* clip-list-save:park-capture */")) {
        const [userId, title, rawText] = values as [string, string, string];
        const row = {
          id: randomUUID(),
          user_id: userId,
          source_type: "manual",
          title,
          raw_text: rawText,
          status: "review",
        };
        captures.push(row);
        return { rows: [{ id: row.id }] };
      }
      if (sql.includes("/* clip-list-save:park-candidate */")) {
        const [
          captureId,
          name,
          address,
          city,
          latitude,
          longitude,
          serializedEvidence,
          confidence,
          missingInfo,
        ] = values as [
          string,
          string,
          string,
          string,
          number | null,
          number | null,
          string,
          number,
          string[],
        ];
        const row = {
          id: randomUUID(),
          capture_id: captureId,
          name,
          address,
          city,
          latitude,
          longitude,
          evidence: JSON.parse(serializedEvidence) as Array<Record<string, unknown>>,
          confidence,
          missing_info: [...missingInfo],
          status: "review",
        };
        candidates.push(row);
        return { rows: [{ ...row }] };
      }
      throw new Error(`Unexpected SQL in park test: ${sql}`);
    },
  };

  // Free user at 14/15 clones 3 novel places (1 fits cap, 2 are over_cap) + 1 already-saved
  const listItems = [
    listItemPayloadToPlaceCandidate({
      title: "Already Saved",
      address: "0 Main St",
      latitude: 25.01,
      longitude: 121.51,
      googlePlaceId: "ChIJ_EXISTING",
    }),
    listItemPayloadToPlaceCandidate({
      title: "Place One (Fits Cap)",
      address: "1 Main St",
      latitude: 25.02,
      longitude: 121.52,
      googlePlaceId: "ChIJ_FITS_15TH",
    }),
    listItemPayloadToPlaceCandidate({
      title: "Place Two (Over Cap)",
      address: "2 Main St",
      latitude: 25.03,
      longitude: 121.53,
      googlePlaceId: "ChIJ_OVER_1",
      sourceURL: "https://www.instagram.com/reel/over1/",
      note: "Must try pork rice",
    }),
    listItemPayloadToPlaceCandidate({
      title: "Place Three (Over Cap GCJ-02)",
      address: "Shanghai Road 88",
      latitude: 31.2304,
      longitude: 121.4737,
      coordinate_system: "GCJ-02",
      location_provider: "amap",
      provider_place_id: "B00155AMAP",
      provider_map_url: "https://uri.amap.com/marker?position=121.4737,31.2304",
    }),
  ].filter((item): item is Record<string, unknown> => item !== null);

  const plan = planClipListSave({
    items: listItems,
    existingIdentities: ["g:chij_existing"],
    savedPlaceCount: 14,
  });
  assert.equal(plan.newlySaved, 1);
  assert.equal(plan.alreadySaved, 1);
  assert.equal(plan.overCap, 2);
  assert.equal(plan.overCapItems.length, 2);
  assert.equal(plan.toInsert[0]?.name, "Place One (Fits Cap)");
  assert.deepEqual(
    plan.overCapItems.map((item) => item.name),
    ["Place Two (Over Cap)", "Place Three (Over Cap GCJ-02)"],
  );

  // Over-cap count in response stays accurate
  const responseBody = clipListSaveResponse(plan, [{ ...plan.toInsert[0], id: randomUUID() }]);
  assert.equal(responseBody.newly_saved, 1);
  assert.equal(responseBody.over_cap, 2);

  // Park the 2 overflow items in caller's Review / Unplaced inbox
  const listId = randomUUID();
  const parked = await parkOverCapPlacesInReviewInbox(
    mockClient,
    "did:privy:free-user",
    plan.overCapItems,
    { listId },
  );
  assert.equal(parked.length, 2);
  assert.equal(captures.length, 1, "one review capture created for the overflow batch");
  assert.equal(captures[0]?.user_id, "did:privy:free-user");
  assert.equal(candidates.length, 2, "both over-cap places persisted as place_candidates");
  assert.equal(placeWrites.length, 0);

  // Verify WGS84 over-cap candidate preserves coordinates, google_place_id, and Unplaced inbox marker
  const parkedWgs = candidates.find((c) => c.name === "Place Two (Over Cap)");
  assert.ok(parkedWgs);
  assert.equal(parkedWgs.status, "review");
  assert.deepEqual(parkedWgs.missing_info, [UNPLACED_INBOX_MARKER]);
  assert.equal(parkedWgs.latitude, 25.03);
  assert.equal(parkedWgs.longitude, 121.53);
  assert.ok(
    parkedWgs.evidence.some((e) => e.google_place_id === "ChIJ_OVER_1"),
    "google_place_id must be preserved in structured evidence for iOS restore",
  );
  assert.ok(
    parkedWgs.evidence.some((e) => e.text === "Source URL: https://www.instagram.com/reel/over1/"),
  );

  // Verify GCJ-02 over-cap candidate preserves Amap provider evidence without leaking GCJ-02 as WGS84
  const parkedGcj = candidates.find((c) => c.name === "Place Three (Over Cap GCJ-02)");
  assert.ok(parkedGcj);
  assert.equal(parkedGcj.status, "review");
  assert.deepEqual(parkedGcj.missing_info, [UNPLACED_INBOX_MARKER]);
  assert.equal(parkedGcj.latitude, null);
  assert.equal(parkedGcj.longitude, null);
  assert.ok(parkedGcj.evidence.some((e) => e.text === "Amap POI id: B00155AMAP"));
  assert.ok(
    parkedGcj.evidence.some((e) => e.text === "Provider map URL: https://uri.amap.com/marker?position=121.4737,31.2304"),
  );

  // Re-cloning while still at cap reuses existing Review / Unplaced inbox records instead of duplicating
  const parkedAgain = await parkOverCapPlacesInReviewInbox(
    mockClient,
    "did:privy:free-user",
    plan.overCapItems,
    { listId },
  );
  assert.equal(parkedAgain.length, 2);
  assert.equal(candidates.length, 2, "repeat over-cap clone must not duplicate review inbox candidates");
  assert.deepEqual(
    parkedAgain.map((p) => p.id),
    parked.map((p) => p.id),
  );
});

test("public shared preview counts pre-migration null normalized_place_key items alongside newly saved items without leaking member IDs", () => {
  const preview = formatPublicListPreview({
    id: "550e8400-e29b-41d4-a716-446655440000",
    title: "Legacy + New Overlap",
    note: null,
    viewer_role: "viewer",
    created_at: "2026-08-20T00:00:00Z",
    updated_at: "2026-08-20T00:00:00Z",
    items: [
      {
        id: "11111111-1111-4111-8111-111111111111",
        payload: { title: "Afuri", googlePlaceId: "ChIJ_AFURI" },
        normalized_place_key: null,
        saver_slot: 1,
        overlap_count: 0,
        vote_count: 2,
      },
      {
        id: "22222222-2222-4222-8222-222222222222",
        payload: { title: "Afuri", googlePlaceId: "ChIJ_AFURI" },
        normalized_place_key: "gpid:chij_afuri",
        saver_slot: 2,
        overlap_count: 1,
        vote_count: 0,
      },
      {
        id: "33333333-3333-4333-8333-333333333333",
        payload: { title: "Kato", latitude: 34.035, longitude: -118.238 },
        normalized_place_key: null,
        saver_slot: 1,
        overlap_count: 0,
        vote_count: 0,
      },
      {
        id: "44444444-4444-4444-8444-444444444444",
        payload: { title: "Kato", latitude: 34.035, longitude: -118.238 },
        normalized_place_key: null,
        saver_slot: 1,
        overlap_count: 0,
        vote_count: 0,
      },
    ],
  });
  const list = preview.list as Record<string, unknown>;
  const items = list.items as Array<Record<string, unknown>>;
  assert.equal(items.length, 4);
  // Pre-migration item + newly added item by two distinct savers -> overlapCount === 2 on both
  assert.equal(items[0].normalizedPlaceKey, "gpid:chij_afuri");
  assert.equal(items[0].overlapCount, 2);
  assert.equal(items[0].isOverlapping, true);
  assert.equal(items[1].overlapCount, 2);
  assert.equal(items[1].isOverlapping, true);
  // Same member saving legacy item twice -> overlapCount === 1, not overlapping
  assert.equal(items[2].normalizedPlaceKey, "loc:kato|34.035|-118.238");
  assert.equal(items[2].overlapCount, 1);
  assert.equal(items[2].isOverlapping, false);
  assert.equal(items[3].overlapCount, 1);
  assert.equal(items[3].isOverlapping, false);
  // No saver_slot or user IDs leak in public response
  assert.equal(JSON.stringify(preview).includes("saver_slot"), false);
  assert.equal(JSON.stringify(preview).includes("saverSlot"), false);

  // Accented legacy item (NULL normalized_place_key) matches newly written NFKD key
  const accentedPreview = formatPublicListPreview({
    id: "550e8400-e29b-41d4-a716-446655440001",
    title: "Accented Legacy Overlap",
    note: null,
    viewer_role: "viewer",
    created_at: "2026-08-20T00:00:00Z",
    updated_at: "2026-08-20T00:00:00Z",
    items: [
      {
        id: "55555555-5555-4555-8555-555555555555",
        payload: { title: "Café Fika", latitude: 35.67, longitude: 139.71 },
        normalized_place_key: null,
        saver_slot: 1,
        overlap_count: 0,
        vote_count: 0,
      },
      {
        id: "66666666-6666-4666-8666-666666666666",
        payload: { title: "Café Fika", latitude: 35.67, longitude: 139.71 },
        normalized_place_key: "loc:cafe fika|35.670|139.710",
        saver_slot: 2,
        overlap_count: 1,
        vote_count: 0,
      },
    ],
  });
  const accentedItems = ((accentedPreview.list as Record<string, unknown>).items) as Array<Record<string, unknown>>;
  assert.equal(accentedItems[0].normalizedPlaceKey, "loc:cafe fika|35.670|139.710");
  assert.equal(accentedItems[0].overlapCount, 2);
  assert.equal(accentedItems[0].isOverlapping, true);
  assert.equal(accentedItems[1].overlapCount, 2);
  assert.equal(accentedItems[1].isOverlapping, true);
});

test("listItemPayloadToPlaceCandidate preserves or reconstructs Amap provider_place_id for Swift SaveListItem GCJ-02 payloads", () => {
  const swiftGcjPayload = {
    id: "77777777-7777-4777-8777-777777777777",
    source: "savedPlace",
    sourceID: "88888888-8888-4888-8888-888888888888",
    title: "兰心餐厅",
    subtitle: "上海市黄浦区进贤路130号",
    latitude: 31.224361,
    longitude: 121.445512,
    category: "food",
    coordinateSystem: "GCJ-02",
    locationProvider: "amap",
    providerMapUrl: "https://uri.amap.com/marker?position=121.445512,31.224361",
  };

  // 1. Authoritative provider_place_id recovered via DB join on source places row
  const withDbSource = listItemPayloadToPlaceCandidate(swiftGcjPayload, {
    sourceProviderPlaceId: "B00155AMAP",
  });
  assert.ok(withDbSource);
  assert.equal(withDbSource.coordinate_system, "GCJ-02");
  assert.equal(withDbSource.location_provider, "amap");
  assert.equal(withDbSource.provider_place_id, "B00155AMAP");
  assert.equal(withDbSource.provider_map_url, "https://uri.amap.com/marker?position=121.445512,31.224361");

  // 2. Deterministic fallback when source places row was deleted
  const withoutDbSource = listItemPayloadToPlaceCandidate(swiftGcjPayload);
  assert.ok(withoutDbSource);
  assert.equal(withoutDbSource.coordinate_system, "GCJ-02");
  assert.equal(withoutDbSource.location_provider, "amap");
  assert.equal(withoutDbSource.provider_place_id, "amap-list:88888888-8888-4888-8888-888888888888");
  assert.equal(withoutDbSource.provider_map_url, "https://uri.amap.com/marker?position=121.445512,31.224361");

  // 3. Invalid GCJ-02 payload without valid uri.amap.com map URL still does NOT get a forged provider_place_id
  const invalidGcj = listItemPayloadToPlaceCandidate({
    ...swiftGcjPayload,
    providerMapUrl: undefined,
  });
  assert.ok(invalidGcj);
  assert.equal(invalidGcj.provider_place_id, undefined);
});
