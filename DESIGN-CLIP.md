# Savvy App Clip Design

Handoff, privacy, and size contract for `SAVEClip` (**Pure Edits Monochrome Light**; visual tokens live in `SAV-EClip/ClipDoodleTheme.swift` as `ClipEditsPalette`; static boundaries enforced in `Tests/ci/test_agent_contracts.py`).

## Surface & Photo Rules

- Full-page shared place (or vertically paged list) with no map, tab bar, or footnote.
- Show only the sharer's own public photo or SF Symbol category medallion; hide Apple Maps or fall back to address search without coordinates.

## Handoff State Boundary

**Pending in Clip → full App sign-in → explicit confirmation → saved place.** An Apple ID is never a Privy session or saved-place owner.

- Place or “Save all N” writes a deduplicated list-order snapshot to `pendingShare` in App Group `group.com.wanderly.app` (not `group.com.wanderly.app.shared`). Nothing becomes a Map Stamp on this tap.
- Open the full App if installed; else show “Ready to confirm in Savvy” + install action, presenting `SKOverlay` only after install action and successful journaling. Failed journaling shows Retry; failed app open retains the journal.
- Full App shows the exact snapshotted place/list (never substituting a changed live list) and requires a fresh “Confirm save” tap. Closing preview or signing in never confirms. Session changes cancel stale writes; sign-out/switch clears prior handoff; first login preserves an unowned journal.
- Show success only after backend confirmation. On cap refusal, preserve the pending journal and the current Unplaced/paywall recovery; never report partial results as completed. Confirmed save clears only the unchanged matching journal.

## Paging & Size Ceiling

- Vertically paged list shows the swipe hint on page 1 only (`SL6`, persisted via `clipListSwipeHintDismissed`), honoring Reduce Motion; legacy `LS4` / `19b` flows are superseded by pending confirmation in the full App.
- Uncompressed thinned App Clip ceiling: **15 MB** (verified by `Tests/ci/test_agent_contracts.py`).
