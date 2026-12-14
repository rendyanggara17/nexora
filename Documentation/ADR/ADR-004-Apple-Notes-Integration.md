# ADR-004 — Apple Notes Integration

## Status

Accepted — Phase 4 (local bridge).

## Context

Nexora Notes must bridge Apple Notes to non-Apple devices without replacing
Apple Notes as the source of truth. The architecture forbids reading or writing
Apple's private Notes database directly (§8.4), and notes are private data that
must not be uploaded automatically.

Huawei and Android access needs a web client, but per-device authentication and
pairing do not exist until Phase 5. Any LAN endpoint published before that would
violate §9.4 and §10.3.

## Decision

1. Integrate through native AppleScript automation (`NSAppleScript`), confined to
   a dedicated actor so scripts never run on the main thread.
2. Require the App Sandbox entitlement
   `com.apple.security.automation.apple-events`, the documented exception
   `com.apple.security.temporary-exception.apple-events` scoped to
   `com.apple.notes`, and `NSAppleEventsUsageDescription`. On macOS 26 the
   sandbox denies `appleevent-send com.apple.notes` when only the automation
   entitlement is present, so AppleScript fails with a misleading `-600` before
   macOS can prompt. The macOS Automation permission is requested on the first
   user-initiated sync through `AEDeterminePermissionToAutomateTarget`; the
   exception does not replace that consent.
3. Keep Apple Notes as the source of truth and maintain a local SQLite cache
   (schema v3) for browsing, search, and revision comparison.
4. Never access Apple Notes automatically at launch. Sync is explicit so the app
   does not prompt or block during startup.
5. Detect conflicts by comparing the cached source modification date with the
   current source date. Never overwrite silently. Preserve both the local draft
   and the source snapshot, and require an explicit resolution.
6. Edit notes as plain text converted to simple HTML. Rich formatting is
   preserved while a note is not edited and replaced when it is.
7. Defer the Notes LAN API to Phase 5B and the PWA client to Phase 7, after
   Phase 5 provides device authentication, permissions, and revocation.

## Alternatives considered

- **Direct private database access** — rejected: unsupported, fragile, and
  violates the architecture and privacy rules.
- **JavaScript for Automation (JXA)** — rejected for now: the same Automation
  permission and event model, with more moving parts and no clear benefit over
  AppleScript for this scope.
- **EventKit** — rejected: it does not expose Apple Notes.
- **Shortcuts or manual export/import** — rejected: fragile, user-hostile, and
  not a reliable two-way bridge.
- **Publish the Notes LAN API in Phase 4** — rejected: no per-device
  authentication exists yet.

## Consequences

- The first sync depends on the user granting Automation permission. Denial is
  detected and surfaced with a deep link to System Settings. Ad-hoc Debug builds
  embed the build hash in their code requirement, so macOS may ask again after a
  rebuild; Developer ID signing avoids that.
- The `temporary-exception.apple-events` entitlement is not App Store
  distribution material. It is scoped to Notes only; a future App Store build
  would need an Apple-approved alternative.
- Each sync reads every note body serially. Large libraries are slow until an
  incremental mechanism exists.
- Editing loses rich formatting, tables, images, and attachments.
- The "Recently Deleted" folder is filtered by name, which is locale-sensitive.
- Password-protected notes are skipped.
- Full HTML bodies increase cache size; attachments are not cached.
- Clearing the local cache removes cached notes and folders only; Apple Notes
  and its attachments are untouched.
- Notes remain local-only until Phase 5B (API) and Phase 7 (PWA).
