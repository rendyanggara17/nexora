# AGENTS.md — Nexora working notes

Concise orientation for AI agents. Human-facing product and manual documentation
lives in **`Nexora-Home-Guide.html`** (Indonesian). This file is intentionally a
summary, not a full specification; see `ARCHITECTURE_FLOW.md` only when deeper
design context is required.

## Project

Nexora is a local-first personal ecosystem hub for macOS (`macOS 14+`), built
with Swift and SwiftUI. It is a single native app with modules: Overview, Clip,
Files, Notes, Devices, Home (MQTT/IoT), AI, Display, Stock, and Settings. Data stays on the Mac
in SQLite plus local attachments. The primary host is a Mac mini M4 Pro.

- No git repository in this workspace. Never assume commits or clean state.
- No third-party Swift packages. Use Apple frameworks only.
- Do not modify `/Users/rendyanggara/Documents/Nexus` — that is a separate Rust
  project called NEXUS.
- Do not silently overwrite concurrent work. Check file timestamps/content
  before large rewrites.

## Commands

Requires a full Xcode for tests:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
Scripts/test.sh                     # full suite
Scripts/test.sh NotesServiceTests   # one suite
```

Build and install a Release bundle:

```sh
Scripts/build-app.sh                # /Applications/Nexora.app, ad-hoc signed
Scripts/make-shortcut.sh            # optional Desktop alias
Scripts/measure-memory.sh 30 1      # sample physical footprint
```

MQTT interoperability checks (no app required):

```sh
Scripts/test-mqtt-client.sh
Scripts/test-mqtt-client.sh --verbose
KEEP=1 Scripts/test-mqtt-client.sh
```

`Scripts/build-app.sh` reads the version from the first `## [x.y.z]` heading in
`CHANGELOG.md`. Keep that heading format.

## Layout

- `Nexora/App/` — `NexoraApp` (window + menu bar panel scenes), `RootView`,
  `AppEnvironment` composition root.
- `Nexora/Core/` — database actor, configuration, logging, module registry.
- `Nexora/Modules/` — `Dashboard`, `Clipboard`, `Files`, `Notes`, `Devices`,
  `Home`, `AI`, `Display`, `Stock`; each has models, repositories, services, and
  views.
- `Nexora/Integrations/LAN/` — HTTPS server, router, pairing, share access.
- `Nexora/Integrations/MQTT/` — MQTT 3.1.1 codec, broker, TLS network server.
- `Nexora/UI/` — shared navigation, settings, theme, components.
- `NexoraTests/` — XCTest suites grouped by module.
- `Scripts/` — build, test, memory, MQTT test client, icon tooling.
- `Documentation/` — focused docs and ADRs.
- `Nexora-Home-Guide.html` — human guide, product explanation, ESP32 manual,
  status, and safety notes.

## Architecture invariants

- `AppEnvironment` is the composition root and owns services. Modules register
  through `ModuleRegistry` / `ModuleCatalog`.
- Users may disable modules in Settings. `AppEnvironment` snapshots the enabled
  set at launch, skips disabled modules entirely (no service, no listeners), and
  the sidebar and Display menu bar icon follow that same snapshot. Never filter
  navigation from live config, or a toggle would hide a section while its module
  keeps running.
- `DatabaseManager` is an actor. All SQLite access goes through it; migrations
  are ordered and applied once.
- Services hold UI-facing state; repositories own SQL. Keep newest IoT values in
  memory, history in SQLite.
- All LAN and MQTT listeners accept only loopback and private LAN peers. Public,
  cellular, and VPN addresses are rejected.
- Secrets are stored hashed where possible. MQTT node tokens are shown once and
  stored as SHA-256; pairing codes are one-time.
- Display changes use public CoreGraphics APIs inside the sandbox: resolution via
  `CGDisplaySetDisplayMode`, and warmth/reduce-white-point via one gamma table
  that multiplies the captured baseline instead of replacing it. No overlay
  window, no private framework, no extra entitlement, and no per-effect buffer.
  Gamma is restored on quit and re-applied after wake or a mode change.
- The Display menu bar panel keeps sliders, resolution, and Reset, but not the
  10%–100% preset chips; those stay in the main Display module. Do not grow the
  panel back into a second copy of the module.
- Apple Notes is always the source of truth. Nexora never writes to Apple's
  private database, never deletes notes in Apple Notes, and sync is read-only
  unless the user explicitly edits a note through the supported flow.
- Google Drive for desktop remains the file synchronization engine. Nexora
  indexes metadata locally.
- Stock is read-only Yahoo Finance data, never holdings or orders. Watchlists
  live in `stock-watchlists.json` under Application Support, are fetched four at
  a time, and are cached in memory for five minutes. All US / All IHSG / All
  Crypto / All Overall are derived at runtime from symbol suffixes and must
  never be written back to the file. Row sparklines use 1D (`range=1d`,
  `interval=5m`), 1M (`1mo`), 6M (`6mo`), YTD (`ytd`), or 1Y (`1y`) with daily
  closes, cached separately; non-day ranges keep the full series. Do not invent
  missing prices, dividends, or crypto APR.

## Database

- SQLite with WAL. Current schema: **v6**.
- IoT tables (v6): `iot_nodes`, `iot_endpoints`, `iot_endpoint_state`,
  `iot_events`, `iot_commands`, `iot_rooms`, `iot_scenes`,
  `iot_scene_actions`, `iot_schedules`.
- IoT history retention: 7 days or 50,000 rows, whichever limit hits first.
- Only the newest state per endpoint is kept in RAM.
- Rooms group nodes; a scene is an ordered set of endpoint values; a schedule
  runs one scene at a local time on selected weekdays.

## Home / MQTT broker

Self-contained MQTT 3.1.1 broker over TLS, opt-in, default port `8883`.

Supported: `CONNECT`/`CONNACK`, `PUBLISH` QoS 0/1, `PUBACK`,
`SUBSCRIBE`/`SUBACK`, `UNSUBSCRIBE`/`UNSUBACK`, `PINGREQ`/`PINGRESP`,
`DISCONNECT`, retained messages, last will, keep-alive, clean sessions, `+` and
`#` wildcards.

Not supported (by design): QoS 2, persistent sessions, MQTT 5, MQTT over
WebSocket, clustering, cloud relay, public listener.

Limits: 16 clients, 8 KiB packets, 32 subscriptions per client, 256 retained
topics, 10 target nodes, ~15 MB additional memory budget.

Auth and ACL:

- Node identity is a client ID plus a one-time token.
- Token is stored only as a SHA-256 hash and displayed once.
- Revoking or removing a node disconnects its live session.
- A node may publish/subscribe only under `nexora/<nodeID>/`.

Topic contract:

```
nexora/<nodeID>/availability
nexora/<nodeID>/<endpoint>/state
nexora/<nodeID>/<endpoint>/set
nexora/<nodeID>/ack
```

Commands carry `id` and `expires_at`. The UI is optimistic and corrected by the
next `/state`. Firmware owns UART/serial/ESP-NOW and all local control logic;
Nexora only interconnects.

## Home automation and PWA

- Rooms assign nodes for grouping only; endpoints inherit the node's room.
- Scenes send every action once; they do not loop or verify state.
- Schedules run local-time scenes on selected weekdays. One shared 20-second
  evaluator ticks; `last_run_at` prevents duplicate runs in the same minute.
- PWA Home lives in `LANStaticPWAShell.swift`. `homeRead` shows state;
  `homeControl` allows commands and scene runs and implies `homeRead`. Both are
  sensitive capabilities.
- LAN Home routes: `GET /api/v1/home`, `POST /api/v1/home/command`,
  `POST /api/v1/home/scene`.

## Clipboard over LAN and PWA

- The `.clipboard` capability is sensitive, opt-in, and read/re-copy only. A
  remote client can list and read existing history and copy an item back to the
  Mac pasteboard; it cannot create new history entries or upload attachments.
- LAN routes: `GET /api/v1/clip/items`, `GET /api/v1/clip/items/{id}`,
  `POST /api/v1/clip/copy`. All require `.clipboard` and audit the device name
  and outcome, never the content.
- List responses carry a 500-character preview and are capped at 200 items.
  Detail text is capped at 200,000 characters with `textTruncated`. RTF blobs
  are never serialized to a client.
- `ClipboardService.itemsForLAN`/`itemForLAN` do not mutate the native search
  or `items` array. A remote copy calls `ClipboardMonitor.ignoreNextChange()`
  so the Mac does not capture a duplicate row.
- PWA Clipboard lives in `LANStaticPWAShell.swift` and appears only when the
  status response includes `clipboard`. Image items are shown as a placeholder;
  attachment bytes stay on the host.

## Stock over LAN and PWA

- The `.stock` capability is sensitive and read-only. A paired client can browse
  watchlists, quotes, sparklines, and chart points; it cannot add symbols, edit
  `stock-watchlists.json`, or trade.
- LAN routes: `GET /api/v1/stock` (watchlists plus one page of quotes for a
  `watchlist` and `range`) and `GET /api/v1/stock/chart` (`symbol` and `range`).
  Both require `.stock` and audit the device name and outcome.
- Ranges reuse the native mapping: `1d` with `interval=5m`, then `1mo`, `6mo`,
  `ytd`, and `1y` with daily closes. A page is capped at 120 symbols and reports
  `totalSymbols`/`truncated`; chart points are capped at 400.
- `StockService.watchlistsForLAN`/`quotesForLAN`/`chartForLAN` never change the
  native portfolio, visible rows, `selectedSymbol`, or `detailRange`. They share
  the same five-minute cache, and combined views stay derived at read time.
- PWA Stock lives in `LANStaticPWAShell.swift` and appears only when the status
  response includes `stock`. Charts are drawn as inline SVG; missing quotes keep
  their row with an error instead of inventing a price.

## Testing

Current status: **340 Swift tests, 0 failures**, plus **13/13** MQTT interop
checks.

Coverage highlights:

- MQTT codec round-trips, malformed/oversized frames, wildcard matching.
- Broker auth, ACL, QoS 1, retained, LWT, keep-alive, duplicate client ID.
- Loopback `NWListener` CONNACK round-trip.
- IoT repository migrations, cascade delete, state upsert, pruning, command
  audit, token authentication.
- Rooms, scenes, schedules, weekday masks, due-time and next-run logic.
- LAN Home authorization, command forwarding, and scene execution.
- LAN clipboard capability checks, bounded list/detail payloads, copy
  forwarding, and missing-module behavior.
- LAN Stock capability checks, watchlist/quote payloads, range forwarding,
  bounded pages, charts, and missing-module behavior.
- Display preset matching (HiDPI and refresh preference, fallback), gamma table
  math for warmth and reduce white point, a sandboxed gamma shift/restore
  round-trip, and resident-after-window-close behavior.
- Notes timeline grouping (windows, boundaries, sorting), HTML normalization, and
  the preview document policy.
- Module enable/disable filtering and navigation mapping.
- Stock watchlist parsing/normalization, Yahoo payload and error parsing, quote
  math, caching, portfolio persistence, detail-chart caching, malformed-file
  fallback, combined-view market classification, per-window quote caching, and
  1D–1Y range/interval mapping.
- Per-module repository/service tests and Notes conflict/sync behavior.

The MQTT Python client cannot run inside the sandboxed XCTest host.
`Scripts/test-mqtt-client.sh` compiles the real broker/TLS sources into a small
unsandboxed harness, starts it on an ephemeral port with a temporary
certificate, and runs the checks. See `Documentation/MQTT-Test-Client.md`.

## Gotchas

- Nexora stays resident after the main window closes so the Display menu bar
  panel keeps working. Quit with `Cmd+Q`, the app menu, or the panel footer.
- Builds are ad-hoc signed. TCC, Automation, and Keychain prompts can reappear
  after rebuilds.
- `/usr/bin/python3` uses LibreSSL and rejects the self-signed leaf
  (`CA:FALSE`) as a trust anchor. Use a Python with OpenSSL 3, pass
  `--fingerprint`, or let the harness fall back to SHA-256 pinning.
- The harness logs Swift 6 concurrency warnings for `NSLock.lock()`/`unlock()`
  in async contexts. These are pre-existing, not test failures.
- Share paths must resolve symlinks (`/var` vs `/private/var`).
- Do not launch Apple Notes on the user's behalf; auto-refresh waits for a
  manual sync and stays read-only.
- Physical MQTT hardware and 24-hour memory measurements are still unverified.

## Documentation split

- `Nexora-Home-Guide.html` — humans: product, setup, ESP32 manual, status,
  verification, safety. Keep it in Indonesian.
- `README.md` — short entry point and quickstart.
- `AGENTS.md` — this file; agent orientation and invariants.
- `ARCHITECTURE_FLOW.md` — deep design reference; consult sections as needed.
- `CHANGELOG.md` — version history; also the build version source.
- `Documentation/MQTT-Test-Client.md` — client usage, check matrix, results.
- `Documentation/ADR/` — architecture decision records.
