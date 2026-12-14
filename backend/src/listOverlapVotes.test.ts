import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";
import test from "node:test";
import { planClipListSave } from "./clipListSave.js";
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
  const candidates = payloads.map(listItemPayloadToPlaceCandidate).filter((p): p is Record<string, unknown> => p !== null);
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
  assert.match(listsHandler, /saveClipListPlaces\(response, userId, candidates, \{ listId \}\)/);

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
