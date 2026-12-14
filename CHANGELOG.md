# Changelog

All notable changes to Nexora are documented in this file.

## [0.15.0] — Stock on the LAN PWA

### Added

- Paired devices can open a read-only **Stock** tab in the LAN browser client
  after the host grants the new sensitive **Stock quotes** capability. The tab
  lists the Mac's watchlists (including the four derived combined views), lets
  the client switch between **1D**, **1M**, **6M**, **YTD**, and **1Y**, and
  draws a row sparkline plus an inline SVG chart on tap.
- `GET /api/v1/stock` returns the watchlists and one page of quotes for a
  `watchlist` and `range`. Pages are capped at 120 symbols and report
  `totalSymbols` and `truncated`. `GET /api/v1/stock/chart` returns a bounded
  close series for one symbol. Both routes require `.stock` and audit the
  device name and outcome.
- `StockService.watchlistsForLAN`, `quotesForLAN`, and `chartForLAN` reuse the
  five-minute cache without changing the native portfolio, visible rows,
  `selectedSymbol`, or `detailRange`. Combined views remain derived at read time
  and are never written to `stock-watchlists.json`.
- The browser surface is read-only: it cannot add symbols, edit watchlists, or
  place orders, and failed quotes stay in place with an error instead of a
  fabricated price.

### Tests

- **340 Swift tests, 0 failures** (6 new): LAN watchlist/quote isolation and
  cache reuse, the 120-symbol cap, bounded chart points, route authorization,
  range forwarding, malformed symbols, and missing-module behavior.

## [0.14.4] — Longer Stock windows and a quieter Display panel

### Added

- Stock ranges now include **6M**, **YTD**, and **1Y** alongside **1D** and
  **1M**. The sparkline switch and the detail chart use the same five windows;
  `6M`, `YTD`, and `1Y` request Yahoo `range=6mo` / `ytd` / `1y` with daily
  closes, and the parser keeps the full selected series instead of truncating
  non-day ranges to the last 60 points.
- Cached windows remain independent, so switching back to a range already
  fetched within five minutes does not refetch.

### Changed

- The Display **menu bar panel** no longer shows the 10%–100% preset buttons.
  It keeps the warmth and reduce-white-point sliders, the enable switch, Reset,
  resolution choices, and the footer. The main Display module still shows the
  full preset chips for quick jumps.

### Tests

- **334 Swift tests, 0 failures** (1 new): `6mo`/`ytd`/`1y` endpoint ranges and
  their daily interval, plus a parser check that non-day ranges keep the full
  series while 1D stays capped at 60 closes.

## [0.14.3] — Intraday sparklines and London IBKR tickers

### Added

- A **1D / 1M** switch next to the layout picker changes the sparkline window in
  list rows and grid tiles. `1D` requests `range=1d&interval=5m`, so a tile shows
  today's intraday shape while the quote still holds the live price and the
  previous close; `1M` keeps daily closes. Both windows are cached separately
  for five minutes, four requests at a time, and switching back to a cached
  window does not refetch. Opening a row or tile also starts its detail chart on
  the selected window. The choice is session-only, like the layout switch.
- A refresh that is still in flight when the watchlist or window changes is
  discarded instead of painting stale rows, and the new selection then loads.

### Changed

- The default IBKR portfolio uses the real London listings `XLKS.L` and
  `USSC.L`. The bare `XLKS`/`USSC` names do not exist on Yahoo (both are
  Invesco/SPDR ETFs quoted in USD on the LSE).

### Tests

- **333 Swift tests, 0 failures** (1 new): the sparkline window is requested per
  range and switching back reuses its cache.

## [0.14.2] — Combined Stock watchlists

### Added

- Four derived watchlists sit at the top of the Stock picker: **All US**,
  **All IHSG**, **All Crypto**, and **All Overall**. They are computed from the
  portfolios in `stock-watchlists.json` by Yahoo symbol suffix (`.JK`, `-USD`,
  `.L`, everything else US), de-duplicated, and never written back to the file,
  so editing one portfolio updates every combined view automatically. Empty
  combinations are hidden.
- The selected combined view is remembered across launches like any other
  watchlist.

### Changed

- The default crypto watchlist uses Yahoo's real chart symbols for two newer
  coins: `HYPE32196-USD` and `TAO22974-USD`. The bare `HYPE-USD`/`TAO-USD` names
  return "no data" from the chart endpoint.

### Tests

- **332 Swift tests, 0 failures** at that point: market suffix classification,
  combined-view ordering and counts, hiding empty combinations, and service
  resolution/persistence for a combined selection.

## [0.14.1] — Compact grid for Stock watchlists

### Added

- Stock has a **List / Grid** switch. Grid mode lays the selected watchlist out
  in three compact tiles per row (symbol, name, price, change, 1-month
  sparkline), so a full watchlist is visible with far less scrolling. Tapping a
  tile opens the same 1D/1M/1Y chart in a sheet.
- Grid tiles reuse the existing `Path` sparkline; no extra Swift Charts view is
  created per ticker, so the grid costs the same as the list.

### Tests

- **328 Swift tests, 0 failures** at that point. The change is view-only; the quote, cache, and
  chart paths it reuses are already covered.

## [0.14.0] — Per-module switches and a Stock watchlist module

### Added

- **Settings → Modules.** Every feature module except Overview can be switched
  off. A disabled module is never registered or initialized, so its services,
  timers, LAN listeners, and memory stay off. The sidebar and the Display menu
  bar icon use the same launch-time snapshot, so navigation and running services
  always agree. Changes apply the next time Nexora starts.
- **Stock module.** A read-only Yahoo Finance watchlist dashboard backed by
  `stock-watchlists.json` in Application Support. It ships twelve separate
  portfolios (US income, platform, AI/semiconductor, defensive, real economy,
  capital engine, Binance, Bitget, IBKR, IHSG core, IHSG watchlist, crypto),
  quote rows with 1-month sparklines, and 1D/1M/1Y charts. Four concurrent
  requests, a five-minute in-memory cache, manual refresh, one retry on
  transport errors, and Reveal/Reload for the editable JSON file. Watchlist
  assets are informational only: no holdings, orders, or advice.

### Changed

- `AppEnvironment` captures the enabled module set at launch so a Settings
  toggle cannot hide a sidebar entry while its module keeps running.
- `NexoraModule` gained `canBeDisabled`; Overview opts out.

### Tests

- **328 Swift tests, 0 failures** (34 new): module filtering and persistence,
  watchlist parsing/normalization/round-trip, Yahoo payload and error parsing,
  quote math and formatting, service caching/refresh/portfolio persistence,
  detail-chart caching, malformed-file fallback, and the new navigation mapping.

## [0.13.1] — Quick levels start at 10%

### Changed

- Night filter and Reduce White Point each get one chip row: **10% through 100%
  in 10% steps**, replacing the old 20/35/50/65 and 25/40/55/70 sets.
- The active level is highlighted, and the same chips appear in the menu bar
  panel so both surfaces offer identical options.

### Tests

- **294 Swift tests, 0 failures** (1 new): the preset ladder starts at 10% and
  steps by 10%.

## [0.13.0] — One brightness control instead of two

### Changed

- **Dim was removed.** Reduce White Point and Dim both multiplied the same gamma
  table, so at similar strengths they produced nearly the same pixels and only
  confused the UI. Reduce White Point now covers the whole range and reaches an
  80% white reduction, which is deeper than the old dim control.
- The Display sidebar keeps quick levels (25/40/55/70%) next to the slider; the
  menu bar panel keeps the single slider.

### Removed

- `nexora.display.dim` (`displayDim`) from the configuration. Stored values are
  simply ignored; no migration is needed.

### Tests

- **293 Swift tests, 0 failures.** The two dim-curve tests were replaced by one
  test asserting the 80% white-point floor.

## [0.12.1] — Menu bar panel sizes to its content

### Fixed

- The panel wrapped everything in a `ScrollView` with no height. A
  `MenuBarExtra` window has no intrinsic size to offer that view, so the panel
  collapsed into an empty white strip under the menu bar. The panel now sizes to
  its content, and only the resolution list scrolls, with a row-based height
  capped at 210 pt.

### Tests

- **294 Swift tests, 0 failures** (1 new): the real panel view is hosted offscreen
  and must fit its content, which fails if the panel collapses again.

## [0.12.0] — Display in the menu bar

### Added

- A **menu bar panel** (SwiftUI `MenuBarExtra`, window style) with the same
  display state as the sidebar: the current resolution, the preset list with a
  checkmark for the active mode, warm-filter toggle and level, Reduce White
  Point, Dim, Reset, plus **Open Nexora** and **Quit**.
- The panel is thin by design: it reads the existing `DisplayService` instead of
  owning a second copy of display state, so filters still cost one gamma table
  per display and the panel adds no framebuffer or polling.
- Closing the main window no longer quits Nexora; the app stays resident so the
  panel keeps working. `Cmd+Q`, the app menu, and the panel footer still quit,
  and clicking the Dock icon brings the window back.

### Notes

- Multi-display setups get a display picker in the panel header.
- Resolution changes stay asynchronous, so the panel disables the rows while a
  mode is being applied.

### Tests

- **293 Swift tests, 0 failures** (1 new): the app stays resident after the last
  window closes.

## [0.11.0] — Reduce White Point and dim, still one gamma table

### Added

- **Reduce white point**: an iOS-style control that scales every channel equally,
  so the brightest white drops by up to 60% without shifting hue.
- **Dim**: a separate darkening control for a dark room. Mid-tones fall faster
  than highlights, which keeps text readable instead of washing the screen out.
- Both controls persist, sit next to the warm tint, and can be cleared together
  with **Reset Filters**.

### Memory

Warmth, reduce white point, and dim multiply the same captured baseline table,
so enabling all three still costs one ~12 KB table per display. There is no
overlay window, no per-effect surface, and no extra allocation per slider move
beyond the table that was already being written.

### Trade-offs

- Gamma dimming cannot darken HDR/EDR video, and it lowers contrast by design.
  A black overlay would cover HDR, but it costs roughly 32 MB of GPU surface per
  4K display and shows up in captures, so it was rejected.
- Screenshots and recordings keep their original colors.
- A hard crash while a filter is active can leave the display tinted until a
  resolution change or logout, the same as other gamma-based dimmers.

### Tests

- **292 Swift tests, 0 failures** (10 new): equal-channel white point scaling,
  black preserved, mid-tone versus highlight response, filter composition and
  clamping, configuration persistence, and a full reset.

## [0.10.1] — Display keeps the active mode visible

### Fixed

- The resolution list now includes the mode a display is already using when it is
  not one of the 4K presets. A 4K panel often boots at 1920 × 1080 points, and
  without that row no entry carried a checkmark.

### Tests

- **282 Swift tests, 0 failures** (2 new).

## [0.10.0] — Display module

### Added

- A **Display** module in the sidebar (System group) for tuning the connected
  monitors without leaving Nexora.
- Resolution presets for 4K 27-inch panels: 3840 × 2160, 3360 × 1890,
  3008 × 1692, 2560 × 1440, and 2304 × 1296 points. Presets are matched against
  the modes macOS actually reports, HiDPI variants win when both exist, and a
  display that reports none of them falls back to its own sizes instead of
  showing an empty list.
- Per-display selection when more than one screen is connected, plus
  **Restore Original** for the mode the app saw first.
- **Night filter**: a warm tint built from the display gamma table. Red stays
  untouched, green is reduced by up to 18%, and blue by up to 45%, with a
  slider, percentage, tint swatch, and quick levels. The level and on/off state
  persist across launches.
- The filter re-applies after a resolution change or wake, and the original
  gamma table is restored when the filter is turned off, the module shuts down,
  or the app terminates.

### Why gamma instead of an overlay window

An overlay window would need a full-screen surface (~32 MB per 4K display),
would appear in screenshots and screen recordings, and would have to be
excluded from hit-testing. A gamma table costs about 12 KB per display, sits
above full-screen apps without intercepting clicks, and leaves captures
color-accurate. Trade-offs are documented: HDR/EDR video is unaffected, and the
filter stacks on top of Night Shift.

### Notes

- Both `CGDisplaySetDisplayMode` and the gamma APIs were verified inside the
  sandboxed app host; no private framework, helper tool, or extra entitlement is
  involved.
- The captured baseline table is multiplied rather than replaced, so an existing
  ColorSync calibration survives.

### Tests

- **280 Swift tests, 0 failures** (17 new): preset matching and HiDPI/refresh
  preference, fallback ordering, gamma math and clamping, plus a sandboxed
  round-trip that shifts the real gamma table and restores it, and a re-apply of
  the current display mode.

## [0.9.5] — Clipboard in the LAN browser client

### Added

- A read-only **Clipboard** tab in the LAN PWA (`LANStaticPWAShell.swift`), shown
  only when the paired device holds the sensitive `.clipboard` capability.
  Search, expand an item, read its plain text, copy it into the browser device,
  or send it back to the Mac pasteboard.
- `GET /api/v1/clip/items` lists history with a bounded preview (500 characters)
  and search/limit parameters (limit capped at 200).
- `GET /api/v1/clip/items/{id}` returns one record with plain text capped at
  200,000 characters and a `textTruncated` flag. Rich-text blobs are loaded for
  that one record only and never sent to clients.
- `POST /api/v1/clip/copy` re-copies an existing history record to the Mac
  pasteboard. Remote clients cannot create new history entries.
- Every clipboard route requires a paired device with `.clipboard`, uses the
  same generic 401/403 behavior as other routes, and records an audit event
  with the device name and outcome but never the clipboard content.
- `ClipboardService.itemsForLAN`, `itemForLAN`, and `copyToPasteboardFromLAN`
  keep remote reads from changing the native search state, and tell the monitor
  to ignore the pasteboard change caused by a remote copy so no duplicate row
  is captured.

### Changed

- The `.clipboard` capability description now reflects read and re-copy access
  instead of a reserved Phase 8 placeholder.
- The LAN PWA service worker cache name is bumped so installed clients pick up
  the new shell.

### Security notes

- Clipboard history remains opt-in and LAN-only. A device without `.clipboard`
  gets `403`, and an unpaired token gets the same generic `401` as elsewhere.
- No RTF, attachment bytes, or host file paths beyond the item's existing
  file-reference list are exposed. Image items show a placeholder in the
  browser rather than transferring the attachment.

### Tests

- **263 Swift tests, 0 failures** (3 new): clipboard route capability denial,
  bounded list/detail payloads, copy forwarding and bad request handling,
  missing-module `503`, and service-level LAN reads/copies that leave the native
  list and monitor untouched.

## [0.9.4] — Clip history memory hygiene

### Changed

- The Clip history list query now selects only the columns it renders.
  `rich_text_rtf` (up to 1 MB per record) is no longer loaded with the list; it is
  read for one record only when that record is copied back to the pasteboard.
- Deleting and cleaning up history return a lightweight `ClipboardDeletedItem`
  (id plus attachment name) instead of rebuilding full records, so retention
  never reads text or RTF blobs just to delete a row.
- Clearing history deletes the attachment directory once, instead of removing
  each file and then removing the directory again.
- `ClipboardService.copyToPasteboard` is now `async` and hydrates only the record
  being copied.

### Fixed

- Copying a rich-text record through `ClipboardService` wrote to the general
  pasteboard instead of the pasteboard the service was created with, which made
  the copy path untestable and wrong for private-pasteboard callers.

### Tests

- **260 Swift tests, 0 failures** (1 new: rich text is copied from the on-demand
  blob, and the list projection carries no RTF).
- Measured with 200 rich records holding 38.9 MB of RTF: a `SELECT *` load peaked
  at 49.4 MB resident; the list projection peaked at 16.1 MB, about 33 MB less
  for the same page.

## [0.9.3] — Faithful Apple Notes preview

### Fixed

- The preview no longer repeats the note title. Apple Notes includes the title
  as the first body line, which the editor already shows above; the normalizer
  drops that block and any leading blank paragraphs.
- Heading fragments now stay on one line. Apple Notes wraps each editable run in
  a block-level heading, so `1.`, an emoji, and the section name used to become
  three paragraphs. Headings are converted to inline spans, matching how Apple
  Notes displays the same line.
- Tables wrapped in `<object>` are unwrapped into a horizontally scrollable
  container instead of relying on page-level scrolling.
- Images with a `data:` source keep rendering. Attachment references the
  sandbox cannot read become a labeled chip rather than a broken-image icon.

### Changed

- Heading margins were removed, so vertical rhythm now comes from Apple Notes'
  own blank lines instead of stacked browser margins.

### Tests

- **259 Swift tests, 0 failures** (7 new: HTML normalization rules and the
  normalized document output). A 1.48 MB note normalizes in about 0.08 s in a
  Release build.

## [0.9.2] — Files Quick Look and Overview consistency

### Added

- **Inline Quick Look preview** in the Files detail pane. Images, PDFs, text,
  audio, video, and office documents render through the system Quick Look
  agent, so the preview never loads the whole file into Nexora's own heap.
  Exactly one preview view exists at a time and it closes when the selection
  changes or the pane disappears.
- Cloud-only entries show a "download in Google Drive" placeholder instead of
  an empty preview.

### Changed

- Overview gains a **Home status card** showing broker state, TLS port, and the
  active node count.
- The stale "Phases 1–6" footnote on Overview now describes the delivered module
  set accurately.

### Tests

- **252 Swift tests, 0 failures** (unchanged). Quick Look rendering is owned by
  the system preview agent and is verified manually.

## [0.9.1] — Notes timeline and safe HTML preview

### Added

- **Date-based notes timeline.** The notes list is grouped like Apple Notes:
  Today, Yesterday, Previous 7 Days, Previous 30 Days, then month names (with
  the year added only for previous years). Grouping works on the body-free
  `NoteSummary` rows, so building sections never loads a note body.
- **Read-only HTML preview** for cached Apple Notes content. Headings, tables,
  lists, blockquotes, code blocks, links, and `data:` images render with the
  system font, dark-mode support, and no external requests. Editing stays plain
  text; the preview re-renders the draft as escaped HTML while it has unsaved
  changes.
- Compact row timestamps: the time for today, "Yesterday", the weekday within
  the last week, then a short date.

### Security

- The preview uses one `WKWebView` created only while Preview is visible, with a
  non-persistent data store, JavaScript disabled, and a `default-src 'none'`
  content security policy that permits only inline styles and `data:` media.
  Link taps open in the default browser; every other navigation is cancelled.

### Changed

- `NoteEditorView` gains an Edit/Preview segmented control next to the title.
- Conflict review renders the Apple Notes version with the same safe preview.

### Tests

- **252 Swift tests, 0 failures**, including 6 new tests for timeline grouping,
  window boundaries, sorting, and the preview document policy.

## [0.9.0] — Home rooms, scenes, schedules, and PWA Home

### Added

- **Rooms and zones** for Home. Nodes can be assigned to a room; the Home
  screen filters by room and the PWA groups nodes under their room. Deleting a
  room clears assignments instead of deleting nodes.
- **Scenes** that send several endpoint commands at once, with a name, icon,
  and ordered actions. Scenes are stored with their actions and cascade-delete
  cleanly.
- **Schedules** that run a scene at a local time on selected weekdays. One
  shared Home scheduler evaluates due schedules every 20 seconds; `last_run_at`
  prevents a second run within the same minute. Schedules can be paused and
  deleted.
- **PWA Home tab** in the LAN browser client. It shows rooms, nodes, latest
  endpoint state, scenes, and schedules. Users with `homeRead` can view state;
  users with `homeControl` can toggle endpoints, step numeric values, and run
  scenes.
- **Device capabilities** `homeRead` and `homeControl`. Both are sensitive and
  must be granted explicitly; `homeControl` includes read access by convention.
- **LAN API** additions: `GET /api/v1/home`, `POST /api/v1/home/command`, and
  `POST /api/v1/home/scene`, all behind authentication and capability checks.
- SQLite **schema v6** with `iot_rooms`, `iot_scenes`, `iot_scene_actions`, and
  `iot_schedules`, plus an `iot_nodes.room_id` reference and indexes.
- Tests for the v6 migration, room assignment/cleanup, scene persistence and
  cascade deletion, schedule lifecycle, weekday masks, due-time logic, next-run
  calculation, and LAN Home authorization/command forwarding.

## [0.8.0] — Nexora Home (built-in MQTT broker)

### Added

- A self-contained **MQTT 3.1.1 broker** written in Swift on
  `Network.framework`, so Home no longer needs Mosquitto, Node-RED, or any
  third-party package. It is opt-in and listens on `8883` over TLS, accepting
  only private LAN and loopback peers.
- Broker subset: `CONNECT`/`CONNACK`, `PUBLISH` QoS 0/1, `PUBACK`,
  `SUBSCRIBE`/`SUBACK`, `UNSUBSCRIBE`/`UNSUBACK`, `PINGREQ`/`PINGRESP`,
  `DISCONNECT`, retained messages, last will, keep-alive, clean sessions, and
  `+` / `#` wildcards. Packets are capped at 8 KiB.
- **Node registry** with a client ID plus a one-time token. Only the SHA-256
  hash is stored, the token is shown once, and removing a node closes its live
  session immediately.
- Strict per-node ACL: a node may publish or subscribe only under
  `nexora/<nodeID>/`. Escaping filters are rejected.
- Topic contract:
  `nexora/<nodeID>/availability`, `nexora/<nodeID>/<endpoint>/state`,
  `nexora/<nodeID>/<endpoint>/set`, and `nexora/<nodeID>/ack`.
- **Home screen**: broker start/stop and status, online/offline nodes,
  add-node sheet with the one-time token, remove confirmation, toggles for
  boolean endpoints, steppers for numeric endpoints, and read-only
  sensor/text values.
- **Settings → Home MQTT Broker**: enable toggle, port (default `8883`),
  status, connected and registered node counts, and error display.
- SQLite **schema v5** with `iot_nodes`, `iot_endpoints`, `iot_endpoint_state`,
  `iot_events`, and `iot_commands`. History is bounded to 7 days / 50,000 rows;
  only the newest state per endpoint stays in memory.
- Tests for the codec, broker authentication/routing/retain/LWT/ACL/keep-alive,
  token authentication, repository migrations and pruning, value parsing, and a
  real loopback `NWListener` CONNACK round-trip.
- **External MQTT test client** in
  `Scripts/mqtt-test-client/mqtt_test_client.py`, using only the Python
  standard library. `Scripts/test-mqtt-client.sh` compiles a small unsandboxed
  harness from the real broker/TLS sources, starts it on an ephemeral port with
  a temporary certificate and a loopback-only peer policy, and runs 13 end-to-end checks: TLS and
  token auth, wildcard subscribe, retained state, QoS 1 PUBACK, PING, `/set`
  delivery, `/ack`, retained replay for late subscribers, last will, retained
  offline availability, ACL subscribe/publish rejection, and bad-token
  rejection. Result: **13/13 passed**. Usage and troubleshooting are in
  `Documentation/MQTT-Test-Client.md`.

### Changed

- Sidebar gets a new **Home** section under Ecosystem.
- LAN Share relative paths now resolve symlinks, so a shared root under `/var`
  and its `/private/var` real path compare consistently.
- Documentation is split by audience: **`Nexora-Home-Guide.html`** is the
  detailed human guide (product, status, ESP32 manual, safety);
  **`README.md`** is a short quickstart; **`AGENTS.md`** is the concise
  orientation for AI agents; **`ARCHITECTURE_FLOW.md`** remains the deep
  reference.

### Notes

- Nexora does not handle UART/serial/ESP-NOW or run device firmware; that stays
  on the ESP32/STM32/Arduino/Jetson side.
- QoS 2, persistent sessions, MQTT 5, WebSocket MQTT, clustering, PWA Home,
  scenes, schedules, and a telemetry history UI are not implemented.
- Mains loads still require a certified relay/SSR, opto-isolation, fuse, earth,
  enclosure, a physical override, and a fail-safe off state. Nexora only sends
  commands.
- Physical MQTT hardware and 24-hour memory measurements were not performed in
  this environment.
- Project status now lives inside `Nexora-Home-Guide.html` (section
  `#status`), together with the product and manual guide. The separate Rust
  **NEXUS** project under `Documents/Nexus` keeps its own status file and is not
  modified by Nexora changes.

## [0.7.7] — Notes reload efficiency

### Changed

- Reloading the Notes screen (search, folder change, or the auto-refresh timer)
  no longer re-decodes the selected note's body unless its row actually
  changed. Large rich-text notes are read once and kept until an edit or a
  source change, removing repeated transient allocations while browsing.
- Selecting a note still loads its body on demand; unchanged rows are now
  reused instead of being re-fetched from SQLite.

## [0.7.6] — Files size filter

### Added

- The Files table now has a **shown** size filter: All sizes, 1 KB, 4 KB,
  16 KB, 64 KB, or 1 MB and larger. It lives in the Files header next to the
  folder path. Choosing **4 KB and larger** hides the unclear 1–2 KB entries;
  the choice is remembered across launches.
- Folders are always kept visible when a size filter is active, so the list
  stays browsable even though folders report no meaningful byte size.
- A **Size** column in the Files table.

### Notes

- The filter is display-only. Indexing, Google Drive sync, and file contents
  are unchanged; hidden files are still indexed and remain searchable after
  switching back to **All sizes**.

## [0.7.5] — Optional Notes auto-refresh

### Added

- Notes can refresh its cache automatically every 1 or 5 minutes. The setting
  lives in **Settings → Notes → Auto-refresh** and defaults to 5 minutes. The
  Notes header shows the active interval.
- The timer is deliberately conservative. It stays idle until a manual sync
  has been granted Automation access, so opening the app never triggers a
  permission prompt. It also never launches Apple Notes on its own, and it
  pauses while a sync, save, or unresolved conflict is in progress.
- The timer only runs while Nexora is open. There is still no background
  agent, login item, or launch-at-login behaviour.

### Notes

- Automatic refresh is still read-only. It only pulls the latest notes from
  the local Apple Notes app; writes still happen only on Save, New Note, or
  Resolve Conflict.

## [0.7.4] — App icon

### Added

- A native Nexora app icon: a blue gradient tile with a node-and-link "N" in
  the app's accent colour. It ships in every macOS size (16–1024 px) through
  the asset catalog, plus an `AppIcon.icns` fallback for the plain `swiftc`
  build path. Finder, the Dock, and the Desktop alias pick it up automatically.
- `Scripts/render-app-icon.swift` draws the artwork as vectors at each size and
  `Scripts/make-icon.sh` regenerates the asset catalog and `.icns`.

### Notes

- To use different artwork, replace the ten `icon_*.png` files in
  `Nexora/Resources/Assets.xcassets/AppIcon.appiconset/` (same names and sizes),
  or edit the renderer and run `Scripts/make-icon.sh`. Rebuild afterwards so the
  ad-hoc signature stays valid.

## [0.7.3] — Notes memory and sync efficiency

### Changed

- The Notes list no longer loads note bodies. `NotesService.notes` now holds
  `NoteSummary` rows (id, title, folder, modified date, status, and a
  200-character snippet); the full note is fetched from SQLite only when the
  user selects it. The AI notes picker loads the chosen note's body on demand.
- Apple Notes sync is incremental. A metadata-only AppleScript pass
  (`fetchNoteSummaries`) lists ids, titles, folders, and modification dates,
  and bodies are fetched only for new or changed notes. Syncing an unchanged
  library reads no note HTML; the new diff path uses body-free `NoteSyncInfo`
  rows. Bodies are written in batches of 25, so an initial sync of a large
  library does not accumulate every note in memory.
- HTML-to-text conversion is now pure Swift and runs off the main actor
  (`NoteContentTransformer.plainTextOffMain`). The AppKit HTML importer, which
  required the main actor and was expensive for large libraries, is no longer
  used.
- Conflict previews (the Apple Notes version banner) still convert their HTML
  on demand when shown.
- The Notes screen shows a stale-cache banner when the local cache is more than
  24 hours old, explaining that Apple Notes may already have newer iCloud edits
  and offering **Sync Now**. This makes it clear that Nexora shows a local cache
  and does not control macOS/iCloud sync.

### Added

- `Scripts/build-app.sh` builds and installs a standalone, ad-hoc signed
  `Nexora.app` with either `xcodebuild` or plain `swiftc`, and
  `Scripts/make-shortcut.sh` creates a Desktop alias.
- `Scripts/test.sh` runs the suite without opening Xcode, and
  `Scripts/measure-memory.sh` samples RSS for the running app.
- Tests covering summary truncation, body-free sync metadata, body-read counts
  proving that only changed notes are fetched, and a read-only guarantee that
  sync never calls `createNote` or `updateNote` on Apple Notes.

### Performance

- Fresh launch: **46–60 MB physical footprint (67–85 MB peak)**, the value
  Activity Monitor reports. RSS reads ~112–136 MB because it also counts
  shared framework pages.
- Stress test with 543 cached notes (61 MB of note bodies): **60 MB footprint
  (81 MB peak)**. Before the list was lazy, every row's full `content_html` and
  `plain_text` were decoded at load.
- `Scripts/measure-memory.sh` now prints both RSS and physical footprint.
- 200 tests pass with 0 failures.

### Notes

- Search still uses `LIKE` over title and plain text; SQLite FTS5 is not
  implemented.
- The LAN notes list still returns full note text for the requested page
  (default 100, max 500). The browser client remains bounded per request.
- Opening the Notes tab with 500 rows was not UI-automated in this
  environment; the memory measurements cover launch, background services, and
  the notes data layer.

## [0.7.2] — Phase 7G: Media playback in the shared folder

### Added

- Single-range `Range: bytes=...` support on `GET /api/v1/share/download`:
  `206 Partial Content`, `Content-Range`, `Accept-Ranges: bytes`, and a `416`
  response with `Content-Range: bytes */<size>` for unsatisfiable ranges.
  Malformed and multi-range headers fall back to a full `200`.
- `inline=true` on the download route for passive media (`video/*`, `audio/*`,
  JPEG/PNG/GIF/WebP/AVIF/BMP/TIFF/HEIC/HEIF). HTML, SVG, and unknown types stay
  `attachment`, so an uploaded page cannot execute script on the LAN origin and
  borrow the paired device cookie.
- PWA **Play** / **View** buttons for video, audio, and image rows, with a
  modal player built on the browser's native `<video controls playsinline>` /
  `<audio controls>` and `<img>`.
- Direct streaming playback when the session has the pairing cookie; sessions
  that only pasted a bearer token fall back to a fetched Blob with a clear
  message.

### Changed

- `HTTPFileBody` now carries `offset` and `totalByteCount`; the server seeks to
  the requested offset and sends only the requested slice.
- `HTTPResponse.streamingFile` accepts `offset`, `byteCount`, `statusCode`,
  extra headers, and an `inline` flag.
- `Content-Disposition` filename fallbacks are now restricted to printable
  ASCII with quotes, backslashes, and control characters replaced, so a crafted
  filename cannot inject headers.
- PWA shell cache bumped to `nexora-shell-v10`.
- 195 tests pass with 0 failures.

### Fixed

- Header-injection hardening for `Content-Disposition`, covered by a regression
  test with CRLF, quotes, and a Unicode filename.

### Notes

- There is no server-side transcoding. Playback depends on the Huawei browser's
  codecs; MP4/H.264 + AAC is the safest combination, while MKV and some HEVC
  files may fail.
- Seeking and long playback need the cookie session. The bearer-token fallback
  loads the whole file into browser memory first.

## [0.7.1] — Phase 7E: Streamed LAN transfers

### Added

- Streaming downloads: `GET /api/v1/share/download` now returns an
  `HTTPFileBody` lease and the server writes the file in 256 KB chunks. The
  shared-file security scope stays open until the last chunk, an error, or a
  client disconnect, then is released exactly once.
- Streaming uploads: the server parses the request head, writes the body
  straight to a temporary file, and hands a `bodyFileURL` to the router.
  `ShareService` copies it through a hidden sibling and moves or atomically
  replaces the destination, so a partial transfer never appears as the target.
- Idle request timeout that restarts on every received chunk, so a slow but
  active transfer is not killed by the old fixed 15-second request window.
- Cleanup on disconnect: pending temporary uploads and security-scoped file
  leases are released when a connection fails, is cancelled, or the server
  stops.
- Tests for head-only parsing, large-body deferral, streamed response headers,
  file-URL uploads, staged-file cleanup, and an end-to-end HTTPS download and
  upload that crosses several 256 KB chunks.

### Changed

- Transfer caps raised to **8 GiB download** and **2 GiB upload**; both
  directions stream to/from disk instead of buffering in RAM. The 32 MB
  buffered limit still applies to JSON and other control requests.
- Downloads no longer call `Data(contentsOf:)`; the router returns a lease and
  the HTTP server owns chunking and cleanup.
- `ShareService` exposes `openFile` and `upload(fileURL:)` alongside the
  existing data-based methods used by unit tests and small uploads.

### Notes

- The browser still assembles downloads into a Blob, so very large files are
  bounded by the Huawei browser's available memory even though the host no
  longer buffers them. Angular and Clip relay remain future phases.
- 193 tests pass with 0 failures.

## [0.7.0] — Phase 7A/B/C/D: Nexora Share (read, upload, manage, folder rules)

### Added

- `ShareService` actor exposing the existing Files root to paired LAN devices
  without a second folder picker or permission prompt.
- `GET /api/v1/share?path=` directory listing (directories first, hidden files
  and symlinks skipped, relative paths only) and
  `GET /api/v1/share/download?path=` file download with RFC 5987
  `Content-Disposition`.
- Strict path hardening: absolute paths, `..`, NUL bytes, and symlinks that
  escape the resolved root are rejected before any filesystem read.
- 64 MB download cap and `.mappedIfSafe` reads (superseded by 0.7.1
  streaming); both read routes require a paired device with `.filesRead`.
- `POST /api/v1/share/upload?path=&overwrite=` writes one file atomically into
  the shared folder. It requires the new **Upload files** (`.filesWrite`)
  capability, rejects traversal and missing parents, returns `409` unless
  overwrite is explicit, and caps bodies at 32 MB (superseded by 0.7.1
  streaming).
- `POST /api/v1/share/rename?path=&to=` moves a file or folder inside the
  shared root. It requires the new **Rename & delete files** (`.filesManage`)
  capability, refuses an existing destination (`409`), and rejects moves into a
  child of the source, the root itself, and any traversal path.
- `DELETE /api/v1/share?path=&recursive=` deletes one file or folder. A
  non-empty folder requires `recursive=true`; the root cannot be deleted.
- PWA **Shared Folder** card with breadcrumb navigation, folder browsing,
  per-file Download (fetch + blob, no token in the URL), and an **Upload**
  button that appears only with `.filesWrite`. Aimed at browsers such as the
  Huawei MatePad Mini that lack a dependable SMB client. The shell is tabbed
  (Overview / Notes / Files / Shared) with a sticky tab bar, a compact host
  summary instead of raw JSON, and a single Disconnect action.
- PWA **Shared Folder** rows gain **Rename** and **Delete** actions, shown only
  with `.filesManage`; folder deletion asks for confirmation.
- Host-side `ShareAccessPolicy` folder rules, stored as JSON in configuration
  and evaluated on every listing, download, upload, rename, and delete. A rule
  applies to its folder and all descendants; the most specific path wins, and
  folders without a rule keep full access. Denied subtrees are hidden from
  listings and blocked responses return `403 permission_denied`.
- **Settings -> Shared Folder (LAN) -> Folder rules** with an `NSOpenPanel`
  picker, per-rule **Read**, **Upload**, and **Rename & delete** toggles, and
  removal. Rules are relative to the shared root and are cleared when the root
  changes, so stale rules cannot grant access to a different folder.
- **Settings -> Shared Folder (LAN)** picker with its own security-scoped
  bookmark. It wins over the Files root; **Use Files Folder** removes the
  override. The folder can live anywhere on the Mac (for example an external or
  secondary volume on a Mac mini).
- **Remove Shared Folder** turns LAN sharing off immediately, clears the saved
  bookmark, and leaves device credentials intact. Choosing a folder or
  **Use Files Folder** turns it back on.
- LAN address enumeration now ignores VPN tunnels, Apple peer-to-peer links, and
  cellular interfaces, so only physical Ethernet/Wi-Fi/hotspot addresses are
  advertised or used for the TLS certificate.
- `ShareServiceTests` and LAN router coverage for listing, download, capability
  checks, traversal rejection, and host-path non-disclosure.

### Changed

- `HTTPResponse` gains a file response helper with MIME type and
  `Content-Disposition` handling.
- Pairing now also sets an `HttpOnly`, `Secure`, `SameSite=Strict` device
  cookie, and every authenticated route accepts either the bearer header or
  that cookie. This keeps Huawei Browser sessions alive when the browser
  discards `localStorage` between reloads.
- `POST /api/v1/devices/logout` clears the session cookie.
- The PWA tries the cookie session before showing the pairing form, so a
  cleared `localStorage` no longer forces a new pairing code.
- Request body limit raised to 32 MB and receive chunks to 256 KB so uploads do
  not stall on 16 KB reads. (Streaming bodies were delivered in 0.7.1.)
- PWA shell cache bumped to `nexora-shell-v9`.
- PWA visual refresh: brand mark, gradient accent, glass cards, segmented tab
  bar, status dot, focus rings, and a responsive mobile layout. It uses system
  fonts and no external assets.
- Apple Notes sync now removes every cached note missing from the source,
  including rows with local edits or an unresolved conflict. Previously those
  rows were kept as conflicts and continued to appear in Nexora and the LAN
  notes API. Single-note save/refresh still preserves the draft until the next
  full sync.

### Notes

- Folder rules are host-wide: they apply to every paired device on top of that
  device's capabilities, not per device. Streaming transfer bodies and the
  Angular client remain future phases.
- 188 tests pass with 0 failures.

## [0.6.0] — Phase 6: Nexora AI (Local Ollama)

### Added

- Local Ollama adapter (`OllamaAdapter`) querying `/api/version`, `/api/tags`
  (matching `ollama list`), and `/api/generate` over an ephemeral `URLSession`,
  plus `OllamaListParser` for `ollama list` table parsing.
- Dynamic model discovery and persistent user model selection (`AIService`,
  `OllamaModel`), with no hardcoded model names.
- Explicit user-initiated AI modes in `AIView`: **Summarize Text**, **Notes**
  (read-only cached Apple Notes assistance), **Documents** (local UTF-8 files
  up to 256 KB, skipping cloud-only Drive items), and **Clipboard** (opt-in
  only, disabled by default).
- Bounded input validation (`24,000` characters), request timeout controls
  (`10–300 s`), cancellation for long-running inference, and model/duration
  attribution on every result.
- **Settings -> AI (Local Ollama)** section for endpoint URL, active model,
  timeout, and opt-in clipboard assistance, plus Dashboard **Local AI** status
  card.
- `LogCategory.ai`, `NSAppTransportSecurity.NSAllowsLocalNetworking` in
  `Config/Info.plist`, and [ADR-007](Documentation/ADR/ADR-007-Local-Ollama-AI.md).
- Unit tests (`OllamaAdapterTests`, `AIServiceTests`, and expanded
  `ConfigurationManagerTests`) covering unavailable Ollama, model discovery,
  404 model-missing, timeouts, large input limits, cancellation, and opt-in
  clipboard consent.

### Security

- Ollama endpoints are restricted to loopback or private LAN addresses; public
  internet AI endpoints are rejected.
- Clipboard AI assistance is disabled by default and never runs automatically.
- Prompt inputs and outputs are never written to OSLog.

### Fixed

- Corrected the AI **Documents** picker to use `FileAvailability.title` instead
  of the nonexistent `.label`. The incorrect member caused a Swift type-check
  timeout and broke the Debug build.
- Cancelling a long-running AI request now reports the intended
  "AI inference was cancelled." message instead of forwarding the raw
  `Swift.CancellationError` description.

## [0.5.1] — Phase 5B: LAN Server

### Added

- Swift-only HTTP/1.1 + TLS server over `Network.framework` (`NWListener`) with
  no third-party dependencies (`LANHTTPServer`, `HTTPCodec`, `LANRouter`,
  `LANServerService`).
- Pure-Swift ASN.1 DER generator (`X509CertificateGenerator`) for a self-signed
  ECDSA P-256 X.509 v3 host certificate (800-day validity, SANs for
  `localhost`, `.local`, loopback, and active LAN IPv4 addresses) and
  Keychain-backed identity persistence (`TLSIdentityManager`).
- LAN-only / loopback-only peer IP guard (`LANAddressUtilities`) that rejects
  public/WAN connections before parsing HTTP bytes, plus active LAN IPv4
  enumeration for explicit `IP:port` fallback.
- Bonjour advertisement (`_nexora._tcp`) alongside `NSBonjourServices` and
  `NSLocalNetworkUsageDescription` in `Config/Info.plist`, plus
  `com.apple.security.network.server` and `com.apple.security.network.client`
  sandbox entitlements.
- Per-IP rate limiter (`PairingRateLimiter`: 5 failures in 5 minutes triggers a
  15-minute `429 Too Many Requests` lockout with `Retry-After`).
- `POST /api/v1/devices/pair` reusing `DevicesService.pairFromLAN` for
  over-the-LAN pairing with generic `401` errors on invalid/expired/used codes.
- Authenticated routes backed by `DeviceAuthService`: `GET /api/v1/status`
  (`.status`), `GET /api/v1/notes`, `GET /api/v1/notes/folders`,
  `GET /api/v1/notes/{id}` (`.notesRead`), and `GET /api/v1/files`
  (`.filesRead`).
- Minimal zero-data static PWA shell (`/`, `/index.html`, `/styles.css`,
  `/app.js`, `/manifest.webmanifest`, `/sw.js`).
- Settings **LAN Server** section (opt-in toggle, listening scope, port,
  Bonjour toggle, reachable `IP:port` URLs, TLS SHA-256 fingerprint, PEM copy,
  certificate regeneration, and firewall guidance) and **Devices** LAN banner.
- Bounded in-memory LAN audit log (`LANAuditEvent`, max 100 entries, never
  storing tokens or pairing codes) and `LogCategory.lan`.
- [ADR-006](Documentation/ADR/ADR-006-LAN-Server-And-TLS.md) documenting TLS
  onboarding, certificate pinning, and macOS firewall prompts.
- 15 new unit and integration tests (149 total), including an end-to-end
  HTTPS + TLS certificate-pinning test over `NWListener` and `URLSession`.

### Security

- LAN server is opt-in (disabled by default) and enforces private LAN /
  loopback IP allowlists at accept time.
- Every authentication failure (missing header, unknown token, revoked token,
  revoked device) maps to the exact same generic `401 Unauthorized` response;
  missing capability after valid authentication returns `403 Forbidden`.
- TLS private key material is stored in macOS Keychain, never in SQLite or
  `UserDefaults`.
- `GET /api/v1/files` returns `relativePath` metadata only and never exposes the
  host's local root path.

### Notes

- Full interactive PWA editing (`notesWrite`) belongs to Phase 7; cross-device
  clipboard sharing (`clipboard`) remains Phase 8.
- Physical device validation on Huawei MatePad Mini (HarmonyOS 4.3.0), iPhone,
  and MacBook Pro over a physical LAN remains a manual host-Mac test step.

## [0.5.0] — Phase 5: Nexora Devices (local core)

### Added

- SQLite migration v4: `devices`, `device_credentials`, and
  `device_pairing_codes`.
- Device model with platform, status, capabilities, creation, last-seen, and
  revocation timestamps.
- One-time pairing flow: 8-character code, 5-minute TTL, one active code,
  single use, stored as SHA-256.
- 256-bit `nxr_` bearer credentials issued once and stored only as SHA-256
  hashes.
- `DeviceAuthService` for token verification and capability checks, ready for
  the Phase 5B LAN layer.
- Least-privilege capabilities (`status`, `notesRead`, `notesWrite`,
  `filesRead`, `clipboard`), with `status` mandatory.
- Credential rotation, device revocation, and removal of revoked devices.
- Devices screen with pairing sheet, live code countdown, per-capability
  switches, rename, rotate, revoke, and a once-only credential sheet.
- Tests for secrets, repository, pairing, credentials, permissions, revocation,
  rotation, authentication, and clipboard privacy.
- Relaunch lifecycle tests that close and reopen the SQLite file and verify
  pairing, capabilities, credential rotation, revocation, and removal persist.

### Security

- Device tokens are never stored or logged in plaintext.
- Pairing codes are hashed, time-limited, single-use, and limited to one active
  code.
- Revocation disables the device and every credential in one transaction.
- Authentication failures are distinguishable internally for logs and tests,
  but the future LAN layer must return generic responses.
- Credential copying marks the pasteboard as concealed. Clipboard capture now
  skips `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`,
  which also protects password-manager copies.

### Changed

- `DatabaseManager.transaction` is generic and can return a value, so
  conditional pairing-code consumption and its `changes()` check run inside one
  transaction.
- The Devices module is available; its roadmap placeholder and the
  corresponding section test were removed.
- Notes LAN/PWA work is now attributed to Phase 5B (API) and Phase 7 (PWA)
  instead of an undefined Phase 4B.

### Fixed

- The Dashboard status footnote and the Notes LAN copy in Settings now match the
  delivered phases: Devices is available, and LAN access is a Phase 5B
  deliverable rather than a future Phase 5 one. **Clear Local Cache** removes
  cached notes and folders only; Apple Notes is untouched.

### Notes

- No HTTP listener, Bonjour, or TLS exists yet. All pairing happens on the host;
  Phase 5B adds the LAN server and must reuse `DeviceAuthService`.
- Pairing codes alone are not request authentication. Protected LAN routes must
  require a device credential and a capability check.
- Per-IP rate limiting for pairing attempts is a Phase 5B requirement.
- Device credentials do not expire; revocation is explicit.
- The Devices UI was not clicked through manually in this environment; behavior
  is covered by 134 passing unit tests, including the relaunch lifecycle suite.

## [0.4.0] — Phase 4: Nexora Notes (local bridge)

### Added

- SQLite migration v3: `notes`, `note_folders`, and `note_sync_state`.
- Apple Notes adapter through native AppleScript automation (`NSAppleScript`),
  with the `com.apple.security.automation.apple-events` entitlement and
  `NSAppleEventsUsageDescription`.
- Manual sync with local cache, folder filter, and debounced search.
- Note creation in an existing folder.
- Plain-text editing with a source revision check before writing back.
- Conflict detection that preserves both the local draft and the Apple Notes
  version, with explicit **Keep My Version** / **Use Apple Notes Version**
  resolution.
- Notes screen, editor, new-note sheet, permission states, and Settings section.
- Tests for content conversion, repository behavior, sync, editing, creation,
  conflicts, pruning, and permission denial.

### Fixed

- The first Apple Notes sync now requests Automation access through
  `AEDeterminePermissionToAutomateTarget`. A sandboxed app that only sent an
  Apple Event was denied by the sandbox before macOS could prompt, which
  surfaced as a misleading `-600` ("Apple Notes did not respond"). Permission
  denial, a stuck prompt, and a missing Notes process now produce explicit
  errors, and the sync spinner cannot hang forever.
- Added the documented `com.apple.security.temporary-exception.apple-events`
  entitlement scoped to `com.apple.notes`. On macOS 26 the App Sandbox denies
  `appleevent-send` with only `com.apple.security.automation.apple-events`;
  macOS still asks for Automation consent on top of the exception.

### Notes

- Apple Notes remains the source of truth; the private Notes database is never
  accessed directly.
- Apple Notes is not contacted at launch. Sync is always user initiated, so
  macOS does not show an Automation prompt until the first sync.
- Saving an edit writes plain text and replaces rich formatting for that note.
  Images, tables, attachments, and handwriting are not supported yet.
- Notes LAN API and PWA access are deferred until Phase 5 provides per-device
  authentication.

## [0.3.0] — Phase 3: Nexora Files (local hybrid)

### Added

- SQLite migration v2: `indexed_files` metadata catalog and `file_index_state`.
- Google Drive for desktop folder selection through `NSOpenPanel`.
- App-scoped security-scoped bookmark persistence, restoration, and stale-bookmark recovery.
- Streaming metadata indexer with bounded batches, cancellation, and stale-row pruning.
- Files screen with Overview, Shared, Personal, Devices, Recent, and Favorites sections.
- Search, favorites, availability display, offline-policy display, and file actions
  (Open, Reveal in Finder, Copy Path).
- Settings section for the Files root, indexing, and clearing the local index.
- Tests for policy resolution, repository behavior, indexer metadata, and service orchestration.

### Notes

- Google Drive API/OAuth and incremental cloud change tracking are deferred; the
  Drive for desktop mount is the synchronization engine.
- Availability is a metadata heuristic for File Provider streamed files.
- Indexing reads metadata only and never uploads or downloads file contents.

## [0.2.0] — Phase 2: Nexora Clip

### Added

- SQLite migration v1: `clipboard_items` table with indexes.
- Native clipboard capture via `NSPasteboard`: text, rich text (RTF), URL, image,
  file references, and color.
- Change-count-based monitoring (0.75 s) with pause/resume and application exclusions.
- Local attachment storage for images, removed together with parent records.
- Clipboard history UI: search, preview, pin, delete, clear, copy back to pasteboard.
- Retention cleanup with pinned-item exemption.
- Settings screen for capture toggle, retention, and exclusions.
- 25 additional tests (49 total) covering repository, capture, paste, and service flows.

### Notes

- No synthetic Cmd+V; copying to the pasteboard is the supported paste action.
- Clipboard data remains local-only.

## [0.1.0] — Phase 1: Application Foundation

### Added

- SwiftUI application shell with sidebar navigation and Overview dashboard.
- Core composition root (`AppEnvironment`) with explicit dependency injection.
- `ConfigurationManager` backed by `UserDefaults` for non-secret preferences.
- Structured OSLog logging with levels, categories, and private metadata.
- SQLite `DatabaseManager` actor: initialization, WAL configuration, schema
  versioning via `PRAGMA user_version`, migration runner, transactions, and queries.
- `ModuleRegistry` with lifecycle statuses and a placeholder module catalog.
- Unit tests covering database, configuration, module registry, and environment bootstrap.

### Notes

- No external package dependencies.
- No clipboard engine, no third-party code.
- Feature modules are placeholders only.
