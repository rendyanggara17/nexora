# Nexora

**Connect your digital world.**

Nexora is a local-first personal ecosystem hub for macOS. One native app unifies
clipboard history, files, Apple Notes, paired devices, a LAN server, a built-in
MQTT broker for home IoT, and local AI. Core data stays on the Mac.

- Platform: macOS 14 or newer (primary host: Mac mini M4 Pro)
- Stack: Swift / SwiftUI, SQLite, Apple frameworks only
- Local AI: Ollama (optional)
- Current release: **0.15.0 build 27**, SQLite schema **v6**

## Documentation

| Document | For | Contents |
|---|---|---|
| [Nexora-Home-Guide.html](Nexora-Home-Guide.html) | Humans | Product guide, status, ESP32 manual, verification, safety |
| [AGENTS.md](AGENTS.md) | AI agents | Short orientation, commands, invariants, gotchas |
| [ARCHITECTURE_FLOW.md](ARCHITECTURE_FLOW.md) | Deep reference | Design decisions, module details, roadmap |
| [CHANGELOG.md](CHANGELOG.md) | History | Versioned changes; also the build version source |
| [Documentation/MQTT-Test-Client.md](Documentation/MQTT-Test-Client.md) | Testing | MQTT client usage, check matrix, results |

## Status

**Phase 9B — Home rooms, scenes, schedules, and PWA Home.**
Phases 1–7A/7B/7C/7D/7E/7G, 5B, 8B (read-only PWA clipboard), and 9A are
complete.

- Modules: Overview, Clip, Files, Notes, Devices, Home, AI, Display, Stock, Settings.
- Notes lists cached Apple Notes in a date timeline (Today, Yesterday, previous
  windows, then months) and can render the cached HTML read-only in a single,
  sandboxed web view that exists only while the preview is open. Apple Notes
  markup is normalized first, so the duplicate title is dropped, heading runs
  stay on one line, and tables scroll instead of clipping. Editing stays plain
  text, and Apple Notes remains the source of truth.
- Files shows an inline Quick Look preview for the selected file and a clear
  placeholder for cloud-only entries that are not on disk yet.
- Home runs a Swift MQTT 3.1.1 broker on TLS port `8883`, LAN/loopback only,
  with per-node tokens, strict `nexora/<nodeID>/` ACLs, retained state, LWT,
  keep-alive, and QoS 0/1. No Mosquitto or Node-RED required.
- Home now has rooms/zones, multi-endpoint scenes, and weekday schedules, plus
  a PWA Home tab in the LAN browser client.
- PWA Home uses `homeRead` for state and `homeControl` for commands and scenes.
- The LAN PWA has a read-only Clipboard tab gated by `.clipboard`: search the
  history, read the text, copy it into the browser device, or send an existing
  item back to the Mac pasteboard. Clients cannot create new history entries,
  and image attachments stay on the Mac.
- The LAN PWA also has a read-only **Stock** tab gated by `.stock`: pick a
  watchlist, switch between 1D/1M/6M/YTD/1Y, and tap a symbol for an inline SVG
  chart. Quotes come from the Mac's five-minute cache; browsers cannot edit the
  watchlist or send orders.
- Display changes monitor resolution from 4K presets (3840 × 2160 down to
  2304 × 1296 points) and adds two gamma effects: a warm night filter and an
  iOS-style reduce white point that also serves as dim. Both share one ~12 KB
  table per screen, so there is no overlay window, no click interception, and
  screenshots keep their original colors. A **menu bar panel** exposes the
  sliders, resolution, and reset without opening the window; Nexora stays
  resident after the main window closes. Everything is restored on quit and
  re-applied after wake or a resolution change.
- Stock is a read-only Yahoo Finance watchlist dashboard. Twelve portfolios
  ship by default, plus four derived views (All US, All IHSG, All Crypto, All
  Overall), each fetched separately, with quote rows, sparklines, and
  1D/1M/6M/YTD/1Y charts. A List/Grid switch renders three compact tiles per row
  for a faster overview, and the range switch changes both the row sparkline and
  the detail chart. The watchlist is a plain editable JSON file in
  Application Support; there is no holdings, order, or advice logic.
- **Settings → Modules** can switch any feature module off. A disabled module is
  never started, so it costs no memory or CPU; the sidebar and Display menu bar
  icon hide with it. Changes apply after restart.
- Tests: **340 Swift tests, 0 failures**, plus **13/13** external MQTT checks.
- Firmware keeps UART/serial/ESP-NOW and local control logic; Nexora only
  interconnects.

Not enabled yet: Google Drive API/OAuth, SMB, macOS ↔ macOS clipboard relay,
composing new clipboard items from the browser, editing watchlists or trading
from the browser, Angular client, telemetry
history UI, topic mapping for existing firmware, MQTT 5, and QoS 2.
Do not implement later phases without review.

## Quickstart

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

Scripts/test.sh                  # full test suite
Scripts/test.sh NotesServiceTests

Scripts/build-app.sh             # install Release bundle to /Applications
Scripts/measure-memory.sh 30 1   # sample physical footprint
```

MQTT interoperability checks (no app required):

```sh
Scripts/test-mqtt-client.sh
Scripts/test-mqtt-client.sh --verbose
KEEP=1 Scripts/test-mqtt-client.sh
```

The build script reads the version from the first `## [x.y.z]` heading in
`CHANGELOG.md`. Keep that format.

## Memory

The app's physical footprint is about 46–60 MB at fresh launch (67–85 MB peak),
and stays around 60 MB with 543 cached notes holding 61 MB of bodies. RSS reads
higher because it counts shared framework pages.

The Note HTML preview does not keep a web view per note. Exactly one `WKWebView`
exists while Preview is visible, it is torn down when the pane disappears, and
its content process renders the HTML outside the app heap. The list itself only
ever holds `NoteSummary` rows, so timeline grouping does not load note bodies.

The Files detail pane uses one `QLPreviewView` for the current selection. Quick
Look renders through a system agent, so opening a 500 MB video in the preview
does not add that file to Nexora's footprint.

The Stock module keeps at most the selected watchlist's quotes in memory
(109 symbols at most, one-month closes plus one chart), reuses a five-minute
cache, and runs four requests at a time. Switching portfolios does not refetch
symbols that are still fresh.

The MQTT broker is designed to add at most ~15 MB with ≤10 nodes: one connection
per node, one shared keep-alive/retention timer, a 256-topic retained cap, an
8 KiB packet cap, and a 16-client limit. Only the newest state per endpoint is
kept in memory; history stays in SQLite, pruned to 7 days / 50,000 rows.
Long-run measurements with real hardware have not been taken yet.
