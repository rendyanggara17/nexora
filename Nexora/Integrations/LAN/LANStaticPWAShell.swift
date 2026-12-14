import Foundation

/// Serves the minimal static PWA shell hosted by Phase 5B.
///
/// Contains zero user data or embedded credentials; full interactive PWA
/// workflows belong to Phase 7.
enum LANStaticPWAShell {
    static func response(for path: String) -> HTTPResponse? {
        switch path {
        case "/", "/index.html":
            return HTTPResponse.text(
                200,
                contentType: "text/html; charset=utf-8",
                body: indexHTML,
                headers: ["Cache-Control": "no-cache"]
            )
        case "/styles.css":
            return HTTPResponse.text(
                200,
                contentType: "text/css; charset=utf-8",
                body: stylesCSS,
                headers: ["Cache-Control": "no-cache"]
            )
        case "/app.js":
            return HTTPResponse.text(
                200,
                contentType: "application/javascript; charset=utf-8",
                body: appJS,
                headers: ["Cache-Control": "no-cache"]
            )
        case "/manifest.webmanifest":
            return HTTPResponse.text(
                200,
                contentType: "application/manifest+json; charset=utf-8",
                body: manifestJSON,
                headers: ["Cache-Control": "no-cache"]
            )
        case "/sw.js":
            return HTTPResponse.text(
                200,
                contentType: "application/javascript; charset=utf-8",
                body: serviceWorkerJS,
                headers: ["Cache-Control": "no-cache"]
            )
        default:
            return nil
        }
    }

    private static let indexHTML = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
      <meta name="theme-color" content="#3b6cf6" media="(prefers-color-scheme: light)">
      <meta name="theme-color" content="#0b1020" media="(prefers-color-scheme: dark)">
      <meta name="color-scheme" content="light dark">
      <meta name="apple-mobile-web-app-capable" content="yes">
      <meta name="apple-mobile-web-app-status-bar-style" content="default">
      <title>Nexora — LAN Client</title>
      <link rel="manifest" href="/manifest.webmanifest">
      <link rel="stylesheet" href="/styles.css">
    </head>
    <body>
      <main class="container">
        <header class="header">
          <div class="brand">
            <span class="logo" aria-hidden="true">N</span>
            <div>
              <h1>Nexora</h1>
              <p class="subtitle">Your files, notes, and devices on the local network</p>
            </div>
          </div>
          <div class="header-actions">
            <button type="button" id="header-disconnect" class="secondary small" hidden>Disconnect</button>
            <span id="connection-badge" class="badge">Disconnected</span>
          </div>
        </header>

        <section class="card auth-card" id="auth-card">
          <div class="section-head">
            <h2>Connect Device</h2>
            <span class="pill">Local network only</span>
          </div>
          <p class="muted">Pair with a one-time code from the Nexora host app, or paste an existing device credential.</p>
          <div class="grid">
            <form id="pair-form" class="stack">
              <h3>Pair with Code</h3>
              <label>Pairing Code <input id="pair-code" placeholder="ABCD-EFGH" autocomplete="off" required></label>
              <label>Device Name <input id="pair-name" placeholder="Huawei MatePad" required></label>
              <label>Platform
                <select id="pair-platform">
                  <option value="harmonyOS">HarmonyOS</option>
                  <option value="android">Android</option>
                  <option value="iOS">iPhone / iPad</option>
                  <option value="macOS">macOS</option>
                  <option value="web">Web / PWA</option>
                </select>
              </label>
              <button type="submit">Pair &amp; Connect</button>
            </form>

            <form id="token-form" class="stack">
              <h3>Use Existing Credential</h3>
              <label>Bearer Token <input id="bearer-token" type="password" placeholder="nxr_..." autocomplete="off" required></label>
              <button type="submit">Connect with Token</button>
              <button type="button" id="disconnect-btn" class="secondary">Clear Stored Token</button>
            </form>
          </div>
          <p id="auth-message" class="message" role="status"></p>
        </section>

        <nav id="tab-bar" class="tabs" hidden>
          <button type="button" class="tab active" data-tab="overview">Overview</button>
          <button type="button" class="tab" data-tab="home" hidden>Home</button>
          <button type="button" class="tab" data-tab="notes" hidden>Notes</button>
          <button type="button" class="tab" data-tab="files" hidden>Files</button>
          <button type="button" class="tab" data-tab="stock" hidden>Stock</button>
          <button type="button" class="tab" data-tab="clip" hidden>Clipboard</button>
          <button type="button" class="tab" data-tab="share" hidden>Shared</button>
        </nav>

        <section class="card" id="status-card" data-panel="overview" hidden>
          <div class="section-head">
            <h2>Overview</h2>
            <button type="button" id="refresh-btn" class="secondary">Refresh</button>
          </div>
          <div id="status-summary" class="summary"></div>
          <details class="raw">
            <summary>Raw response</summary>
            <pre id="status-output" class="code"></pre>
          </details>
        </section>

        <section class="card" id="home-card" data-panel="home" hidden>
          <div class="section-head">
            <h2>Home</h2>
            <button type="button" id="home-refresh" class="secondary">Refresh</button>
          </div>
          <p class="muted">Rooms, latest endpoint state, scenes, and schedules.</p>
          <div id="home-scenes" class="home-scenes"></div>
          <div id="home-list" class="list"></div>
          <div id="home-schedules" class="list home-schedules"></div>
          <p id="home-message" class="message" role="status"></p>
        </section>

        <section class="card" id="notes-card" data-panel="notes" hidden>
          <div class="section-head">
            <h2>Notes</h2>
            <input id="notes-search" placeholder="Search notes...">
          </div>
          <div id="notes-list" class="list"></div>
        </section>

        <section class="card" id="files-card" data-panel="files" hidden>
          <div class="section-head">
            <h2>Files Index</h2>
            <input id="files-search" placeholder="Search files...">
          </div>
          <div id="files-list" class="list"></div>
        </section>

        <section class="card" id="stock-card" data-panel="stock" hidden>
          <div class="section-head">
            <h2>Stock</h2>
            <button type="button" id="stock-refresh" class="secondary">Refresh</button>
          </div>
          <p class="muted">Read-only Yahoo Finance quotes from the paired Mac. Watchlists are informational, never holdings or orders.</p>
          <div class="stock-toolbar">
            <select id="stock-watchlist" aria-label="Watchlist"></select>
            <div id="stock-ranges" class="stock-ranges" role="group" aria-label="Chart range"></div>
          </div>
          <div id="stock-chart" class="stock-chart" hidden>
            <div class="stock-chart-head">
              <div class="stock-chart-heading">
                <div id="stock-chart-title" class="stock-chart-title"></div>
                <div id="stock-chart-meta" class="row-meta"></div>
              </div>
              <button type="button" id="stock-chart-close" class="secondary small">Close</button>
            </div>
            <div id="stock-chart-body" class="stock-chart-body"></div>
          </div>
          <div id="stock-list" class="list"></div>
          <p id="stock-message" class="message" role="status"></p>
        </section>

        <section class="card" id="clip-card" data-panel="clip" hidden>
          <div class="section-head">
            <h2>Clipboard</h2>
            <input id="clip-search" placeholder="Search clipboard...">
          </div>
          <p class="muted">History from the paired Mac. Tap an item to read it, copy the text into this device, or send it back to the Mac clipboard.</p>
          <div id="clip-list" class="list"></div>
          <p id="clip-message" class="message" role="status"></p>
        </section>

        <section class="card" id="share-card" data-panel="share" hidden>
          <div class="section-head">
            <h2>Shared Folder</h2>
            <div class="share-actions">
              <input id="share-file" type="file" multiple hidden>
              <button type="button" id="share-upload" class="secondary" hidden>Upload</button>
              <button type="button" id="share-up" class="secondary">Up</button>
            </div>
          </div>
          <p class="muted">Browse, download, upload, and manage files in the Mac's shared folder. Works in the Huawei browser — no SMB client needed.</p>
          <p id="share-path" class="path-chip"></p>
          <div id="share-list" class="list"></div>
          <p id="share-message" class="message" role="status"></p>
        </section>
      </main>

      <div id="media-modal" class="media-modal" hidden>
        <div class="media-backdrop" data-media-close></div>
        <div class="media-dialog" role="dialog" aria-modal="true" aria-labelledby="media-title">
          <div class="media-head">
            <div class="media-heading">
              <div id="media-title" class="media-title">Preview</div>
              <div id="media-meta" class="row-meta"></div>
            </div>
            <button type="button" id="media-close" class="secondary small" data-media-close>Close</button>
          </div>
          <div id="media-body" class="media-body"></div>
          <p id="media-message" class="message" role="status"></p>
          <div class="media-actions">
            <button type="button" id="media-download" class="secondary small">Download</button>
          </div>
        </div>
      </div>

      <script src="/app.js"></script>
    </body>
    </html>
    """

    private static let stylesCSS = """
    :root {
      color-scheme: light dark;
      --bg: #eef2fa;
      --glow-a: rgba(59, 108, 246, 0.18);
      --glow-b: rgba(139, 92, 246, 0.14);
      --card: rgba(255, 255, 255, 0.82);
      --card-solid: #ffffff;
      --field: rgba(15, 23, 42, 0.04);
      --text: #0f172a;
      --muted: #5b6679;
      --border: rgba(15, 23, 42, 0.10);
      --accent: #3b6cf6;
      --accent-2: #8b5cf6;
      --accent-contrast: #ffffff;
      --good: #16a34a;
      --warn: #d97706;
      --bad: #dc2626;
      --shadow: 0 24px 60px -36px rgba(15, 23, 42, 0.55);
      --shadow-soft: 0 14px 34px -28px rgba(15, 23, 42, 0.45);
      --focus: rgba(59, 108, 246, 0.18);
      --radius: 20px;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #080c18;
        --glow-a: rgba(96, 165, 250, 0.14);
        --glow-b: rgba(167, 139, 250, 0.12);
        --card: rgba(18, 24, 42, 0.84);
        --card-solid: #121a2c;
        --field: rgba(148, 163, 184, 0.09);
        --text: #e9eefb;
        --muted: #94a3b8;
        --border: rgba(148, 163, 184, 0.18);
        --accent: #78a2ff;
        --accent-2: #b197fc;
        --accent-contrast: #08101f;
        --good: #4ade80;
        --warn: #fbbf24;
        --bad: #f87171;
        --shadow: 0 28px 70px -40px rgba(0, 0, 0, 0.9);
        --shadow-soft: 0 16px 40px -30px rgba(0, 0, 0, 0.9);
        --focus: rgba(120, 162, 255, 0.22);
      }
    }
    * { box-sizing: border-box; }
    [hidden] { display: none !important; }
    html { -webkit-text-size-adjust: 100%; }
    body {
      margin: 0;
      min-height: 100vh;
      overflow-x: hidden;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, sans-serif;
      background:
        radial-gradient(900px 520px at 8% -12%, var(--glow-a), transparent 62%),
        radial-gradient(800px 460px at 100% 0%, var(--glow-b), transparent 58%),
        var(--bg);
      background-attachment: fixed;
      color: var(--text);
      line-height: 1.5;
      font-feature-settings: "kern" 1, "liga" 1;
    }
    body.modal-open { overflow: hidden; }
    ::selection { background: var(--accent); color: var(--accent-contrast); }
    :focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
    .container {
      max-width: 980px;
      margin: 0 auto;
      padding: max(24px, env(safe-area-inset-top)) 18px 56px;
    }
    .header { display: flex; justify-content: space-between; align-items: center; gap: 16px; margin-bottom: 22px; flex-wrap: wrap; }
    .brand { display: flex; align-items: center; gap: 12px; min-width: 0; }
    .logo {
      width: 46px;
      height: 46px;
      flex: 0 0 auto;
      display: grid;
      place-items: center;
      border-radius: 15px;
      font-size: 1.25rem;
      font-weight: 800;
      letter-spacing: -0.04em;
      color: var(--accent-contrast);
      background: linear-gradient(135deg, var(--accent), var(--accent-2));
      box-shadow: 0 14px 30px -16px var(--accent);
    }
    h1 { margin: 0; font-size: 1.55rem; letter-spacing: -0.035em; }
    h2 { margin: 0; font-size: 1.1rem; letter-spacing: -0.015em; }
    h3 { margin: 0 0 8px; font-size: 0.9rem; text-transform: uppercase; letter-spacing: 0.08em; color: var(--muted); }
    .subtitle, .muted { margin: 0; color: var(--muted); font-size: 0.9rem; }
    .subtitle { max-width: 42ch; }
    .header-actions { display: flex; align-items: center; gap: 8px; }
    .badge {
      display: inline-flex;
      align-items: center;
      gap: 7px;
      padding: 6px 12px;
      border-radius: 999px;
      font-size: 0.78rem;
      font-weight: 600;
      color: var(--muted);
      background: var(--card);
      border: 1px solid var(--border);
      backdrop-filter: blur(14px);
      -webkit-backdrop-filter: blur(14px);
    }
    .badge::before {
      content: "";
      width: 7px;
      height: 7px;
      border-radius: 50%;
      background: var(--warn);
      box-shadow: 0 0 0 3px color-mix(in srgb, var(--warn) 22%, transparent);
    }
    .badge.online { color: var(--text); }
    .badge.online::before { background: var(--good); box-shadow: 0 0 0 3px color-mix(in srgb, var(--good) 22%, transparent); }
    .badge.error::before { background: var(--bad); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bad) 22%, transparent); }
    .pill {
      padding: 4px 10px;
      border-radius: 999px;
      font-size: 0.72rem;
      font-weight: 600;
      letter-spacing: 0.02em;
      color: var(--accent);
      background: color-mix(in srgb, var(--accent) 10%, transparent);
      border: 1px solid color-mix(in srgb, var(--accent) 24%, transparent);
      white-space: nowrap;
    }
    .card {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: var(--radius);
      padding: 20px;
      margin-bottom: 16px;
      box-shadow: var(--shadow);
      backdrop-filter: blur(18px);
      -webkit-backdrop-filter: blur(18px);
    }
    .auth-card { padding-bottom: 18px; }
    .tabs {
      display: flex;
      gap: 4px;
      margin-bottom: 16px;
      padding: 5px;
      border: 1px solid var(--border);
      border-radius: 999px;
      background: var(--card);
      box-shadow: var(--shadow-soft);
      backdrop-filter: blur(18px);
      -webkit-backdrop-filter: blur(18px);
      overflow-x: auto;
      max-width: 100%;
      position: sticky;
      top: max(8px, env(safe-area-inset-top));
      z-index: 5;
      scrollbar-width: none;
    }
    .tabs::-webkit-scrollbar { display: none; }
    .tab {
      flex: 1 0 auto;
      background: transparent;
      color: var(--muted);
      border: none;
      border-radius: 999px;
      padding: 9px 18px;
      font-weight: 600;
      font-size: 0.9rem;
      white-space: nowrap;
      cursor: pointer;
      box-shadow: none;
      transition: color 0.15s ease, background 0.15s ease, box-shadow 0.15s ease;
    }
    .tab:hover { color: var(--text); background: var(--field); }
    .tab.active {
      background: linear-gradient(135deg, var(--accent), var(--accent-2));
      color: var(--accent-contrast);
      box-shadow: 0 10px 22px -14px var(--accent);
    }
    .summary { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 10px; }
    .summary-item {
      background: linear-gradient(160deg, var(--field), transparent 90%);
      border: 1px solid var(--border);
      border-radius: 14px;
      padding: 12px 14px;
      min-width: 0;
    }
    .summary-label {
      font-size: 0.7rem;
      color: var(--muted);
      text-transform: uppercase;
      letter-spacing: 0.08em;
      font-weight: 600;
    }
    .summary-value { font-weight: 600; margin-top: 3px; overflow-wrap: anywhere; }
    .raw { margin-top: 14px; }
    .raw summary { cursor: pointer; font-size: 0.85rem; color: var(--muted); user-select: none; }
    .raw summary:hover { color: var(--text); }
    .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 18px; margin-top: 14px; }
    .stack { display: flex; flex-direction: column; gap: 10px; }
    label { display: flex; flex-direction: column; gap: 5px; font-size: 0.82rem; font-weight: 600; color: var(--muted); }
    input, select, button {
      font: inherit;
      padding: 10px 12px;
      border-radius: 11px;
      border: 1px solid var(--border);
      background: var(--field);
      color: var(--text);
      min-width: 0;
    }
    input::placeholder { color: var(--muted); opacity: 0.8; }
    input, select { transition: border-color 0.15s ease, box-shadow 0.15s ease, background 0.15s ease; }
    input:focus, select:focus {
      outline: none;
      border-color: var(--accent);
      background: var(--card-solid);
      box-shadow: 0 0 0 4px var(--focus);
    }
    button {
      background: linear-gradient(135deg, var(--accent), var(--accent-2));
      color: var(--accent-contrast);
      border: 1px solid transparent;
      cursor: pointer;
      font-weight: 650;
      transition: transform 0.15s ease, box-shadow 0.15s ease, filter 0.15s ease;
      box-shadow: 0 12px 24px -16px var(--accent);
    }
    button:hover { transform: translateY(-1px); filter: saturate(1.08); }
    button:active { transform: translateY(0); }
    button.secondary {
      background: var(--card-solid);
      color: var(--text);
      border: 1px solid var(--border);
      box-shadow: none;
    }
    button.secondary:hover { border-color: var(--accent); color: var(--accent); }
    button.small { padding: 6px 10px; font-size: 0.78rem; border-radius: 9px; }
    .section-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; margin-bottom: 14px; flex-wrap: wrap; }
    .section-head input { width: min(260px, 100%); }
    .code {
      background: var(--field);
      border: 1px solid var(--border);
      padding: 12px;
      border-radius: 12px;
      overflow-x: auto;
      font-size: 0.8rem;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    }
    .list { display: flex; flex-direction: column; gap: 8px; }
    .list > .muted {
      padding: 26px 16px;
      text-align: center;
      border: 1px dashed var(--border);
      border-radius: 14px;
      background: var(--field);
    }
    .row {
      background: var(--card-solid);
      border: 1px solid var(--border);
      border-radius: 14px;
      padding: 12px 14px;
      transition: border-color 0.15s ease, transform 0.15s ease, box-shadow 0.15s ease;
    }
    .row:hover {
      border-color: color-mix(in srgb, var(--accent) 45%, var(--border));
      box-shadow: var(--shadow-soft);
      transform: translateY(-1px);
    }
    .row-title { font-weight: 650; letter-spacing: -0.01em; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .row-meta { font-size: 0.8rem; color: var(--muted); overflow-wrap: anywhere; }
    .clip-detail {
      margin-top: 10px;
      padding-top: 10px;
      border-top: 1px solid var(--border);
      display: flex;
      flex-direction: column;
      gap: 10px;
    }
    .clip-text {
      margin: 0;
      white-space: pre-wrap;
      overflow-wrap: anywhere;
      font-size: 0.85rem;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      max-height: 320px;
      overflow-y: auto;
    }
    .clip-actions { display: flex; flex-wrap: wrap; gap: 8px; }
    .clip-row { cursor: pointer; }
    .clip-kind {
      display: inline-block;
      font-size: 0.68rem;
      text-transform: uppercase;
      letter-spacing: 0.06em;
      font-weight: 650;
      color: var(--accent);
      margin-right: 6px;
    }
    .stock-toolbar {
      display: flex;
      align-items: center;
      gap: 10px;
      flex-wrap: wrap;
      margin: 12px 0 14px;
    }
    .stock-toolbar select { min-width: 170px; max-width: 100%; }
    .stock-ranges {
      display: inline-flex;
      gap: 3px;
      padding: 3px;
      border-radius: 11px;
      background: var(--field);
      border: 1px solid var(--border);
    }
    .stock-ranges button {
      padding: 5px 9px;
      border-radius: 8px;
      background: transparent;
      color: var(--muted);
      box-shadow: none;
      font-size: 0.76rem;
      line-height: 1.2;
    }
    .stock-ranges button:hover { color: var(--text); }
    .stock-ranges button.active {
      background: var(--card-solid);
      color: var(--text);
      box-shadow: var(--shadow-soft);
    }
    .stock-row {
      display: grid;
      grid-template-columns: minmax(0, 1fr) auto;
      align-items: center;
      gap: 10px;
      cursor: pointer;
    }
    .stock-id { min-width: 0; }
    .stock-symbol { font-weight: 650; letter-spacing: -0.01em; }
    .stock-name {
      font-size: 0.78rem;
      color: var(--muted);
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .stock-side {
      display: flex;
      align-items: center;
      gap: 10px;
      font-variant-numeric: tabular-nums;
    }
    .stock-price { text-align: right; font-weight: 650; font-size: 0.92rem; }
    .stock-change { text-align: right; font-size: 0.76rem; }
    .stock-change.up { color: var(--good); }
    .stock-change.down { color: var(--bad); }
    .stock-spark { width: 74px; height: 24px; flex: none; }
    .stock-spark polyline { fill: none; stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
    .stock-chart {
      margin: 0 0 14px;
      padding: 12px 14px;
      border: 1px solid var(--border);
      border-radius: 14px;
      background: var(--field);
    }
    .stock-chart-head {
      display: flex;
      align-items: flex-start;
      justify-content: space-between;
      gap: 10px;
      margin-bottom: 8px;
    }
    .stock-chart-heading { min-width: 0; }
    .stock-chart-title { font-weight: 700; letter-spacing: -0.01em; }
    .stock-chart-body svg { display: block; width: 100%; height: 150px; overflow: visible; }
    .stock-chart-empty { padding: 24px 10px; text-align: center; }
    @media (max-width: 640px) {
      .stock-spark { display: none; }
      .stock-toolbar select { flex: 1 1 150px; min-width: 0; }
    }
    .share-row { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; align-items: center; gap: 12px; }
    .share-row button { white-space: nowrap; }
    .item-icon {
      width: 38px;
      height: 38px;
      display: grid;
      place-items: center;
      border-radius: 11px;
      color: var(--accent);
      background: color-mix(in srgb, var(--accent) 10%, transparent);
      border: 1px solid color-mix(in srgb, var(--accent) 20%, transparent);
    }
    .item-icon.folder {
      color: var(--accent-2);
      background: color-mix(in srgb, var(--accent-2) 12%, transparent);
      border-color: color-mix(in srgb, var(--accent-2) 24%, transparent);
    }
    .item-text { min-width: 0; }
    .share-actions { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
    .row-actions { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; justify-content: flex-end; }
    .path-chip {
      display: inline-flex;
      align-items: center;
      max-width: 100%;
      margin: 10px 0 12px;
      padding: 6px 11px;
      border-radius: 9px;
      background: var(--field);
      border: 1px solid var(--border);
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.8rem;
      color: var(--muted);
      overflow-wrap: anywhere;
    }
    .message { margin: 12px 0 0; font-size: 0.86rem; color: var(--muted); }
    .home-scenes { display: flex; flex-wrap: wrap; gap: 8px; margin: 12px 0; }
    .home-scenes button { white-space: nowrap; }
    .home-group {
      display: flex;
      flex-direction: column;
      gap: 8px;
      padding: 12px 14px;
      border: 1px solid var(--border);
      border-radius: 14px;
      background: var(--card-solid);
    }
    .home-group-head { display: flex; flex-direction: column; gap: 2px; }
    .home-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      padding-top: 8px;
      border-top: 1px solid var(--border);
    }
    .home-row-name { font-size: 0.9rem; font-weight: 600; }
    .home-stepper { display: inline-flex; align-items: center; gap: 8px; }
    .home-stepper span {
      min-width: 30px;
      text-align: center;
      font-variant-numeric: tabular-nums;
      font-weight: 650;
    }
    .home-schedules .row { padding: 10px 12px; }
    .home-schedules .row-title { font-size: 0.9rem; }
    .media-modal {
      position: fixed;
      inset: 0;
      z-index: 50;
      display: grid;
      place-items: center;
      padding: 18px;
    }
    .media-modal[hidden] { display: none; }
    .media-backdrop {
      position: absolute;
      inset: 0;
      background: rgba(4, 8, 18, 0.64);
      backdrop-filter: blur(8px);
      -webkit-backdrop-filter: blur(8px);
    }
    .media-dialog {
      position: relative;
      width: min(920px, 100%);
      max-height: min(90vh, 920px);
      display: flex;
      flex-direction: column;
      gap: 12px;
      padding: 16px;
      border-radius: 22px;
      border: 1px solid var(--border);
      background: var(--card-solid);
      box-shadow: var(--shadow);
      animation: media-in 0.18s ease-out;
    }
    @keyframes media-in {
      from { opacity: 0; transform: translateY(8px) scale(0.985); }
      to { opacity: 1; transform: none; }
    }
    .media-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 12px; }
    .media-heading { min-width: 0; }
    .media-title {
      font-weight: 700;
      font-size: 1.02rem;
      letter-spacing: -0.015em;
      overflow-wrap: anywhere;
    }
    .media-body {
      min-height: 120px;
      display: grid;
      place-items: center;
      overflow: hidden;
      border-radius: 16px;
      border: 1px solid var(--border);
      background: #05070d;
    }
    .media-body video,
    .media-body img {
      display: block;
      max-width: 100%;
      max-height: min(68vh, 720px);
      background: #000;
    }
    .media-body audio { width: 100%; padding: 18px; }
    .media-body .muted { padding: 44px 20px; text-align: center; }
    .media-actions { display: flex; justify-content: flex-end; gap: 8px; }
    @media (max-width: 640px) {
      .media-modal { padding: 10px; }
      .media-dialog { padding: 12px; border-radius: 18px; max-height: 94vh; }
      .media-body video, .media-body img { max-height: 58vh; }
      .media-actions { justify-content: stretch; }
      .media-actions button { flex: 1; }
    }
    @media (max-width: 640px) {
      .container { padding: 18px 12px 44px; }
      .header { align-items: center; }
      .header-actions { flex-direction: row; align-items: center; }
      .card { padding: 16px; border-radius: 18px; }
      .auth-card .section-head { align-items: flex-start; }
      .grid { grid-template-columns: 1fr; }
      .section-head input { width: 100%; }
      .share-row { grid-template-columns: auto minmax(0, 1fr); }
      .share-row .row-actions { grid-column: 1 / -1; justify-content: flex-start; }
      h1 { font-size: 1.35rem; }
      .logo { width: 40px; height: 40px; border-radius: 13px; }
      .tab { flex: 1 1 auto; padding: 8px 12px; font-size: 0.84rem; }
      .summary { grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); }
    }
    @media (prefers-reduced-motion: reduce) {
      *, *::before, *::after { transition: none !important; }
    }
    """

    private static let appJS = """
    (() => {
      const TOKEN_KEY = "nexora.lan.token";
      const badge = document.getElementById("connection-badge");
      const authMessage = document.getElementById("auth-message");
      const authCard = document.getElementById("auth-card");
      const statusCard = document.getElementById("status-card");
      const statusSummary = document.getElementById("status-summary");
      const statusOutput = document.getElementById("status-output");
      const tabBar = document.getElementById("tab-bar");
      const tabButtons = Array.from(document.querySelectorAll(".tab"));
      const panels = Array.from(document.querySelectorAll("[data-panel]"));
      const headerDisconnect = document.getElementById("header-disconnect");
      const notesList = document.getElementById("notes-list");
      const filesList = document.getElementById("files-list");
      const notesSearch = document.getElementById("notes-search");
      const filesSearch = document.getElementById("files-search");
      const clipList = document.getElementById("clip-list");
      const clipSearch = document.getElementById("clip-search");
      const clipMessage = document.getElementById("clip-message");
      const stockList = document.getElementById("stock-list");
      const stockWatchlist = document.getElementById("stock-watchlist");
      const stockRanges = document.getElementById("stock-ranges");
      const stockRefresh = document.getElementById("stock-refresh");
      const stockMessage = document.getElementById("stock-message");
      const stockChart = document.getElementById("stock-chart");
      const stockChartTitle = document.getElementById("stock-chart-title");
      const stockChartMeta = document.getElementById("stock-chart-meta");
      const stockChartBody = document.getElementById("stock-chart-body");
      const stockChartClose = document.getElementById("stock-chart-close");
      const homeList = document.getElementById("home-list");
      const homeScenes = document.getElementById("home-scenes");
      const homeSchedules = document.getElementById("home-schedules");
      const homeMessage = document.getElementById("home-message");
      const shareCard = document.getElementById("share-card");
      const shareList = document.getElementById("share-list");
      const sharePathLabel = document.getElementById("share-path");
      const shareMessage = document.getElementById("share-message");
      const shareUp = document.getElementById("share-up");
      const shareFile = document.getElementById("share-file");
      const shareUpload = document.getElementById("share-upload");
      const mediaModal = document.getElementById("media-modal");
      const mediaTitle = document.getElementById("media-title");
      const mediaMeta = document.getElementById("media-meta");
      const mediaBody = document.getElementById("media-body");
      const mediaMessage = document.getElementById("media-message");
      const mediaClose = document.getElementById("media-close");
      const mediaDownload = document.getElementById("media-download");

      let sharePath = "";
      let capabilities = [];
      let connected = false;
      let activeTab = "overview";
      let mediaItem = null;
      let mediaObjectURL = "";
      const STOCK_RANGES = [["1d", "1D"], ["1mo", "1M"], ["6mo", "6M"], ["ytd", "YTD"], ["1y", "1Y"]];
      let stockRange = "1mo";
      let stockWatchlistSignature = "";

      const getToken = () => localStorage.getItem(TOKEN_KEY) || "";
      const setToken = (t) => t ? localStorage.setItem(TOKEN_KEY, t) : localStorage.removeItem(TOKEN_KEY);

      function setBadge(text, state) {
        badge.textContent = text;
        badge.classList.toggle("online", state === "online");
        badge.classList.toggle("error", state === "error");
      }

      async function api(path, options = {}) {
        const token = getToken();
        const headers = Object.assign({}, options.headers || {});
        if (token) headers["Authorization"] = "Bearer " + token;
        const res = await fetch(path, Object.assign({}, options, { headers }));
        const data = await res.json().catch(() => ({}));
        return { status: res.status, ok: res.ok, data };
      }

      function renderRows(container, items, buildRow) {
        container.replaceChildren();
        if (!items || items.length === 0) {
          const empty = document.createElement("p");
          empty.className = "muted";
          empty.textContent = "No items.";
          container.appendChild(empty);
          return;
        }
        items.forEach((item) => container.appendChild(buildRow(item)));
      }

      function formatSize(bytes) {
        if (!bytes) return "0 B";
        const units = ["B", "KB", "MB", "GB"];
        const index = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
        return (bytes / Math.pow(1024, index)).toFixed(index === 0 ? 0 : 1) + " " + units[index];
      }

      function parentPath(path) {
        if (!path) return "";
        const parts = path.split("/").filter(Boolean);
        parts.pop();
        return parts.join("/");
      }

      function itemIcon(isDirectory) {
        const span = document.createElement("span");
        span.className = "item-icon" + (isDirectory ? " folder" : "");
        span.setAttribute("aria-hidden", "true");
        span.innerHTML = isDirectory
          ? '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/></svg>'
          : '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/></svg>';
        return span;
      }

      async function downloadShareFile(path, name, messageEl = shareMessage) {
        messageEl.textContent = "Downloading " + name + "...";
        const token = getToken();
        const res = await fetch("/api/v1/share/download?path=" + encodeURIComponent(path), {
          headers: token ? { "Authorization": "Bearer " + token } : {}
        });
        if (!res.ok) {
          messageEl.textContent = "Download failed (" + res.status + ").";
          return;
        }
        const blob = await res.blob();
        const url = URL.createObjectURL(blob);
        const link = document.createElement("a");
        link.href = url;
        link.download = name;
        document.body.appendChild(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(url), 60000);
        messageEl.textContent = "Downloaded " + name + ".";
      }

      function mediaKind(name) {
        const ext = (name.split(".").pop() || "").toLowerCase();
        if (["mp4", "m4v", "mov", "webm"].includes(ext)) return "video";
        if (["mp3", "m4a", "aac", "wav", "ogg", "oga", "flac", "opus"].includes(ext)) return "audio";
        if (["jpg", "jpeg", "png", "gif", "webp", "avif", "bmp", "heic", "heif"].includes(ext)) {
          return "image";
        }
        return "";
      }

      function mediaKindLabel(kind) {
        if (kind === "video") return "Video";
        if (kind === "audio") return "Audio";
        return "Image";
      }

      function mediaURL(item) {
        return "/api/v1/share/download?path=" + encodeURIComponent(item.relativePath) + "&inline=true";
      }

      function buildMediaElement(kind, source) {
        if (kind === "image") {
          const image = document.createElement("img");
          image.alt = "";
          image.src = source;
          return image;
        }

        const media = document.createElement(kind === "video" ? "video" : "audio");
        media.controls = true;
        media.preload = "metadata";
        media.src = source;
        if (kind === "video") {
          media.playsInline = true;
          media.setAttribute("playsinline", "");
        }
        return media;
      }

      async function canStreamWithCookie(url) {
        try {
          const res = await fetch(url, {
            headers: { "Range": "bytes=0-0" },
            credentials: "same-origin"
          });
          const ok = res.ok || res.status === 206;
          if (res.body) {
            try { await res.body.cancel(); } catch (_) {}
          }
          return ok;
        } catch (_) {
          return false;
        }
      }

      async function playFromBlob(item, kind) {
        mediaMessage.textContent = "Loading " + item.name + " into the browser...";
        const token = getToken();
        const res = await fetch("/api/v1/share/download?path=" + encodeURIComponent(item.relativePath), {
          headers: token ? { "Authorization": "Bearer " + token } : {}
        });
        if (!res.ok) {
          mediaMessage.textContent = shareFailure("Preview", res);
          return;
        }
        const blob = await res.blob();
        if (mediaModal.hidden || mediaItem !== item) return;

        if (mediaObjectURL) URL.revokeObjectURL(mediaObjectURL);
        mediaObjectURL = URL.createObjectURL(blob);
        const element = buildMediaElement(kind, mediaObjectURL);
        element.addEventListener("error", () => {
          mediaMessage.textContent = "This browser cannot play this codec. Try MP4/H.264 or download it.";
        });
        mediaBody.replaceChildren(element);
        mediaMessage.textContent = item.byteSize > 64 * 1024 * 1024
          ? "Playing from browser memory; very large files may be slow."
          : "";
      }

      async function openMediaPlayer(item, kind) {
        closeMediaPlayer();
        mediaItem = item;
        mediaTitle.textContent = item.name;
        mediaMeta.textContent = mediaKindLabel(kind) + " · " + formatSize(item.byteSize);
        mediaMessage.textContent = "";
        mediaModal.hidden = false;
        document.body.classList.add("modal-open");
        mediaClose.focus();

        const loading = document.createElement("p");
        loading.className = "muted";
        loading.textContent = "Loading player...";
        mediaBody.replaceChildren(loading);

        const url = mediaURL(item);
        const native = await canStreamWithCookie(url);
        if (mediaModal.hidden || mediaItem !== item) return;

        if (!native) {
          await playFromBlob(item, kind);
          return;
        }

        const element = buildMediaElement(kind, url);
        element.addEventListener("error", () => {
          mediaMessage.textContent = "This browser cannot play this codec. Try MP4/H.264 or download it.";
        });
        mediaBody.replaceChildren(element);
      }

      function closeMediaPlayer() {
        const media = mediaBody.querySelector("video, audio");
        if (media) {
          media.pause();
          media.removeAttribute("src");
          media.load();
        }
        if (mediaObjectURL) {
          URL.revokeObjectURL(mediaObjectURL);
          mediaObjectURL = "";
        }
        mediaBody.replaceChildren();
        mediaModal.hidden = true;
        document.body.classList.remove("modal-open");
        mediaItem = null;
        mediaMessage.textContent = "";
      }

      function shareFailure(action, res) {
        if (res.status === 403 && res.data && res.data.error === "permission_denied") {
          return action + " blocked by a folder rule on the Mac.";
        }
        if (res.status === 403) {
          return action + " not permitted for this device.";
        }
        return action + " failed (" + res.status + "): " + ((res.data && res.data.error) || "error");
      }

      async function uploadShareFile(target, file, overwrite) {
        const token = getToken();
        const res = await fetch(
          "/api/v1/share/upload?path=" + encodeURIComponent(target) + "&overwrite=" + (overwrite ? "true" : "false"),
          {
            method: "POST",
            headers: Object.assign(
              { "Content-Type": "application/octet-stream" },
              token ? { "Authorization": "Bearer " + token } : {}
            ),
            body: file
          }
        );
        const data = await res.json().catch(() => ({}));
        return { ok: res.ok, status: res.status, data };
      }

      async function uploadShareFiles(fileList) {
        if (!fileList || fileList.length === 0) return;

        for (const file of fileList) {
          const target = (sharePath ? sharePath + "/" : "") + file.name;
          shareMessage.textContent = "Uploading " + file.name + "...";
          let res = await uploadShareFile(target, file, false);

          if (res.status === 409) {
            if (!confirm(file.name + " already exists. Overwrite?")) continue;
            res = await uploadShareFile(target, file, true);
          }

          if (!res.ok) {
            shareMessage.textContent = shareFailure("Upload", res);
            return;
          }
        }

        shareFile.value = "";
        shareMessage.textContent = "Upload complete.";
        await loadShare();
      }

      async function renameShareItem(item) {
        const newName = prompt("Rename to", item.name);
        if (!newName || newName === item.name) return;

        const parent = parentPath(item.relativePath);
        const target = (parent ? parent + "/" : "") + newName;
        const res = await api(
          "/api/v1/share/rename?path=" + encodeURIComponent(item.relativePath) +
          "&to=" + encodeURIComponent(target),
          { method: "POST" }
        );

        if (!res.ok) {
          shareMessage.textContent = shareFailure("Rename", res);
          return;
        }

        shareMessage.textContent = "Renamed.";
        await loadShare();
      }

      async function deleteShareItem(item) {
        const label = item.isDirectory ? " this folder and everything inside it" : " this file";
        if (!confirm("Delete" + label + "?")) return;

        const res = await api(
          "/api/v1/share?path=" + encodeURIComponent(item.relativePath) +
          "&recursive=" + (item.isDirectory ? "true" : "false"),
          { method: "DELETE" }
        );

        if (!res.ok) {
          shareMessage.textContent = shareFailure("Delete", res);
          return;
        }

        shareMessage.textContent = "Deleted.";
        await loadShare();
      }

      async function loadShare() {
        sharePathLabel.textContent = "/" + sharePath;
        shareUp.disabled = !sharePath;
        shareUp.hidden = !sharePath;
        const res = await api("/api/v1/share?path=" + encodeURIComponent(sharePath));
        if (!res.ok) {
          if (res.data && res.data.error === "sharing_disabled") {
            shareMessage.textContent = "Sharing is turned off on the Mac. Enable it in Settings → Shared Folder (LAN).";
          } else if (res.status === 503) {
            shareMessage.textContent = "No shared folder configured on the Mac. Choose a folder in Settings.";
          } else {
            shareMessage.textContent = "Shared folder unavailable (" + res.status + ").";
          }
          shareList.replaceChildren();
          return;
        }
        shareMessage.textContent = "";
        renderRows(shareList, res.data.items, (item) => {
          const row = document.createElement("div");
          row.className = "row share-row";
          const icon = itemIcon(item.isDirectory);
          const text = document.createElement("div");
          text.className = "item-text";
          const title = document.createElement("div");
          title.className = "row-title";
          title.textContent = item.name;
          const meta = document.createElement("div");
          meta.className = "row-meta";
          meta.textContent = item.isDirectory ? "Folder" : formatSize(item.byteSize);
          text.append(title, meta);
          row.append(icon, text);

          const actions = document.createElement("div");
          actions.className = "row-actions";
          const previewKind = item.isDirectory ? "" : mediaKind(item.name);

          if (previewKind) {
            const preview = document.createElement("button");
            preview.type = "button";
            preview.className = "small";
            preview.textContent = previewKind === "image" ? "View" : "Play";
            preview.addEventListener("click", () => openMediaPlayer(item, previewKind));
            actions.appendChild(preview);
          }

          const action = document.createElement("button");
          action.type = "button";
          if (item.isDirectory) {
            action.className = "secondary small";
            action.textContent = "Open";
            action.addEventListener("click", () => {
              sharePath = item.relativePath;
              loadShare();
            });
          } else {
            action.className = previewKind ? "secondary small" : "small";
            action.textContent = "Download";
            action.addEventListener("click", () => downloadShareFile(item.relativePath, item.name));
          }
          actions.appendChild(action);

          if (capabilities.includes("filesManage")) {
            const rename = document.createElement("button");
            rename.type = "button";
            rename.className = "secondary small";
            rename.textContent = "Rename";
            rename.addEventListener("click", () => renameShareItem(item));

            const remove = document.createElement("button");
            remove.type = "button";
            remove.className = "secondary small";
            remove.textContent = "Delete";
            remove.addEventListener("click", () => deleteShareItem(item));

            actions.append(rename, remove);
          }

          row.appendChild(actions);
          return row;
        });
      }

      function renderStatus(data) {
        statusOutput.textContent = JSON.stringify(data, null, 2);

        const modules = (data.modules || [])
          .map((module) => module.title + ": " + module.status)
          .join(", ") || "—";

        const items = [
          ["Host", data.hostName],
          ["Service", data.service + " · " + data.status],
          ["Version", data.version],
          ["Schema", "v" + data.schemaVersion],
          ["Device", data.device.name],
          ["Platform", data.device.platform],
          ["Modules", modules]
        ];

        statusSummary.replaceChildren();
        items.forEach(([label, value]) => {
          const item = document.createElement("div");
          item.className = "summary-item";
          const labelEl = document.createElement("div");
          labelEl.className = "summary-label";
          labelEl.textContent = label;
          const valueEl = document.createElement("div");
          valueEl.className = "summary-value";
          valueEl.textContent = value == null ? "—" : String(value);
          item.append(labelEl, valueEl);
          statusSummary.appendChild(item);
        });
      }

      function allowedTabs() {
        const allowed = new Set(["overview"]);
        if (capabilities.includes("homeRead") || capabilities.includes("homeControl")) allowed.add("home");
        if (capabilities.includes("notesRead")) allowed.add("notes");
        if (capabilities.includes("stock")) allowed.add("stock");
        if (capabilities.includes("clipboard")) allowed.add("clip");
        if (capabilities.includes("filesRead")) {
          allowed.add("files");
          allowed.add("share");
        }
        return allowed;
      }

      function showView() {
        const allowed = allowedTabs();
        if (!allowed.has(activeTab)) activeTab = "overview";

        authCard.hidden = connected;
        tabBar.hidden = !connected;
        headerDisconnect.hidden = !connected;

        tabButtons.forEach((button) => {
          const tab = button.dataset.tab;
          const isAllowed = allowed.has(tab);
          button.hidden = !isAllowed;
          button.classList.toggle("active", connected && isAllowed && tab === activeTab);
        });

        panels.forEach((panel) => {
          const tab = panel.dataset.panel;
          panel.hidden = !(connected && allowed.has(tab) && tab === activeTab);
        });

        if (connected && activeTab === "share") {
          loadShare();
        }
      }

      function setTab(tab) {
        activeTab = tab;
        showView();
        if (tab === "home") loadHome();
        if (tab === "notes") loadNotes();
        if (tab === "files") loadFiles();
        if (tab === "stock") {
          renderStockRanges();
          loadStock();
        }
        if (tab === "clip") loadClip();
      }

      async function loadNotes() {
        if (!capabilities.includes("notesRead")) return;
        const q = encodeURIComponent(notesSearch.value || "");
        const res = await api("/api/v1/notes?limit=50&search=" + q);
        if (!res.ok) return;

        renderRows(notesList, res.data.items, (n) => {
          const div = document.createElement("div");
          div.className = "row";
          const title = document.createElement("div");
          title.className = "row-title";
          title.textContent = n.title || "Untitled";
          const meta = document.createElement("div");
          meta.className = "row-meta";
          meta.textContent = (n.folderName || "Notes") + " · " + (n.plainText || "").slice(0, 120);
          div.append(title, meta);
          return div;
        });
      }

      async function loadFiles() {
        if (!capabilities.includes("filesRead")) return;
        const q = encodeURIComponent(filesSearch.value || "");
        const res = await api("/api/v1/files?limit=50&search=" + q);
        if (!res.ok) return;

        renderRows(filesList, res.data.items, (f) => {
          const div = document.createElement("div");
          div.className = "row";
          const title = document.createElement("div");
          title.className = "row-title";
          title.textContent = f.name;
          const meta = document.createElement("div");
          meta.className = "row-meta";
          meta.textContent = f.relativePath + " · " + f.availability + " · " + f.offlinePolicy;
          div.append(title, meta);
          return div;
        });
      }

      function clipKindLabel(kind) {
        switch (kind) {
          case "richText": return "Rich text";
          case "url": return "Link";
          case "image": return "Image";
          case "files": return "Files";
          case "color": return "Color";
          default: return "Text";
        }
      }

      function formatClipDate(value) {
        if (!value) return "";
        const date = new Date(value);
        if (Number.isNaN(date.getTime())) return "";
        return date.toLocaleString([], {
          month: "short", day: "numeric", hour: "2-digit", minute: "2-digit"
        });
      }

      async function copyTextToDevice(text) {
        if (!text) return false;
        try {
          if (navigator.clipboard && navigator.clipboard.writeText) {
            await navigator.clipboard.writeText(text);
            return true;
          }
        } catch (_) {
          // Fall through to the legacy path for insecure or older browsers.
        }
        const area = document.createElement("textarea");
        area.value = text;
        area.setAttribute("readonly", "");
        area.style.position = "fixed";
        area.style.left = "-9999px";
        document.body.appendChild(area);
        area.select();
        let ok = false;
        try { ok = document.execCommand("copy"); } catch (_) { ok = false; }
        area.remove();
        return ok;
      }

      async function sendClipToMac(id) {
        clipMessage.textContent = "Sending to the Mac clipboard...";
        const res = await api("/api/v1/clip/copy", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ id })
        });
        if (res.ok) {
          clipMessage.textContent = "Sent to the Mac clipboard.";
        } else if (res.status === 404) {
          clipMessage.textContent = "That item no longer exists.";
        } else {
          clipMessage.textContent = "Could not send the item (" + res.status + ").";
        }
      }

      async function openClipItem(item, detail) {
        if (!detail.hidden) {
          detail.hidden = true;
          return;
        }
        detail.hidden = false;
        detail.replaceChildren();
        const loading = document.createElement("p");
        loading.className = "muted";
        loading.textContent = "Loading...";
        detail.appendChild(loading);

        const res = await api("/api/v1/clip/items/" + encodeURIComponent(item.id));
        detail.replaceChildren();
        if (!res.ok) {
          const failed = document.createElement("p");
          failed.className = "message";
          failed.textContent = "Could not load this item (" + res.status + ").";
          detail.appendChild(failed);
          return;
        }

        const data = res.data;
        const actions = document.createElement("div");
        actions.className = "clip-actions";

        if (data.text) {
          const pre = document.createElement("pre");
          pre.className = "clip-text";
          pre.textContent = data.text;
          detail.appendChild(pre);

          if (data.textTruncated) {
            const note = document.createElement("p");
            note.className = "row-meta";
            note.textContent = "Showing the first part of this large item.";
            detail.appendChild(note);
          }

          const copyButton = document.createElement("button");
          copyButton.type = "button";
          copyButton.className = "secondary small";
          copyButton.textContent = "Copy to this device";
          copyButton.addEventListener("click", async () => {
            const ok = await copyTextToDevice(data.text);
            clipMessage.textContent = ok
              ? "Copied to this device's clipboard."
              : "The browser blocked clipboard access. Select the text and copy manually.";
          });
          actions.appendChild(copyButton);
        } else if (data.kind === "image") {
          const note = document.createElement("p");
          note.className = "row-meta";
          note.textContent = "Image item — preview is not available in the browser.";
          detail.appendChild(note);
        }

        if (data.filePaths && data.filePaths.length > 0) {
          const paths = document.createElement("p");
          paths.className = "row-meta";
          paths.textContent = data.filePaths.join(" · ");
          detail.appendChild(paths);
        }

        const macButton = document.createElement("button");
        macButton.type = "button";
        macButton.className = "secondary small";
        macButton.textContent = "Send to Mac clipboard";
        macButton.addEventListener("click", () => sendClipToMac(data.id));
        actions.appendChild(macButton);

        detail.appendChild(actions);
      }

      async function loadClip() {
        if (!capabilities.includes("clipboard")) return;
        const q = encodeURIComponent(clipSearch.value || "");
        const res = await api("/api/v1/clip/items?limit=50&search=" + q);
        if (!res.ok) {
          clipMessage.textContent = res.status === 503
            ? "Clipboard sharing is unavailable on the host."
            : "Could not load clipboard history (" + res.status + ").";
          return;
        }
        clipMessage.textContent = "";

        renderRows(clipList, res.data.items, (item) => {
          const div = document.createElement("div");
          div.className = "row clip-row";

          const title = document.createElement("div");
          title.className = "row-title";
          const kind = document.createElement("span");
          kind.className = "clip-kind";
          kind.textContent = clipKindLabel(item.kind);
          const preview = document.createElement("span");
          preview.textContent = item.preview || "(no text preview)";
          title.append(kind, preview);

          const meta = document.createElement("div");
          meta.className = "row-meta";
          const pieces = [];
          if (item.sourceAppName) pieces.push(item.sourceAppName);
          const when = formatClipDate(item.createdAt);
          if (when) pieces.push(when);
          if (item.isPinned) pieces.push("Pinned");
          if (item.hasAttachment) pieces.push("Attachment");
          meta.textContent = pieces.join(" · ");

          const detail = document.createElement("div");
          detail.className = "clip-detail";
          detail.hidden = true;

          div.append(title, meta, detail);
          div.addEventListener("click", (event) => {
            if (event.target.closest("button") || event.target.closest(".clip-detail")) return;
            openClipItem(item, detail);
          });
          return div;
        });
      }

      function stockRangeLabel(value) {
        const match = STOCK_RANGES.find(([key]) => key === value);
        return match ? match[1] : String(value || "").toUpperCase();
      }

      function renderStockRanges() {
        stockRanges.replaceChildren();
        STOCK_RANGES.forEach(([value, label]) => {
          const button = document.createElement("button");
          button.type = "button";
          const isActive = value === stockRange;
          button.textContent = label;
          button.classList.toggle("active", isActive);
          button.setAttribute("aria-pressed", isActive ? "true" : "false");
          button.addEventListener("click", () => {
            if (stockRange === value) return;
            stockRange = value;
            renderStockRanges();
            closeStockChart();
            loadStock();
          });
          stockRanges.appendChild(button);
        });
      }

      function stockMoney(value, currency) {
        if (typeof value !== "number" || !isFinite(value)) return "—";
        const digits = Math.abs(value) < 1 ? 4 : 2;
        const text = value.toLocaleString(undefined, {
          minimumFractionDigits: digits,
          maximumFractionDigits: digits
        });
        return currency ? currency + " " + text : text;
      }

      function stockPercent(value) {
        if (typeof value !== "number" || !isFinite(value)) return "—";
        const digits = Math.abs(value) < 10 ? 2 : 1;
        const prefix = value > 0 ? "+" : "";
        return prefix + value.toFixed(digits) + "%";
      }

      function stockChangeClass(value) {
        if (typeof value !== "number" || value === 0) return "";
        return value > 0 ? "up" : "down";
      }

      function stockSparkline(values) {
        const ns = "http://www.w3.org/2000/svg";
        const svg = document.createElementNS(ns, "svg");
        svg.setAttribute("class", "stock-spark");
        svg.setAttribute("viewBox", "0 0 74 24");
        svg.setAttribute("preserveAspectRatio", "none");
        svg.setAttribute("aria-hidden", "true");
        if (!Array.isArray(values) || values.length < 2) return svg;

        const min = Math.min(...values);
        const max = Math.max(...values);
        const span = max - min || 1;
        const points = values.map((value, index) => {
          const x = (index / (values.length - 1)) * 74;
          const y = 22 - ((value - min) / span) * 20;
          return x.toFixed(2) + "," + y.toFixed(2);
        }).join(" ");

        const line = document.createElementNS(ns, "polyline");
        line.setAttribute("points", points);
        line.setAttribute("stroke", values[values.length - 1] >= values[0] ? "var(--good)" : "var(--bad)");
        svg.appendChild(line);
        return svg;
      }

      function syncStockWatchlists(list, selectedID) {
        const items = Array.isArray(list) ? list : [];
        const signature = items.map((item) => item.id).join("|");
        const previous = stockWatchlist.value || selectedID || "";

        if (signature !== stockWatchlistSignature) {
          stockWatchlist.replaceChildren();
          items.forEach((item) => {
            const option = document.createElement("option");
            option.value = item.id;
            option.textContent = item.name + " · " + item.symbolCount;
            stockWatchlist.appendChild(option);
          });
          stockWatchlistSignature = signature;
        }

        let target = "";
        if (items.some((item) => item.id === previous)) target = previous;
        else if (items.some((item) => item.id === selectedID)) target = selectedID;
        else if (items.length > 0) target = items[0].id;
        stockWatchlist.value = target;
      }

      function renderStockRows(data) {
        renderRows(stockList, data.quotes, (quote) => {
          const row = document.createElement("div");
          row.className = "row stock-row";

          const id = document.createElement("div");
          id.className = "stock-id";
          const symbol = document.createElement("div");
          symbol.className = "stock-symbol";
          symbol.textContent = quote.symbol;
          const name = document.createElement("div");
          name.className = "stock-name";
          name.textContent = quote.error ? quote.error : (quote.name || "—");
          id.append(symbol, name);

          const side = document.createElement("div");
          side.className = "stock-side";
          if (quote.error) {
            const unavailable = document.createElement("div");
            unavailable.className = "row-meta";
            unavailable.textContent = "Unavailable";
            side.appendChild(unavailable);
          } else {
            side.appendChild(stockSparkline(quote.sparkline));
            const numbers = document.createElement("div");
            const price = document.createElement("div");
            price.className = "stock-price";
            price.textContent = stockMoney(quote.price, quote.currency);
            const change = document.createElement("div");
            change.className = "stock-change " + stockChangeClass(quote.changePercent);
            change.textContent = stockPercent(quote.changePercent);
            numbers.append(price, change);
            side.appendChild(numbers);
            row.addEventListener("click", () => loadStockChart(quote.symbol));
          }

          row.append(id, side);
          return row;
        });
      }

      async function loadStock() {
        if (!capabilities.includes("stock")) return;
        const params = new URLSearchParams();
        if (stockWatchlist.value) params.set("watchlist", stockWatchlist.value);
        params.set("range", stockRange);

        stockMessage.textContent = "Loading quotes...";
        const res = await api("/api/v1/stock?" + params.toString());
        if (!res.ok) {
          stockMessage.textContent = res.status === 503
            ? "Stock sharing is unavailable on the host."
            : "Could not load stock quotes (" + res.status + ").";
          return;
        }

        syncStockWatchlists(res.data.watchlists, res.data.watchlistID);
        if (res.data.range) stockRange = res.data.range;
        renderStockRanges();
        renderStockRows(res.data);

        const count = (res.data.quotes || []).length;
        stockMessage.textContent = res.data.truncated
          ? "Showing " + count + " of " + res.data.totalSymbols + " symbols."
          : "";
      }

      function closeStockChart() {
        stockChart.hidden = true;
        stockChartTitle.textContent = "";
        stockChartMeta.textContent = "";
        stockChartBody.replaceChildren();
      }

      async function loadStockChart(symbol) {
        const params = new URLSearchParams();
        params.set("symbol", symbol);
        params.set("range", stockRange);
        const res = await api("/api/v1/stock/chart?" + params.toString());
        if (!res.ok) {
          stockMessage.textContent = "Could not load " + symbol + " (" + res.status + ").";
          return;
        }
        stockMessage.textContent = "";
        renderStockChart(res.data);
      }

      function renderStockChart(chart) {
        stockChart.hidden = false;
        stockChartTitle.textContent = chart.symbol + (chart.name ? " · " + chart.name : "");
        stockChartBody.replaceChildren();
        if (stockChart.scrollIntoView) {
          stockChart.scrollIntoView({ behavior: "smooth", block: "nearest" });
        }

        const points = Array.isArray(chart.points) ? chart.points : [];
        const closes = points
          .map((point) => point.close)
          .filter((value) => typeof value === "number" && isFinite(value));
        const rangeText = stockRangeLabel(chart.range || stockRange);

        if (closes.length < 2) {
          stockChartMeta.textContent = rangeText + " · no chart data";
          const empty = document.createElement("p");
          empty.className = "muted stock-chart-empty";
          empty.textContent = "No historical points were returned for this symbol.";
          stockChartBody.appendChild(empty);
          return;
        }

        const high = Math.max(...closes);
        const low = Math.min(...closes);
        stockChartMeta.textContent = [
          stockMoney(chart.price, chart.currency),
          stockPercent(chart.changePercent),
          rangeText,
          "High " + stockMoney(high, chart.currency),
          "Low " + stockMoney(low, chart.currency)
        ].join(" · ");

        const ns = "http://www.w3.org/2000/svg";
        const width = 320;
        const height = 150;
        const pad = 8;
        const span = high - low || 1;
        const svg = document.createElementNS(ns, "svg");
        svg.setAttribute("viewBox", "0 0 " + width + " " + height);
        svg.setAttribute("preserveAspectRatio", "none");
        svg.setAttribute("role", "img");
        svg.setAttribute("aria-label", chart.symbol + " " + rangeText + " chart");

        [0.25, 0.5, 0.75].forEach((fraction) => {
          const line = document.createElementNS(ns, "line");
          const y = (pad + fraction * (height - pad * 2)).toFixed(2);
          line.setAttribute("x1", "0");
          line.setAttribute("x2", String(width));
          line.setAttribute("y1", y);
          line.setAttribute("y2", y);
          line.setAttribute("stroke", "var(--border)");
          line.setAttribute("stroke-width", "1");
          line.setAttribute("stroke-dasharray", "3 5");
          svg.appendChild(line);
        });

        const coordinates = closes.map((value, index) => {
          const x = (index / (closes.length - 1)) * width;
          const y = pad + (1 - (value - low) / span) * (height - pad * 2);
          return x.toFixed(2) + "," + y.toFixed(2);
        }).join(" ");

        const line = document.createElementNS(ns, "polyline");
        line.setAttribute("points", coordinates);
        line.setAttribute("fill", "none");
        line.setAttribute("stroke", typeof chart.changePercent === "number" && chart.changePercent < 0 ? "var(--bad)" : "var(--good)");
        line.setAttribute("stroke-width", "2");
        line.setAttribute("stroke-linecap", "round");
        line.setAttribute("stroke-linejoin", "round");
        svg.appendChild(line);

        stockChartBody.appendChild(svg);
      }

      function homeControls() {
        return capabilities.includes("homeControl");
      }

      function homeControl(endpoint) {
        if (!endpoint.isWritable || !homeControls()) {
          const value = document.createElement("span");
          value.className = "row-meta";
          value.textContent = endpoint.rawValue == null ? "—" : endpoint.rawValue;
          return value;
        }

        if (endpoint.kind === "toggle") {
          const button = document.createElement("button");
          button.type = "button";
          button.className = "secondary small";
          const isOn = endpoint.rawValue === "true";
          button.textContent = isOn ? "On" : "Off";
          button.setAttribute("aria-pressed", isOn ? "true" : "false");
          button.addEventListener("click", () => {
            sendHomeCommand(endpoint.id, isOn ? "false" : "true");
          });
          return button;
        }

        if (endpoint.kind === "number") {
          const wrap = document.createElement("span");
          wrap.className = "home-stepper";

          const minus = document.createElement("button");
          minus.type = "button";
          minus.className = "secondary small";
          minus.textContent = "-";

          const value = document.createElement("span");
          value.textContent = endpoint.rawValue == null ? "0" : endpoint.rawValue;

          const plus = document.createElement("button");
          plus.type = "button";
          plus.className = "secondary small";
          plus.textContent = "+";

          const current = Number(endpoint.rawValue) || 0;
          minus.addEventListener("click", () => sendHomeCommand(endpoint.id, String(current - 1)));
          plus.addEventListener("click", () => sendHomeCommand(endpoint.id, String(current + 1)));

          wrap.append(minus, value, plus);
          return wrap;
        }

        const value = document.createElement("span");
        value.className = "row-meta";
        value.textContent = endpoint.rawValue == null ? "—" : endpoint.rawValue;
        return value;
      }

      async function sendHomeCommand(endpointID, value) {
        homeMessage.textContent = "Sending...";
        const res = await api("/api/v1/home/command", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ endpointId: endpointID, value: String(value) })
        });

        if (!res.ok) {
          homeMessage.textContent = "Command failed (" + res.status + ").";
          return;
        }

        homeMessage.textContent = "";
        await loadHome();
      }

      async function runHomeScene(sceneID) {
        homeMessage.textContent = "Running scene...";
        const res = await api("/api/v1/home/scene", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ sceneId: sceneID })
        });

        if (!res.ok) {
          homeMessage.textContent = "Scene failed (" + res.status + ").";
          return;
        }

        homeMessage.textContent = "";
        await loadHome();
      }

      function renderHomeSchedules(schedules, scenes) {
        homeSchedules.replaceChildren();
        if (!schedules || schedules.length === 0) return;

        const sceneNames = new Map((scenes || []).map((scene) => [scene.id, scene.name]));
        const days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

        schedules.forEach((schedule) => {
          const row = document.createElement("div");
          row.className = "row";

          const title = document.createElement("div");
          title.className = "row-title";
          title.textContent = schedule.name;

          const meta = document.createElement("div");
          meta.className = "row-meta";
          const time = String(schedule.hour).padStart(2, "0") + ":" + String(schedule.minute).padStart(2, "0");
          const dayText = schedule.weekdays.length === 7
            ? "Every day"
            : schedule.weekdays.map((day) => days[day - 1]).join(", ");
          const sceneName = sceneNames.get(schedule.sceneID) || "Missing scene";
          meta.textContent = time + " · " + dayText + " · " + sceneName + (schedule.isEnabled ? "" : " · paused");

          row.append(title, meta);
          homeSchedules.appendChild(row);
        });
      }

      async function loadHome() {
        if (!capabilities.includes("homeRead") && !capabilities.includes("homeControl")) return;

        const res = await api("/api/v1/home");
        if (!res.ok) {
          homeMessage.textContent = "Home unavailable (" + res.status + ").";
          return;
        }

        const data = res.data;
        homeMessage.textContent = "";

        homeScenes.replaceChildren();
        if (!data.scenes || data.scenes.length === 0) {
          const empty = document.createElement("p");
          empty.className = "muted";
          empty.textContent = "No scenes yet. Create one on the Mac.";
          homeScenes.appendChild(empty);
        } else {
          data.scenes.forEach((scene) => {
            const button = document.createElement("button");
            button.type = "button";
            button.className = "secondary small";
            button.textContent = scene.icon ? scene.name + " (" + scene.actionCount + ")" : scene.name;
            button.disabled = !homeControls();
            button.addEventListener("click", () => runHomeScene(scene.id));
            homeScenes.appendChild(button);
          });
        }

        homeList.replaceChildren();
        const rooms = new Map((data.rooms || []).map((room) => [room.id, room.name]));
        const nodes = data.nodes || [];
        const endpoints = data.endpoints || [];

        if (nodes.length === 0) {
          const empty = document.createElement("p");
          empty.className = "muted";
          empty.textContent = "No home nodes yet. Add one on the Mac.";
          homeList.appendChild(empty);
        }

        nodes.forEach((node) => {
          const group = document.createElement("div");
          group.className = "home-group";

          const head = document.createElement("div");
          head.className = "home-group-head";

          const title = document.createElement("div");
          title.className = "row-title";
          title.textContent = node.name;

          const meta = document.createElement("div");
          meta.className = "row-meta";
          const roomName = node.roomID ? (rooms.get(node.roomID) || "Room") : "Unassigned";
          meta.textContent = roomName + " · " + (node.isOnline ? "Online" : "Offline");

          head.append(title, meta);
          group.appendChild(head);

          endpoints
            .filter((endpoint) => endpoint.nodeID === node.id)
            .forEach((endpoint) => {
              const row = document.createElement("div");
              row.className = "home-row";

              const name = document.createElement("div");
              name.className = "home-row-name";
              name.textContent = endpoint.name;

              row.append(name, homeControl(endpoint));
              group.appendChild(row);
            });

          homeList.appendChild(group);
        });

        renderHomeSchedules(data.schedules, data.scenes);
      }

      async function loadAll() {
        const token = getToken();
        const statusRes = await api("/api/v1/status");

        if (!statusRes.ok) {
          connected = false;
          capabilities = [];
          if (!token && statusRes.status === 401) {
            setBadge("Not paired", "idle");
          } else {
            setBadge("Unauthorized (" + statusRes.status + ")", "error");
            authMessage.textContent = "Credential rejected. Check device status on the Nexora host.";
          }
          showView();
          return;
        }

        connected = true;
        capabilities = statusRes.data.device.capabilities || [];
        if (!token) {
          authMessage.textContent = "Connected using the saved browser session.";
        }
        setBadge("Connected", "online");
        shareUpload.hidden = !capabilities.includes("filesWrite");
        renderStatus(statusRes.data);
        showView();

        await Promise.all([loadNotes(), loadFiles()]);
      }

      document.getElementById("pair-form").addEventListener("submit", async (e) => {
        e.preventDefault();
        authMessage.textContent = "Pairing...";
        const res = await fetch("/api/v1/devices/pair", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            code: document.getElementById("pair-code").value,
            name: document.getElementById("pair-name").value,
            platform: document.getElementById("pair-platform").value
          })
        });
        const data = await res.json().catch(() => ({}));
        if (!res.ok) {
          authMessage.textContent = "Pairing failed (" + res.status + "): " + (data.error || "error");
          return;
        }
        setToken(data.token);
        authMessage.textContent = "Paired! Grant capabilities on the Nexora host (filesRead, homeRead, homeControl, stock) to unlock tabs.";
        await loadAll();
      });

      document.getElementById("token-form").addEventListener("submit", async (e) => {
        e.preventDefault();
        setToken(document.getElementById("bearer-token").value.trim());
        authMessage.textContent = "Connecting...";
        await loadAll();
      });

      async function disconnect() {
        closeMediaPlayer();
        closeStockChart();
        await fetch("/api/v1/devices/logout", { method: "POST" }).catch(() => {});
        setToken("");
        connected = false;
        capabilities = [];
        activeTab = "overview";
        stockWatchlistSignature = "";
        stockWatchlist.replaceChildren();
        stockList.replaceChildren();
        stockMessage.textContent = "";
        setBadge("Disconnected", "idle");
        authMessage.textContent = "Signed out of this browser.";
        showView();
      }

      document.getElementById("disconnect-btn").addEventListener("click", disconnect);
      headerDisconnect.addEventListener("click", disconnect);

      tabButtons.forEach((button) => {
        button.addEventListener("click", () => setTab(button.dataset.tab));
      });

      document.getElementById("refresh-btn").addEventListener("click", loadAll);
      notesSearch.addEventListener("input", loadNotes);
      filesSearch.addEventListener("input", loadFiles);
      clipSearch.addEventListener("input", loadClip);
      stockWatchlist.addEventListener("change", () => {
        closeStockChart();
        loadStock();
      });
      stockRefresh.addEventListener("click", () => {
        closeStockChart();
        loadStock();
      });
      stockChartClose.addEventListener("click", closeStockChart);
      shareUp.addEventListener("click", () => {
        sharePath = parentPath(sharePath);
        loadShare();
      });
      shareUpload.addEventListener("click", () => shareFile.click());
      shareFile.addEventListener("change", () => uploadShareFiles(shareFile.files));

      document.querySelectorAll("[data-media-close]").forEach((element) => {
        element.addEventListener("click", closeMediaPlayer);
      });
      mediaDownload.addEventListener("click", () => {
        if (mediaItem) {
          downloadShareFile(mediaItem.relativePath, mediaItem.name, mediaMessage);
        }
      });
      document.addEventListener("keydown", (event) => {
        if (event.key === "Escape" && !mediaModal.hidden) closeMediaPlayer();
      });

      if ("serviceWorker" in navigator) {
        navigator.serviceWorker.register("/sw.js").catch(() => {});
      }
      loadAll();
    })();
    """

    private static let manifestJSON = """
    {
      "name": "Nexora LAN Client",
      "short_name": "Nexora",
      "start_url": "/",
      "display": "standalone",
      "background_color": "#080c18",
      "theme_color": "#3b6cf6"
    }
    """

    private static let serviceWorkerJS = """
    const CACHE_NAME = "nexora-shell-v11";
    const SHELL_ASSETS = ["/", "/index.html", "/styles.css", "/app.js", "/manifest.webmanifest"];

    self.addEventListener("install", (event) => {
      event.waitUntil(caches.open(CACHE_NAME).then((cache) => cache.addAll(SHELL_ASSETS)));
    });

    self.addEventListener("fetch", (event) => {
      const url = new URL(event.request.url);
      if (url.pathname.startsWith("/api/")) return;
      event.respondWith(
        fetch(event.request).catch(() => caches.match(event.request))
      );
    });
    """
}
