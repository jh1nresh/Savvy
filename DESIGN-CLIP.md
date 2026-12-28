# Savvy App Clip Design

Handoff, privacy, and size contract for `SAVEClip` (**Pure Edits Monochrome Light**; visual tokens live in `SAV-EClip/ClipDoodleTheme.swift` as `ClipEditsPalette`; static boundaries enforced in `Tests/ci/test_agent_contracts.py`).

## Surface & Photo Rules

- **Native Muted MapKit + Floating Savvy Bottom Sheet** (zero tab bar, zero footnote, zero fabricated prices/hours/time slots — real share payload data and deterministic `CLLocation` straight-line distances only):
  - **Top Half (~48–50%): Editorial `.muted` MapKit Stage (`ClipMapStageView`)**: Uses `MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)` with `pointOfInterestFilter = .excludingAll`, `ChinaCoordinateTransform.mapKitCoordinate(...)`, rounded-square Savvy pins (`#111111` selected frame, numbered top-right badge in list mode, compact capsule label below), and a `[5, 5]` dashed `#111111` route polyline connecting sequential list stops. Coordinate-less shares gracefully fall back to a calm Pure Edits monochrome header (never an empty `(0, 0)` ocean).
  - **Top Floating Chrome**: Light `ClipSharerChip` (`y` strictly inside `[44, 100]`) + `ClipWordmarkPlate` (`• Savvy`) floating cleanly over the map.
  - **Bottom Half (~50–54%): Pure `#FFFFFF` 30pt Rounded Floating Sheet**:
    - **Shared List**: Eyebrow (`sender` + stop count + real straight-line distance when `>= 2` valid coords), bold SF Pro Display list title, compact interactive stop rows synced bi-directionally with map pins, primary solid `#111111` capsule CTA (`Save to my map (N)`) paired with a compact `#F2F2F5` `Directions` capsule (`clip.place.maps`), and a quiet inline `Save just <stop>` action (`clip.list.open`) underneath.
    - **Single Place**: Friend-share / category eyebrow, optional owner photo thumbnail, bold SF Pro Display place name, area/category metadata, rose-accented friend note (`clip.friendNote` + `clip.friendNote.by`), and primary CTA (`clip.place.open`) + `Directions` capsule (`clip.place.maps`).
    - **Accessibility XXXL**: Switches cleanly to a compact `180pt` map + full vertical scroll with generously padded stacked capsules.
- Show only the sharer's own public photo (`ClipOwnedPhotoPolicy`) or SF Symbol category medallion — never Google Places photos; hide Apple Maps or fall back to address search without coordinates.

## Handoff State Boundary

**Pending in Clip → full App sign-in → explicit confirmation → saved place.** An Apple ID is never a Privy session or saved-place owner.

- Place or “Save all N” writes a deduplicated list-order snapshot to `pendingShare` in App Group `group.com.wanderly.app` (not `group.com.wanderly.app.shared`). Nothing becomes a Map Stamp on this tap.
- Open the full App if installed; else present an official Apple half-height bottom sheet over the dimmed/blurred live Map + Sheet preview (`UnevenRoundedRectangle` 32pt continuous top corners, native grabber handle, `#FFFFFF` sheet surface, `ClipWordmarkPlate`, compact place/list summary pill, “Ready to confirm in Savvy”, and install action), presenting `SKOverlay` only after install action and successful journaling. Failed journaling shows Retry; failed app open retains the journal.
- Full App shows the exact snapshotted place/list (never substituting a changed live list) and requires a fresh “Confirm save” tap. Closing preview or signing in never confirms. Session changes cancel stale writes; sign-out/switch clears prior handoff; first login preserves an unowned journal.
- Show success only after backend confirmation. On cap refusal, preserve the pending journal and the current Unplaced/paywall recovery; never report partial results as completed. Confirmed save clears only the unchanged matching journal.

## Paging & Size Ceiling

- Shared list shows the explore/swipe hint on item 1 only (`SL6`, persisted via `clipListSwipeHintDismissed`), honoring Reduce Motion; legacy `LS4` / `19b` flows are superseded by pending confirmation in the full App.
- Uncompressed thinned App Clip ceiling: **15 MB** (verified by `Tests/ci/test_agent_contracts.py`).
