# NEXORA — ARCHITECTURE FLOW

**Project:** Nexora  
**Document:** Architecture & Development Blueprint  
**Version:** 1.0  
**Status:** Initial Architecture  
**Platform:** macOS-first, LAN-first, native-first  
**Primary Host:** Mac mini M4 Pro  
**Primary Language:** Swift  
**UI Framework:** SwiftUI  
**Local AI Runtime:** Ollama  

> **Reading note (0.8.0).** This is the deep design reference, not the entry
> point. Human-facing product documentation, current status, ESP32 manual, and
> safety guidance live in **`Nexora-Home-Guide.html`**. For a concise agent
> briefing (commands, invariants, gotchas), read **`AGENTS.md`** first. Some
> sections below describe planned phases that are not implemented yet; verify
> against `AGENTS.md` and the source before relying on them.

---

# 1. PROJECT OVERVIEW

## 1.1 Vision

Nexora is a personal ecosystem platform designed to connect multiple devices and digital environments through one integrated, secure, and locally controlled system.

Nexora is not merely a file synchronization utility, clipboard manager, or note-taking application.

It is a modular personal ecosystem hub that allows the user to access, manage, and connect data and services across their devices.

**Product tagline:** Connect your digital world.

## 1.2 Core Objectives

1. Connect Apple and non-Apple devices.
2. Provide a centralized personal workspace.
3. Enable seamless access to files, notes, and clipboard history.
4. Bridge incompatible device ecosystems.
5. Provide local AI assistance through Ollama.
6. Maintain privacy and control through local-first architecture.
7. Minimize background resource consumption.
8. Remain modular and extensible.

## 1.3 Design Principles

| Principle | Description |
|---|---|
| Local-first | Data and core services operate locally whenever possible |
| Native-first | Use native macOS capabilities and frameworks |
| LAN-first | Device communication primarily uses the local network |
| Privacy-first | No automatic upload of sensitive personal data |
| Modular | Each feature is an independent module |
| Resource-efficient | Minimize idle CPU, memory, and network usage |
| Incremental | Implement, test, and stabilize one layer at a time |
| Interoperable | Support Apple, Huawei, and future Android devices |
| Maintainable | Prefer clear architecture over unnecessary abstraction |

## 1.4 Non-Goals

The initial version will NOT:

- Replace Google Drive's synchronization engine.
- Replace Apple Notes as the primary note storage.
- Require cloud-hosted infrastructure.
- Expose services directly to the public internet.
- Introduce microservices without a measurable need.
- Introduce Rust or a separate backend without performance justification.
- Depend on third-party clipboard engines.
- Implement every module in the first development cycle.

---

# 2. DEVICE ECOSYSTEM

## 2.1 Primary Devices

| Device | Role | Integration |
|---|---|---|
| Mac mini M4 Pro | Main host and integration hub | Native macOS application |
| MacBook Pro | Secondary Apple workstation | Native macOS client / Google Drive |
| iPhone 13 | Mobile Apple client | Apple ecosystem / supported web access |
| Huawei MatePad Mini | Non-Apple mobile client | PWA over LAN / Google Drive |
| Future OPPO Android | Additional Android client | PWA over LAN |

## 2.2 System Roles

**Mac mini M4 Pro**

The Mac mini is the central Nexora host.

Responsibilities:

- Run the Nexora macOS application.
- Manage local databases.
- Run the LAN API.
- Integrate Apple Notes.
- Index Google Drive files.
- Host local AI integration.
- Manage connected devices.
- Provide local services to supported clients.

**MacBook Pro**

- Access shared files.
- Use Nexora services.
- Participate in Google Drive synchronization.
- Access Nexora functionality over LAN when supported.

**iPhone**

- Continue using native Apple applications.
- Use supported ecosystem integrations.
- Access shared resources through supported interfaces.

**Huawei MatePad Mini**

- Use Nexora Web/PWA as the primary Nexora client.
- Access Notes and shared Files through LAN.
- Use Google Drive application or browser for Drive-native operations.
- Retain Huawei Notepad for native handwriting and unsupported note features.

**Future Android Devices**

- Use the same PWA and LAN API architecture.
- Avoid building a separate native Android application in the initial phase.

---

# 3. HIGH-LEVEL SYSTEM ARCHITECTURE

## 3.1 Architecture Overview

```mermaid
flowchart TB
    subgraph Clients["Client Devices"]
        MB["MacBook Pro"]
        IP["iPhone"]
        HW["Huawei MatePad"]
        OP["Future OPPO"]
    end

    subgraph Host["Mac mini M4 Pro — Nexora Host"]
        UI["Nexora macOS App — SwiftUI"]
        CORE["Nexora Core"]
        API["LAN API"]
        DB[("SQLite Database")]
        STORE["Local Attachment Storage"]

        subgraph Modules["Nexora Modules"]
            CLIP["Nexora Clip"]
            FILES["Nexora Files"]
            NOTES["Nexora Notes"]
            DEVICES["Nexora Devices"]
            AI["Nexora AI"]
        end

        subgraph Integrations["System Integrations"]
            APPLE["Apple Notes Adapter"]
            DRIVE["Google Drive Adapter"]
            OLLAMA["Ollama Integration"]
        end
    end

    GD["Google Drive"]
    LOCALAI["Local Ollama Runtime"]

    MB <-->|"LAN / Google Drive"| API
    IP <-->|"Supported access"| API
    HW <-->|"PWA / LAN"| API
    OP <-->|"PWA / LAN"| API

    UI --> CORE
    CORE --> Modules
    CORE --> API
    CORE --> DB
    CORE --> STORE

    FILES --> DRIVE
    NOTES --> APPLE
    AI --> OLLAMA

    DRIVE <-->|"Google Drive API / Desktop"| GD
    OLLAMA <-->|"Local API"| LOCALAI
```

## 3.2 Architectural Layers

### Layer 1 — Presentation

Responsible for the user interface.

Technologies:

- SwiftUI
- AppKit where native macOS integration is required
- TypeScript for the future PWA client

Responsibilities:

- Navigation
- Dashboard
- Module interfaces
- User preferences
- Status and activity indicators

### Layer 2 — Application Core

Responsible for application lifecycle and module coordination.

Responsibilities:

- Module registration
- Application configuration
- Dependency management
- Event coordination
- Logging
- Error handling
- Background task coordination

### Layer 3 — Domain Modules

Independent feature modules:

- Dashboard
- Clipboard
- Files
- Notes
- Devices
- AI

Each module should own its domain logic and expose clearly defined interfaces.

### Layer 4 — Infrastructure

Responsible for persistence and shared infrastructure.

Technologies:

- SQLite
- Local file storage
- Keychain
- LAN networking
- Native macOS APIs

### Layer 5 — External Integrations

Responsible for communication with external applications and services.

Integrations:

- Apple Notes
- Google Drive
- Ollama
- Supported LAN clients

---

# 4. TECHNOLOGY STACK

## 4.1 Primary Stack

| Component | Technology | Purpose |
|---|---|---|
| macOS application | Swift | Main application |
| UI | SwiftUI | Native interface |
| Native integration | AppKit | macOS-specific capabilities |
| Local database | SQLite | Metadata and application state |
| Secure storage | Keychain | Tokens and credentials |
| File access | FileManager | Local file operations |
| LAN communication | URLSession / Network framework | Local communication |
| Web client | TypeScript + PWA | Huawei and Android clients |
| Local AI | Ollama | Local model inference |
| Logging | OSLog | Structured system logging |
| Testing | XCTest / XCUITest | Unit and UI tests |

## 4.2 Architectural Technology Decisions

### Swift over a separate backend

The initial application should use Swift for both the native UI and local application services.

This avoids unnecessary process boundaries and simplifies:

- Lifecycle management
- Permissions
- Native API access
- Local persistence
- Debugging
- Distribution

A separate backend should only be considered when profiling demonstrates a concrete limitation.

### Why not Rust initially?

Rust remains a possible future option for isolated performance-critical services.

It is not required for the initial architecture.

Avoid introducing Rust simply to make the architecture appear more sophisticated.

### Why not Electron?

The primary desktop application should be native SwiftUI.

Electron is unnecessary for the initial macOS host.

### Why PWA for Huawei and Android?

A PWA provides a common client implementation without requiring separate native applications.

The PWA communicates with the Mac mini through the LAN API.

---

# 5. PROJECT STRUCTURE

## 5.1 Root Directory

Start with a completely new local project.

Recommended location:

```text
~/Projects/Nexora/
```

No GitHub repository, existing application repository, or third-party starter code is required.

Recommended structure:

```text
Nexora/
│
├── ARCHITECTURE_FLOW.md
├── README.md
├── CHANGELOG.md
│
├── Nexora/
│   ├── App/
│   │   ├── NexoraApp.swift
│   │   ├── AppDelegate.swift
│   │   └── AppEnvironment.swift
│   │
│   ├── Core/
│   │   ├── Configuration/
│   │   ├── Database/
│   │   ├── Logging/
│   │   ├── Errors/
│   │   ├── Events/
│   │   ├── Security/
│   │   ├── Services/
│   │   └── Utilities/
│   │
│   ├── UI/
│   │   ├── Navigation/
│   │   ├── Components/
│   │   ├── Theme/
│   │   └── Layout/
│   │
│   ├── Modules/
│   │   ├── Dashboard/
│   │   ├── Clipboard/
│   │   ├── Files/
│   │   ├── Notes/
│   │   ├── Devices/
│   │   └── AI/
│   │
│   ├── Integrations/
│   │   ├── AppleNotes/
│   │   ├── GoogleDrive/
│   │   ├── Ollama/
│   │   └── LAN/
│   │
│   └── Resources/
│       ├── Assets.xcassets
│       └── Localizable.xcstrings
│
├── NexoraTests/
│   ├── Core/
│   └── Modules/
│
├── NexoraUITests/
│
├── Clients/
│   └── NexoraWeb/
│       ├── src/
│       ├── public/
│       └── README.md
│
└── Documentation/
    ├── ADR/
    ├── API/
    ├── DATA_MODEL.md
    ├── SECURITY.md
    └── DEVELOPMENT.md
```

The directory structure is a target architecture. Create folders when their corresponding implementation phase begins. Do not create empty abstractions or unnecessary files simply to fill the structure.

## 5.2 Module Structure

Each module should follow a consistent organization where appropriate:

```text
ModuleName/
├── Models/
├── Services/
├── Repositories/
├── Views/
├── ViewModels/
└── Tests/
```

Do not force every module to use all these folders.

Keep the implementation as simple as the feature allows.

---

# 6. APPLICATION CORE

The Core layer is the foundation of Nexora.

It should be implemented and tested before feature modules.

## 6.1 Responsibilities

- Application configuration
- Module lifecycle
- Database initialization
- Logging
- Shared error definitions
- Event coordination
- Security utilities
- Shared service interfaces

## 6.2 Core Components

### AppEnvironment

Provides access to shared application dependencies.

Responsibilities:

- Database access
- Configuration
- Module registry
- Shared services

Avoid using a global mutable singleton for every service.

Prefer explicit dependency injection through application composition.

### ConfigurationManager

Stores non-secret application preferences.

Examples:

- Application theme
- Module settings
- Clipboard retention
- LAN settings
- Local AI configuration

Credentials must not be stored in ordinary configuration files.

### Logger

Use OSLog.

Logging requirements:

- Structured logs
- Log levels
- Module identification
- No passwords or access tokens
- No sensitive clipboard content
- No unnecessary personal information

### DatabaseManager

Responsible for:

- SQLite initialization
- Schema versioning
- Migration handling
- Database connection management
- Transaction boundaries

### ModuleRegistry

Responsible for:

- Module registration
- Module availability
- Module initialization
- Module status

Avoid introducing a complicated plugin framework in the first version.

### Module enable/disable

- `ConfigurationManager.disabledModuleIdentifiers` is a `Set<String>` of module
  identifiers stored in `nexora.modules.disabled`.
- `AppEnvironment` snapshots the enabled set during `init` and registers only
  those modules. A disabled module gets no service instance, no timers, no LAN
  listener, and no memory cost.
- The snapshot is deliberately immutable for the process lifetime.
  `isSectionEnabled(_:)` reads it for the sidebar and for the Display
  `MenuBarExtra`, so navigation and running services cannot disagree. A toggle
  applies after the next launch.
- `NexoraModule.canBeDisabled` defaults to `true`; Overview opts out because it
  reports app-wide health.

---

# 7. DATABASE ARCHITECTURE

## 7.1 Database Strategy

Use SQLite for local application data.

Suggested database location:

```text
~/Library/Application Support/Nexora/
```

Suggested files:

```text
Nexora/
├── nexora.sqlite
├── Attachments/
├── Cache/
├── Logs/
└── Backups/
```

The actual directory should be obtained through macOS application support directory APIs, not hardcoded paths.

## 7.2 Data Ownership

| Data | Storage |
|---|---|
| Application settings | Local SQLite / configuration |
| Clipboard history | Local SQLite |
| Clipboard attachments | Local attachment storage |
| File metadata index | Local SQLite |
| Notes cache | Local SQLite |
| Device registrations | Local SQLite |
| Credentials | macOS Keychain |
| AI preferences | Local configuration |
| Temporary cache | Local cache directory |

## 7.3 Database Rules

1. Never store credentials in plain text.
2. Never put the active SQLite database in Google Drive.
3. Do not synchronize SQLite WAL files through Google Drive.
4. Use migrations for schema changes.
5. Use transactions for multi-step operations.
6. Define retention and cleanup policies.
7. Keep attachment storage separate from database metadata.
8. Avoid unnecessary duplicate copies of source data.

---

# 8. MODULE ARCHITECTURE

# 8.1 NEXORA DASHBOARD

**Purpose:** Provide a unified overview of the Nexora ecosystem.

Initial features:

- System status
- Module status
- Connected device status
- Google Drive integration status
- Notes integration status
- Local AI status
- Recent activity
- Storage overview

Dashboard should be lightweight.

It should not continuously poll every module.

Use events and cached status wherever possible.

# 8.2 NEXORA CLIP

**Purpose:** A native macOS clipboard manager.

## Functional Requirements

- Capture supported clipboard content.
- Store clipboard history locally.
- Search clipboard history.
- Preview content.
- Pin important entries.
- Delete individual entries.
- Clear history.
- Paste selected content.
- Pause and resume capture.
- Exclude selected applications.

## Supported Clipboard Types

Initial supported types:

| Type | Handling |
|---|---|
| Plain text | Capture and preview |
| Rich text | Preserve supported representation |
| URL | Capture and preview |
| Image | Store local attachment |
| Files | Capture file references |
| Color | Capture supported color representation |

Unsupported or inaccessible clipboard formats should fail gracefully.

## Capture Policy

- Capture: All supported types
- Retention: 24 hours
- Storage: Local only
- Privacy: Manual pause/resume
- Application exclusion: Configurable
- Cloud synchronization: Disabled by default

## Architecture

```text
Clipboard/
├── Models/
│   ├── ClipboardItem.swift
│   └── ClipboardKind.swift
│
├── Services/
│   ├── ClipboardMonitor.swift
│   ├── ClipboardCaptureService.swift
│   └── ClipboardPasteService.swift
│
├── Repositories/
│   └── ClipboardRepository.swift
│
├── Views/
│   ├── ClipboardView.swift
│   ├── ClipboardItemView.swift
│   └── ClipboardPreviewView.swift
│
└── ViewModels/
    └── ClipboardViewModel.swift
```

## Technical Requirements

Use native macOS pasteboard APIs.

Possible frameworks:

- AppKit
- NSPasteboard
- NSWorkspace
- SwiftUI

Avoid third-party clipboard engines.

Clipboard monitoring must be designed carefully to avoid unnecessary CPU consumption.

Use change detection and efficient scheduling. Do not run aggressive polling loops.

## Memory Model

The history is a bounded page (`ClipboardService.fetchLimit`, 200 records), and the
list projection never selects `rich_text_rtf`. A rich record can carry up to 1 MB of
RTF, so the blob is fetched for exactly one record when the user copies it back to
the pasteboard (`ClipboardRepository.richText(id:)`). Deletion and retention
cleanup return `ClipboardDeletedItem` (id plus attachment name) instead of
rebuilding records, and clearing history removes the attachment directory once.

This keeps the resident history proportional to the rendered text, not to stored
rich-text blobs.

## Privacy Requirements

- No automatic clipboard upload.
- No clipboard content in logs.
- Pause capture must stop new collection.
- Application exclusions must be respected.
- Expired records must be cleaned automatically.
- Image attachments must be cleaned when their parent records expire.

## Future Features

- Clipboard synchronization between trusted Nexora devices — **promoted to Phase 8** (see §13). It depends on Phase 5 (Devices) and Phase 7 (Ecosystem Integration), is opt-in, and is not part of Phase 2.
- Intelligent clipboard categorization.
- Local AI summarization.
- Clipboard collections.

Categorization, summarization, and collections remain future work. Clipboard
synchronization is now a scheduled phase, not an extension of Phase 2.

# 8.3 NEXORA FILES

**Purpose:** Provide a unified file access and management interface across devices.

## Core Decision

Nexora Files uses a hybrid Google Drive architecture.

Google Drive for desktop remains the actual synchronization engine.

Nexora does not implement its own replacement synchronization engine.

## Architecture

```text
Nexora Files
      |
      v
File Management Layer
      |
      +---- Local File Access
      |
      +---- Metadata Index
      |
      +---- Google Drive Adapter
      |
      +---- LAN API
      |
      v
Google Drive for Desktop
      |
      v
Google Drive Cloud
```

## Responsibilities

Nexora manages:

- File metadata indexing
- File browsing
- Search
- File categorization
- Offline policy visibility
- File activity
- Device-oriented file access
- Google Drive integration

Google Drive manages:

- Actual file synchronization
- Cloud storage
- Versioning supported by Drive
- Cross-device synchronization

## Recommended Google Drive Structure

```text
My Drive/
└── PEB/
    │
    ├── Shared/
    │   ├── Documents/
    │   ├── Images/
    │   ├── Videos/
    │   ├── Projects/
    │   ├── Downloads/
    │   └── Inbox/
    │
    ├── Personal/
    │   ├── Work/
    │   ├── Learning/
    │   ├── Finance/
    │   └── Archive/
    │
    ├── Devices/
    │   ├── MacMini/
    │   ├── MacBook/
    │   ├── iPhone/
    │   ├── Huawei/
    │   └── OPPO/
    │
    └── PEB-System/
        ├── Index/
        ├── Metadata/
        └── Config/
```

The folder name `PEB` is retained as the existing organizational namespace. It does not change the Nexora product name.

## Folder Responsibilities

**Shared**

Primary cross-device exchange location.

**Personal**

Organized personal documents.

**Devices**

Temporary staging areas for device-originated files.

**PEB-System**

Application-related metadata and configuration that is intentionally suitable for Drive storage.

Do not store active SQLite databases, credentials, clipboard history, or application caches in this directory.

## Offline Policy

| Policy | Folder / Content | Behavior |
|---|---|---|
| Always Offline | Personal/Work | Keep selected files locally available |
| Always Offline | Personal/Finance | Keep selected files locally available |
| Always Offline | Shared/Documents | Keep selected files locally available |
| On Demand | Shared/Images | Download when needed |
| On Demand | Shared/Projects | Download when needed |
| On Demand | Shared/Downloads | Download when needed |
| Cloud First | Personal/Archive | Prefer cloud storage |
| Cloud First | Shared/Videos | Prefer cloud storage |
| Cloud First | Old backups | Prefer cloud storage |

Do not mark the entire PEB directory as offline automatically.

## Google Drive for Desktop

Recommended configuration on Mac mini and MacBook:

- Use Stream files.
- Mark only important folders as Available offline.
- Let Google Drive manage its File Provider storage.
- Avoid hardcoding internal Google Drive mount paths.

The user should select the Google Drive root through an NSOpenPanel.

Store access using a security-scoped bookmark.

Handle:

- Bookmark persistence
- Bookmark restoration
- Stale bookmark recovery
- Security-scoped resource lifecycle
- Permission errors

## Google Drive API Integration

Potential API endpoints:

- `files.list`
- `files.get`
- `files.create`
- `files.update`
- `changes.getStartPageToken`
- `changes.list`

Use incremental change tracking rather than repeatedly indexing the entire Drive.

Use OAuth 2.0 and store credentials in Keychain.

Choose the narrowest OAuth scope that supports the required functionality.

Evaluate whether `drive.file` is sufficient. It may not provide access to all existing files created outside the application.

Do not request broad permissions without a documented reason.

**Implementation note (Phase 3):** the first Files delivery indexes the Google
Drive for desktop folder selected by the user and does not call the Drive API
yet. OAuth, incremental change tracking, and cloud-only metadata require a
Google Cloud OAuth client and remain outstanding (§21.5). Until then, the local
metadata index is the source of truth for browsing, and Google Drive for desktop
continues to own synchronization.

## Initial UI

Recommended navigation:

```text
Files
├── Overview
├── Shared
├── Personal
├── Devices
├── Recent
└── Favorites
```

Suggested columns:

| Column | Purpose |
|---|---|
| Name | File name |
| Type | File type |
| Location | Folder |
| Availability | Local / Cloud / Unknown |
| Modified | Last modification |
| Sync Status | Available / Pending / Error |

Initial actions:

- Open
- Reveal in Finder
- Copy path
- Open in Google Drive
- Search
- Refresh index

Offline availability actions should use supported Google Drive/Finder mechanisms. Do not claim that Nexora can directly control an unsupported Google Drive internal API.

## Metadata Model

Suggested fields:

```text
FileMetadata
├── file_id
├── name
├── mime_type
├── parent_id
├── modified_time
├── version
├── md5_checksum
├── local_path
├── offline_policy
└── last_indexed_at
```

Not every field is available for every file type.

Treat cloud metadata and local filesystem state as separate sources of information.

# 8.4 NEXORA NOTES

**Purpose:** Bridge Apple Notes and non-Apple devices.

## Core Decision

Apple Notes remains the primary source of truth.

Mac mini acts as the Notes integration host.

Huawei accesses Nexora Notes through a PWA over LAN.

Nexora does not modify Apple's private Notes database directly.

**Implementation note (Phase 4):** the local bridge reads and writes notes
through AppleScript automation with the macOS Automation permission. The cache,
revision checks, and conflict handling live in Nexora; Apple Notes remains the
source of truth. Rich formatting is preserved only while a note is not edited.
Notes LAN/PWA access is deferred to Phase 5B (LAN server) and Phase 7 (PWA
client) until Phase 5 device authentication exists.

## Architecture

```text
Apple Notes
     |
     v
Apple Notes Adapter
     |
     v
Nexora Notes Service
     |
     +---- SQLite Cache
     |
     +---- Revision Tracking
     |
     +---- Conflict Management
     |
     v
LAN API
     |
     v
Nexora PWA
     |
     v
Huawei / Android
```

## Apple Notes Integration

Use supported macOS automation capabilities where available.

Possible mechanisms:

- Apple Events
- AppleScript
- Native macOS integration

Do not depend on direct modification of the private Apple Notes database.

Permission and automation failures must be handled gracefully.

## Initial Features

- Read notes
- Create notes
- Edit supported note content
- Search notes
- Organize supported folders
- Track creation and modification dates
- Detect synchronization conflicts

## Initial Data Support

| Content | Initial Strategy |
|---|---|
| Plain text | Required |
| Titles | Required |
| Folders | Required where accessible |
| Rich text | Support where practical |
| Creation date | Capture where available |
| Modification date | Capture where available |
| Images | Test separately |
| Tables | Test separately |
| Checklists | Test separately |
| Handwriting | Not guaranteed initially |
| Attachments | Test separately |

Do not claim complete feature parity with Apple Notes.

## Notes Timeline and Preview (delivered 0.9.1)

The list is grouped into dated sections the way Apple Notes does it:

```text
Today
Yesterday
Previous 7 Days
Previous 30 Days
<Month>            (current year)
<Month> <Year>     (older)
```

Rules:

- Grouping is a pure function over `NoteSummary` rows, so it never loads a note
  body. `NoteTimeline.sections(from:now:calendar:)` sorts newest first and
  bucketed by calendar day, not by elapsed hours.
- A note with a future timestamp stays in **Today**.
- Row timestamps are compact: the time for today, "Yesterday", the weekday
  within a week, then a short date.
- The repository still returns `modified_at DESC`; the timeline re-sorts so the
  UI does not depend on SQL ordering.

The editor has an **Edit / Preview** switch. Preview is read-only and renders
the cached Apple Notes HTML after normalization:

- `NoteHTMLNormalizer` drops the leading blank blocks and the title block Apple
  Notes repeats at the top of the body, because the editor already shows the
  title.
- Apple Notes wraps every editable run in a block-level heading. The normalizer
  converts `h1`–`h6` to inline spans with `.h1`–`.h6` classes, so `1.`, an emoji,
  and the section name stay on one line the way Apple Notes shows them.
- `<object>`-wrapped tables become a `div.table-wrap` with its own horizontal
  scroll, and heading margins are removed so spacing comes from Apple Notes'
  blank lines instead of stacked browser margins.
- `data:` images render; attachment references the sandbox cannot read become a
  labeled chip instead of a broken-image icon.
- One `WKWebView` exists only while Preview is visible, with
  `websiteDataStore = .nonPersistent()`; it is torn down on disappear. The list
  never keeps a web view per note.
- JavaScript is disabled and the document ships a
  `default-src 'none'; img-src data:; media-src data:; style-src 'unsafe-inline'`
  CSP, so a note cannot fetch remote resources or run script.
- Link taps open in the default browser; every other navigation is cancelled.
- Rendering happens in the WebKit content process, so large note bodies do not
  inflate the app heap.
- Editing remains plain text. While the body has unsaved changes the preview
  shows the escaped draft and a warning that saving replaces rich formatting.
- Conflict review renders `remoteContentHTML` with the same safe preview.

## Display Module (delivered 0.10.0)

`DisplayService` owns resolution and warm-filter state; `DisplayView` is the
sidebar entry in the System group.

### Resolution

- Presets: 3840 × 2160, 3360 × 1890, 3008 × 1692, 2560 × 1440, 2304 × 1296 points.
- `CGDisplayCopyAllDisplayModes` is called with
  `kCGDisplayShowDuplicateLowResolutionModes` so scaled modes are visible.
  A preset is offered only when a mode with that exact point size exists.
- `DisplayModeMatcher` prefers HiDPI, then the highest refresh rate. It is pure
  and unit-tested without hardware.
- Displays that report none of the presets fall back to their own point sizes,
  so the screen is never empty.
- `CGDisplaySetDisplayMode` applies the change for the selected display only.
  The mode first seen per display is kept for **Restore Original**.

### Gamma filters

One captured baseline table per display feeds both effects, which are composed
in a single pass (`DisplayGammaTables.applying(DisplayFilter)`):

- **Warmth** — green ≤ 18% and blue ≤ 45% down, red untouched.
- Quick levels for both effects are 10% through 100% in 10% steps
  (`DisplayPresets.levels`), rendered by `DisplayPresetChips` in the main
  Display view. The menu bar panel deliberately uses sliders only.
- **Reduce white point** — every channel scaled equally, up to 80% less white,
  black stays at 0. This is the iOS-style control and also the module's dim
  control: a separate "dim" gamma scale produced nearly identical pixels, so it
  was removed rather than shipped as a second slider.

- The baseline is read with `CGGetDisplayTransferByTable`, multiplied, and
  written with `CGSetDisplayTransferByTable`, so ColorSync calibration survives.
- Cost is roughly 12 KB per display regardless of how many effects are enabled,
  plus one notification observer. There is no window, no framebuffer, and no
  polling. Only a real overlay window could dim HDR content, at ~32 MB of GPU
  surface per 4K display, which was rejected.
- A rejected overlay approach: a black window would also dim HDR content, but it
  needs about 32 MB of GPU surface per 4K display and appears in captures.
- Re-applied after `didChangeScreenParameters` and `didWake`; restored when the
  last effect is turned off, on module shutdown, and on
  `NSApplication.willTerminateNotification`.
- Trade-offs: HDR/EDR content bypasses gamma, captures keep original colors, the
  effects stack on Night Shift, and dimming lowers contrast by design.

### Menu bar panel

- `MenuBarExtra` with `.menuBarExtraStyle(.window)` renders
  `DisplayMenuBarPanel`, a 320-point panel with the current mode, the preset list,
  the two filter sliders, Reset, Open Nexora, and Quit. The 10%–100% preset chips
  stay in the main Display module so the panel remains compact.
- The panel must not wrap its whole content in a `ScrollView`: a menu bar window
  offers no height to size against, so the panel collapses. Only the resolution
  list scrolls, with a row-based height capped at 210 pt.
- The panel reads the same `DisplayService`; it owns no display state and no
  second gamma table.
- `applicationShouldTerminateAfterLastWindowClosed` returns `false`, so closing
  the window leaves the panel alive. Quit remains in the app menu, `Cmd+Q`, and
  the panel. `applicationShouldHandleReopen` brings the window back from the Dock.
- Multi-display setups get a picker in the header; mode changes stay async and
  disable the rows while applying.

### Sandbox

Both APIs were verified inside the sandboxed app host. No entitlement is needed
beyond the existing app sandbox, and no private API or helper tool is used.


## Stock Module (delivered 0.14.0)

`StockService` owns watchlist and quote state; `StockView` is the Intelligence
group entry. `StockModule` is optional and can be turned off in Settings.

### Data

- `stock-watchlists.json` in Application Support is the source of truth for
  watchlists. It is plain JSON: a `portfolios` dictionary keyed by an ID, with
  optional `order`, `names`, `symbol_convention`, and `instructions`. The app
  writes the documented defaults on first run and offers Reveal/Reload.
- Twelve default portfolios: US income, platform, AI/semiconductor, defensive,
  real economy, capital engine, Binance stocks, Bitget stocks, IBKR, IHSG core,
  IHSG watchlist, and crypto. They are separate; nothing implies ownership.
- Symbols are uppercased, trimmed, de-duplicated, length-limited, and restricted
  to `A-Z 0-9 . - ^ =`. Invalid entries are dropped before any request.
- `StockAggregate` derives four combined views at read time: All US, All IHSG,
  All Crypto, and All Overall. Classification is suffix based (`.JK`, `-USD`,
  `.L`, everything else US) so adding a portfolio to the JSON needs no code
  change. Combined views are presented before the file portfolios, are never
  written back, and disappear when empty.

### Network

- One `URLSession` (ephemeral, 20 s request timeout, 4 connections per host) and
  one `StockProviding` seam. `YahooStockProvider` calls
  `https://query1.finance.yahoo.com/v8/finance/chart/{symbol}` with
  `range=1mo&interval=1d` for quote rows and 1D/1M/6M/YTD/1Y for sparklines and
  detail charts.
- Yahoo's `v7/finance/quote` endpoint is locked (401), so quotes are derived from
  `chart`: `meta.regularMarketPrice`, `meta.previousClose`, and the close series.
  Null closes are skipped rather than plotted as zero.
- At most four requests run at once. Results are cached in memory for five
  minutes per symbol **and per window**; a forced refresh keeps the previous
  values visible while it runs. Transport failures get one quiet retry; rejected
  tickers do not.
- The sparkline window is a view choice: `1D` fetches `range=1d&interval=5m`
  (the parser keeps the last 60 closes, roughly one session); `1M`, `6M`, `YTD`,
  and `1Y` fetch `range=1mo|6mo|ytd|1y` with daily closes and keep the full
  series. The quote price and previous close come from the same response either
  way, so the daily change column does not depend on the window. A late response
  for a watchlist or window the user already left is dropped and the new
  selection reloads.
- Failed symbols stay in the list as `Failed`, so one delisted ticker cannot
  blank the dashboard.

### UI and memory

- Quote rows use a custom `Path` sparkline. Only the selected symbol renders a
  Swift Charts view with axes and a gradient, and the 1D/1M/6M/YTD/1Y picker
  reloads one chart at a time.
- The List/Grid switch changes layout only. Grid mode fixes three flexible
  columns and reuses the same sparkline path per tile; it never creates a chart
  per ticker. Tapping a tile presents the existing detail card in a sheet.
- The module is read-only and never treats a watchlist as holdings. No order,
  portfolio valuation, dividend, or advice logic is present.

### LAN and PWA

- `.stock` is a separate, sensitive, read-only capability. A paired device sees
  a **Stock** tab only when the status response lists `stock`.
- `GET /api/v1/stock?watchlist=&range=&limit=` returns the watchlists (combined
  views included) plus one page of quotes. The page is capped at 120 symbols;
  `totalSymbols` and `truncated` tell the client what was omitted.
- `GET /api/v1/stock/chart?symbol=&range=` returns the recent close series for
  one ticker, capped at 400 points.
- Both routes require `.stock`, audit the device name and outcome, and reject
  malformed symbols. `StockService.watchlistsForLAN`, `quotesForLAN`, and
  `chartForLAN` reuse the five-minute cache but never change the native
  portfolio, visible rows, `selectedSymbol`, or `detailRange`.
- The PWA renders rows with an inline SVG sparkline and a larger inline SVG
  chart. Failed symbols keep their row with an error; the browser cannot invent
  prices or write watchlists.

## Huawei Notes Strategy

Huawei Notepad and Apple Notes do not provide a reliable direct two-way synchronization mechanism that Nexora can assume.

Therefore:

- Use Nexora PWA as the primary cross-platform Notes client.
- Keep Huawei Notepad for handwriting and native Huawei-specific functionality.
- Support import/export workflows where the device exposes compatible formats.
- Validate export options on HarmonyOS 4.3.0.

Do not promise automatic synchronization of native Huawei Notepad content until it has been technically verified.

## Conflict Management

Never silently overwrite concurrent edits.

Suggested note states:

```text
SYNCED
LOCAL_MODIFIED
REMOTE_MODIFIED
CONFLICT
PENDING
ERROR
```

Conflict policy:

1. Detect the latest known revision.
2. Compare local and source modification state.
3. Identify possible concurrent changes.
4. Preserve both versions when conflict is detected.
5. Require explicit resolution when automatic merging is unsafe.

## Notes Data Model

Suggested fields:

```text
Note
├── nexora_note_id
├── source
├── source_note_id
├── title
├── content
├── folder_id
├── created_at
├── modified_at
├── revision
├── sync_status
└── last_synced_at
```

The Nexora internal ID must remain stable even when the source adapter changes.

# 8.5 NEXORA DEVICES

**Purpose:** Manage devices connected to the Nexora ecosystem.

Initial features:

- Device registration
- Device pairing
- Device identification
- Connection status
- Last seen
- Device permissions
- Revoke device access

## Device Categories

- macOS
- iOS
- Huawei HarmonyOS
- Android

## Pairing Flow

```mermaid
flowchart TD
    A["Open Nexora on Host"] --> B["Generate Pairing Request"]
    B --> C["Display Pairing Code"]
    C --> D["Client Enters Code"]
    D --> E["Host Verifies Request"]
    E --> F{"Approved?"}
    F -->|No| G["Reject Pairing"]
    F -->|Yes| H["Issue Device Credential"]
    H --> I["Store Credential Securely"]
    I --> J["Device Connected"]
```

## Security Requirements

- Explicit pairing approval
- Per-device credentials
- Credential revocation
- Request authentication
- Least-privilege access
- No anonymous write access

**Implementation note (Phase 5):** pairing, credential issuance, permission
management, revocation, and token verification are implemented locally. The
plaintext token is returned once; SQLite stores only a SHA-256 hash. There is
still no HTTP listener, so a client cannot yet submit a pairing request over
the LAN. That server work is Phase 5B and must reuse `DeviceAuthService` rather
than inventing a second auth path. See §21.10.

# 8.6 NEXORA AI

**Purpose:** Provide local AI assistance across Nexora modules.

## Core Decision

Use Ollama as the local AI runtime.

No external AI provider is required for the initial version.

## Architecture

```text
Nexora AI
    |
    v
AI Service Layer
    |
    v
Ollama Adapter
    |
    v
Local Ollama API
    |
    v
Selected Local Model
```

## Initial Features

- Model availability check
- Model selection
- Text summarization
- Notes assistance
- Document assistance
- Optional clipboard summarization
- AI service status

## Requirements

- AI must be optional.
- Core application must work when Ollama is unavailable.
- No automatic upload of private content.
- User must explicitly invoke AI processing on sensitive content.
- Show which model is being used.
- Handle timeouts and inference errors.
- Do not block the main UI during inference.

## Model Configuration

The model name must be configurable.

Do not hardcode a single model into the application.

The local model environment may change over time.

---

# 9. LAN COMMUNICATION ARCHITECTURE

## 9.1 Objective

Allow trusted devices to access Nexora services over the local network.

The Mac mini is the initial service host.

## 9.2 Communication Model

```text
Huawei PWA
      |
      | HTTPS / LAN
      v
Nexora LAN API
      |
      v
Application Core
      |
      +---- Notes
      +---- Files
      +---- Devices
      +---- AI
```

## 9.3 API Design

Use versioned API routes.

Example:

```text
/api/v1/status
/api/v1/devices
/api/v1/notes
/api/v1/files
/api/v1/ai
```

The API should expose application capabilities, not internal database tables.

Phase 8 adds a clipboard namespace, now implemented as a capability-gated,
read-only PWA surface:

```text
GET  /api/v1/clip/items
GET  /api/v1/clip/items/{id}
POST /api/v1/clip/copy
```

Clipboard payloads are highly sensitive, so this namespace is never available
to unpaired devices, requires the sensitive `.clipboard` capability, and is
never exposed outside the LAN. It cannot create history entries or upload
attachments.

## 9.4 Network Requirements

- LAN-only by default.
- No router port forwarding.
- No public internet exposure.
- Authenticated requests.
- Per-device access control.
- Request validation.
- Rate limiting where appropriate.
- Secure credential storage.
- TLS for sensitive LAN communication.

The implementation must account for local certificate trust and client onboarding.

Do not assume that every device automatically trusts a self-signed certificate.

## 9.5 PWA Requirements

The PWA should support:

- Responsive layout
- Installable experience where supported
- Authentication
- Session management
- Notes interface
- File browsing interface
- Read-only clipboard history with explicit copy actions
- Connection status
- Graceful offline/error states

PWA is a client, not a replacement for the native macOS host.

---

# 10. SECURITY ARCHITECTURE

Security must be implemented from the foundation, not added at the end.

## 10.1 Data Classification

| Category | Example | Handling |
|---|---|---|
| Public | App version | Normal display |
| Internal | File metadata | Authenticated access |
| Private | Notes and documents | Restricted access |
| Sensitive | Credentials | Keychain only |
| Highly sensitive | Clipboard contents | Local-only by default |

## 10.2 macOS Security

- Use Keychain for secrets.
- Use App Sandbox where practical.
- Request permissions only when necessary.
- Use security-scoped bookmarks for user-selected folders.
- Avoid private database access.
- Avoid logging sensitive content.
- Handle application automation permissions explicitly.

Some integrations may require additional entitlements or permissions. Document every exception.

## 10.3 Device Security

- Pairing approval
- Unique device credentials
- Authentication on every protected request
- Credential revocation
- Permission checks
- Session expiration where appropriate

## 10.4 Network Security

- LAN-only binding by default
- No public exposure
- Authenticated endpoints
- TLS for sensitive traffic
- Input validation
- Safe error responses

## 10.5 Privacy Defaults

| Feature | Default |
|---|---|
| Clipboard cloud sync | Disabled |
| Cross-device clipboard sharing | Disabled; explicit per-device opt-in (Phase 8) |
| Notes access | Local host integration |
| AI processing | User initiated |
| Device pairing | Manual approval |
| File access | User-selected locations |
| External AI API | Disabled |
| Telemetry | No external telemetry by default |

---

# 11. PERFORMANCE AND RESOURCE MANAGEMENT

The primary host is a Mac mini M4 Pro.

The application should remain lightweight even when several modules are enabled.

## 11.1 Performance Principles

1. Prefer event-driven processing.
2. Avoid unnecessary polling.
3. Use background tasks for expensive operations.
4. Avoid blocking the main thread.
5. Load large files lazily.
6. Use pagination for large lists.
7. Cache only what is necessary.
8. Release unused resources.
9. Avoid duplicate file indexing.
10. Measure before optimizing.

## 11.2 Resource Targets

These are engineering goals, not measured performance claims.

| Metric | Initial Goal |
|---|---|
| Idle CPU | Near-zero when no work is occurring |
| Idle memory | Minimize baseline footprint |
| UI responsiveness | No blocking during background tasks |
| Database | Efficient indexed queries |
| Clipboard monitoring | No aggressive polling |
| LAN API | Low overhead |
| AI inference | Isolated from UI execution |

## 11.3 Performance Testing

Measure:

- Application startup time
- Idle CPU usage
- Idle RAM usage
- Database query latency
- Clipboard capture overhead
- File indexing performance
- LAN request latency
- PWA responsiveness
- AI inference latency

Do not optimize based on assumptions alone.

---

# 12. USER INTERFACE ARCHITECTURE

## 12.1 Main Navigation

Suggested macOS sidebar:

```text
NEXORA

Overview

Workspace
  Clip
  Files
  Notes

Ecosystem
  Devices

Intelligence
  AI

System
  Settings
  Activity
```

## 12.2 Dashboard Layout

Recommended dashboard sections:

- Welcome / system status
- Connected devices
- Module status
- Recent files
- Recent notes
- Clipboard overview
- AI runtime status

The dashboard should prioritize useful information over decorative widgets.

## 12.3 UI Design Principles

- Native macOS appearance
- Consistent spacing
- Clear typography
- Minimal visual clutter
- Responsive layouts
- Accessible controls
- Consistent empty states
- Clear loading and error states

Do not over-design the interface before the application core is stable.

---

# 13. DEVELOPMENT ROADMAP

Development must be incremental.

Each phase must have a clear deliverable and completion criteria.

## 13.1 Phase Dependencies and Priority Order

Phase numbers define the default order, but some phases depend on others:

```mermaid
flowchart LR
    P1["Phase 1<br/>Core"] --> P2["Phase 2<br/>Clip (local)"]
    P1 --> P3["Phase 3<br/>Files"]
    P1 --> P4["Phase 4<br/>Notes"]
    P1 --> P5["Phase 5<br/>Devices"]
    P1 --> P6["Phase 6<br/>AI"]
    P1 --> P7["Phase 7<br/>Ecosystem + LAN/PWA"]
    P5 --> P5B["Phase 5B<br/>LAN Server"]
    P5B --> P7

    P5 --> P8["Phase 8<br/>Cross-device Clipboard"]
    P7 --> P8
    P4 -.->|"PWA base"| P8

    P5 --> P9["Phase 9<br/>Home MQTT"]
    P5B --> P9
```

Rules:

1. Phase 8 cannot start before Phase 5: clipboard sharing requires per-device
   credentials, permissions, and revocation.
2. Phase 8B (PWA clients) additionally requires the session/auth and PWA work
   from Phase 7.
3. Phase 8 is optional. Phases 3, 4, and 6 can proceed independently.
4. Do not expose clipboard endpoints before device authentication exists, even
   on a trusted LAN.
5. Phase 5B (LAN server) starts only after Phase 5 pairing and credential
   verification exist. Phase 7 builds the client UI on top of that server.
   Phase 4's deferred "Notes LAN API" belongs to 5B, and its PWA UI belongs to
   7; there is no separate Phase 4B.
6. Phase 9 (Home MQTT) depends on the Phase 5B TLS identity and LAN-only peer
   policy. It is independent of Phase 8 and does not expose MQTT to the public
   internet.

If cross-device clipboard is the highest priority, the recommended accelerated
order is:

```text
1 (done) → 2 (done) → 5 → 5B (LAN API + TLS) → 8A (macOS ↔ macOS)
→ 4 / remaining 7 (PWA) → 8B (Huawei / OPPO PWA) → 8C (iPhone, best effort)
→ 3 and 6 in parallel as needed
```

This changes priority, not architecture: Phase 5 and the LAN security model
remain prerequisites.

## PHASE 0 — CLEAN PROJECT SETUP

**Objective:** Create a completely new Nexora project.

Tasks:

1. Open Xcode.
2. Create a new macOS App project.
3. Set product name to `Nexora`.
4. Select SwiftUI interface.
5. Select Swift language.
6. Add Unit Tests.
7. Add UI Tests if available.
8. Save to `~/Projects/Nexora`.
9. Set a reasonable minimum macOS deployment target.
10. Enable appropriate sandbox capabilities.
11. Create the initial documentation files.

Recommended initial deployment target: macOS 14 or newer, subject to validation against required APIs.

Do not add external package dependencies.

Do not import code from another clipboard manager or starter repository.

Do not create a GitHub repository as a prerequisite.

**Deliverable:**

A clean, buildable Nexora macOS application.

## PHASE 1 — APPLICATION FOUNDATION

**Objective:** Establish the Nexora application shell and Core layer.

Tasks:

- NexoraApp entry point
- Main application window
- SwiftUI sidebar navigation
- Dashboard placeholder
- AppEnvironment
- Configuration manager
- Logging
- SQLite initialization
- Database migration foundation
- Module registration
- Basic error handling
- Unit tests for Core

Do not implement actual Clipboard, Files, Notes, LAN, or AI functionality in this phase.

**Acceptance Criteria:**

- Project builds successfully.
- App launches.
- Main window appears.
- Sidebar navigation works.
- Dashboard placeholder appears.
- SQLite initializes successfully.
- Logging works.
- Basic tests pass.
- No unnecessary third-party dependencies.

**Deliverable:** Stable Nexora Core + UI shell.

## PHASE 2 — NEXORA CLIP

**Objective:** Implement the native clipboard manager.

Tasks:

- Clipboard data models
- Native pasteboard monitoring
- Clipboard capture service
- SQLite repository
- Local attachment storage
- Retention cleanup
- Search
- Preview
- Pin and delete
- Pause/resume
- Application exclusions
- Paste operation

Testing:

- Plain text
- Rich text
- URL
- Image
- File references
- Unsupported formats
- Application exclusion
- Retention cleanup
- Pause/resume
- Memory and CPU behavior

**Deliverable:** Functional local clipboard manager.

## PHASE 3 — NEXORA FILES

**Status:** local hybrid delivered; Google Drive OAuth/API and incremental cloud
change tracking remain outstanding (§21.5).

**Objective:** Integrate Google Drive and provide file management.

Tasks:

- Google Drive desktop path selection
- Security-scoped bookmarks
- Local file browsing
- Metadata database
- Google Drive OAuth
- Google Drive API integration
- Initial indexing
- Incremental change tracking
- Offline policy display
- Search
- File activity
- UI integration

Testing:

- Google Drive root selection
- Bookmark restoration
- Permission recovery
- Streamed files
- Available offline files
- File metadata updates
- Network interruption
- Duplicate indexing
- Large directory handling

**Deliverable:** Hybrid Google Drive file management.

## PHASE 4 — NEXORA NOTES

**Status:** local Apple Notes bridge delivered. The Notes LAN API and PWA client
are deferred to Phase 5B (LAN server) and Phase 7 (PWA) because per-device
authentication does not exist until Phase 5; exposing note endpoints before that
would violate §9.4 and §10.3. The macOS client gained a date timeline and a
read-only HTML preview in 0.9.1; the preview gained faithful Apple Notes HTML
normalization in 0.9.3.

**Objective:** Integrate Apple Notes and expose Notes to PWA clients.

Tasks:

- Apple Notes adapter
- Read notes
- Create notes
- Edit supported content
- Folder mapping
- Local SQLite cache
- Revision tracking
- Conflict detection
- Notes LAN API
- Basic Notes PWA

Testing:

- Read existing notes
- Create new notes
- Edit notes
- Folder handling
- Concurrent edits
- Permission denial
- Apple Notes unavailable
- Rich text compatibility
- HarmonyOS browser compatibility

**Deliverable:** Apple Notes bridge with PWA access.

## PHASE 5 — NEXORA DEVICES

**Status:** local pairing, credential, permission, and revocation foundation
delivered. The HTTP listener and LAN client onboarding are Phase 5B.

**Objective:** Implement device registration and secure pairing.

Tasks:

- Device model
- Pairing flow
- Authentication
- Credential storage
- Device status
- Device permission management
- Revoke access
- LAN client registration (deferred to Phase 5B; no listener exists yet)

Testing:

- Successful pairing
- Rejected pairing
- Invalid credentials
- Revoked credentials
- Reconnection
- Multiple devices
- Network changes (requires the Phase 5B listener)

**Deliverable:** Secure device management.

**Implementation note (Phase 5):** schema v4 adds `devices`,
`device_credentials`, and `device_pairing_codes`. A host-generated 8-character
code (31-symbol alphabet, 5-minute TTL, one active code, single use) is stored
as a SHA-256 hash. Pairing creates a device with `.status` only and returns a
256-bit `nxr_` bearer token exactly once; SQLite stores only its hash. Revoking
a device disables every credential in the same transaction. Rotation revokes
the old credential and issues a new one. `DeviceAuthService` is the only token
verification path and is ready for the Phase 5B HTTP layer. The UI exposes
pairing, rename, per-capability switches, rotation, revocation, and removal. See
§21.10 for the file map, decisions, and limitations.

## PHASE 5B — LAN SERVER

**Status:** delivered (HTTP/1.1 + TLS over `NWListener`, Bonjour + `IP:port`
fallback, per-IP pairing rate limiting, `DeviceAuthService` enforcement, static
PWA shell, and read-only `/status`, `/notes`, `/files`). Full interactive PWA UI
remains Phase 7.

**Objective:** Expose authenticated Nexora capabilities to trusted devices on
the local network.

Tasks:

- Swift-only HTTP/1.1 server over `NWListener`; no Vapor, SwiftNIO, or other
  third-party dependency
- Bind to the LAN only, never the public internet; no router port forwarding
- Bonjour advertisement (`_nexora._tcp`) plus an explicit `IP:port` fallback
  because Android browsers often fail mDNS resolution
- TLS with a locally trusted certificate; document client onboarding and
  certificate pinning
- Bearer authentication through `DeviceAuthService`, with per-request
  capability checks
- Per-IP rate limiting and lockout for pairing attempts; pairing codes alone
  are not a substitute for network-level throttling
- `GET /api/v1/status` for every active device
- Read-only `GET /api/v1/notes` and `GET /api/v1/files` for devices with the
  matching read capability
- Static PWA shell hosting; the full client UI remains Phase 7
- Audit-friendly error mapping: every authentication failure becomes a generic
  `401`, never a hint about which check failed
- macOS firewall prompt documentation and a setting to choose the listening
  interface/port

Testing:

- Pair from a second Mac over the LAN
- Wrong and expired pairing codes
- Revoked device and rotated credential
- Capability-denied request returns `403` after a valid `401` distinction
- Server restart preserves device credentials
- IP change and Bonjour failure fallback
- TLS trust onboarding on HarmonyOS and Android browsers

**Deliverable:** Authenticated LAN API with a minimal read-only web surface.

## PHASE 6 — NEXORA AI

**Objective:** Integrate local Ollama services.

Tasks:

- Ollama connection
- Runtime status
- Model discovery
- Model selection
- Inference service
- Notes summarization
- Document assistance
- Optional clipboard assistance
- Error handling

Testing:

- Ollama unavailable
- Model unavailable
- Long-running inference
- Timeout
- Large input
- UI responsiveness
- Explicit user consent

**Deliverable:** Local AI assistant integrated into Nexora.

## PHASE 7 — ECOSYSTEM INTEGRATION

**Objective:** Connect all modules into one ecosystem.

Tasks:

- Unified status
- Shared activity system
- Cross-module navigation
- PWA improvements
- Device access policies
- Integration testing
- Resource profiling
- Security review
- Backup and recovery
- Documentation

**Deliverable:** Integrated Nexora ecosystem.

## PHASE 8 — CROSS-DEVICE CLIPBOARD (PROPOSED)

**Prerequisites:** Phase 5 and Phase 7 complete (see §13.1).

**Objective:** Allow explicitly trusted, paired devices to exchange selected
clipboard items over the LAN.

### Implementation status (0.9.5)

Phase 8B has started with a deliberately narrow, read-only PWA surface:

- `GET /api/v1/clip/items` lists history with search, a 200-item cap, and a
  500-character preview.
- `GET /api/v1/clip/items/{id}` returns plain text capped at 200,000 characters
  with `textTruncated`; RTF is hydrated for that record only and never sent.
- `POST /api/v1/clip/copy` re-copies an existing record to the Mac pasteboard.
- All routes require a paired device with `.clipboard`, audit device and
  outcome without content, and return the standard 401/403 responses.
- The PWA Clipboard tab copies text into the browser device and can send an
  existing item back to the Mac. Image items show a placeholder instead of
  transferring attachment bytes.

Stock uses the same pairing and audit path with a separate `.stock` capability:

- `GET /api/v1/stock` returns the watchlists and one page of quotes; the page is
  capped at 120 symbols with `totalSymbols`/`truncated`.
- `GET /api/v1/stock/chart` returns a bounded close series for one symbol.
- Neither route can edit watchlists, and the PWA tab stays hidden without
  `.stock`.

Still not implemented: macOS ↔ macOS relay (8A), browser-side compose/send
(no remote history creation), attachment transfer, and 8C iPhone behavior.
`ClipboardService.itemsForLAN` and a remote copy do not disturb the native
search list, and `ClipboardMonitor.ignoreNextChange()` prevents duplicate
capture after a remote copy.

### Scope boundaries

In scope:

- Opt-in clipboard sharing per device and per direction.
- Text, rich text, URLs, colors, image attachments, and file references.
- macOS ↔ macOS first, then PWA clients.

Out of scope:

- Public internet exposure or relay servers.
- Automatic background clipboard sync on iOS (platform limitation).
- File content transfer; Phase 8 shares references only.
- Clipboard collections, categorization, and AI processing.

### Delivery order

| Order | Milestone | Devices | Why this order |
|---|---|---|---|
| 1 | 8A — Native relay | Mac mini M4 Pro (host) ↔ MacBook Pro | Both ends are Swift; reuses pairing and LAN API |
| 2 | 8B — PWA client | Huawei MatePad Mini, future OPPO Android | Needs PWA session/auth from Phase 7 |
| 3 | 8C — Best effort | iPhone 13 via Safari/PWA | No background clipboard access on iOS; manual only |

Do not start 8B before 8A is stable. Do not promise automatic iPhone clipboard
sync in any phase. Exception: the read-only 8B surface shipped ahead of 8A in
0.9.5 because it needs no item envelope, upload path, or automatic sync; keep it
read-only until 8A is stable.

### PHASE 8A — macOS ↔ macOS clipboard relay

Tasks:

- Device permission model: `off`, `send`, `receive`, `both` per paired device.
- LAN API: `GET /api/v1/clip/items?since=`, `POST /api/v1/clip/items`,
  `DELETE /api/v1/clip/items/{id}`.
- Item envelope: id, kind, text, RTF, file paths, color, attachment checksum,
  source device, created timestamp.
- Deduplication by item id/checksum. History is append-only, so no conflict
  resolution is required.
- Payload limits: text/RTF ≤ 1 MB, image ≤ 10 MB per item. Reject larger items
  with a safe error response.
- TLS with certificate trust onboarding and pinning (§9.4). Every request
  carries the device credential from Phase 5.
- Manual "Send to device" is the default. Optional automatic sync is per device
  and off by default.
- Receiving device applies its own retention and attachment cleanup.
- Activity entries record device, kind, and result — never clipboard content.

Testing:

- Permission matrix, revoked or expired credentials, tampered payloads,
  oversized items, duplicate delivery, offline/retry, TLS failure, retention.

**Deliverable:** Secure opt-in clipboard relay between paired macOS devices.

### PHASE 8B — PWA clipboard (Huawei MatePad / OPPO)

Tasks:

- Received-items list with text, link, and image preview.
- Copy via an explicit user gesture; the Clipboard API requires a secure
  context and a gesture.
- Compose and send text and links. Images are read-only in the first iteration.
- Session and authentication from Phase 7, per-device permissions, and
  offline/error states.
- Validate on HarmonyOS 4.3.0 in a real browser.

Testing:

- Secure-context requirement, clipboard permission denial, session expiry,
  revoked device, image preview limits, offline behavior.

**Deliverable:** PWA clipboard access for non-Apple clients.

### PHASE 8C — iPhone (best effort)

- Safari/PWA access only. No background clipboard monitoring and no native iOS
  application in this phase.
- Never claim automatic iPhone clipboard synchronization. Document manual
  copy/paste behavior and its limitations.

**Deliverable:** Opt-in LAN clipboard sharing with macOS first, then PWA clients.

**Security review is mandatory before Phase 8 ships.**

---

## PHASE 9 — NEXORA HOME (MQTT)

**Prerequisites:** Phase 5 pairing/credentials and the Phase 5B TLS identity plus
LAN-only peer policy.

**Objective:** Let Nexora act as the local MQTT hub for ESP32, STM32, Arduino,
and Jetson nodes. Each microcontroller keeps its own UART, serial, RS485, or
ESP-NOW logic; Nexora only handles interconnection, state, commands, and access
control.

### Boundaries

- Nexora does not speak UART/serial/ESP-NOW and does not run motor, relay, or
  light firmware.
- Nexora owns the MQTT transport, node authentication, topic ACLs, latest-state
  cache, command audit, and the Home UI.
- Local-only: private LAN and loopback peers. No cloud relay, no public broker,
  and no MQTT bridge in 9A.
- No third-party Swift packages. The broker is written on
  `Network.framework` and Foundation.

### Phase 9A — delivered

- **MQTT 3.1.1 subset** in Swift: `CONNECT`/`CONNACK`, `PUBLISH` QoS 0/1,
  `PUBACK`, `SUBSCRIBE`/`SUBACK`, `UNSUBSCRIBE`/`UNSUBACK`, `PINGREQ`/`PINGRESP`,
  `DISCONNECT`, retained messages, last will, keep-alive, clean sessions, and
  `+` / `#` wildcards.
- **TLS 1.2+** on port `8883` by default, reusing the existing Keychain TLS
  identity. The listener accepts only private LAN and loopback peers, enforced
  before any MQTT byte is parsed.
- **Per-node credentials**: a client ID plus a one-time token. Only the
  SHA-256 hash is stored; an in-memory cache makes CONNECT synchronous and
  revocation effective on the next connection. Removing a node closes its live
  session immediately.
- **Topic namespace**:
  ```text
  nexora/<clientID>/availability        retained online/offline (LWT)
  nexora/<clientID>/<endpoint>/state    latest state
  nexora/<clientID>/<endpoint>/set      host command
  nexora/<clientID>/ack                 optional command acknowledgment
  ```
- **ACL**: a node may publish and subscribe only under
  `nexora/<clientID>/`. Wildcard subscriptions that escape the node prefix are
  rejected with `0x80`.
- **SQLite schema v5**: `iot_nodes`, `iot_endpoints`, `iot_endpoint_state`,
  `iot_events`, and `iot_commands`. Only the latest state per endpoint remains
  in memory; history is bounded to 7 days / 50,000 rows and pruned by one
  background task.
- **Home UI**: broker status, online/offline nodes, add/remove node with a
  one-time token, toggles for boolean endpoints, steppers for numeric endpoints,
  and read-only sensor/text values.
- **Settings → Home MQTT Broker**: opt-in toggle, port, status, connected and
  registered node counts, and error display.
- **Bounded resources**: at most 16 clients, 8 KiB per packet, 32 KiB receive
  buffer per connection, 256 retained topics, 32 subscriptions per client, and
  one global keep-alive timer.

### Phase 9B — delivered

- **Rooms and zones**: `iot_rooms` plus `iot_nodes.room_id`. Nodes can be
  assigned from the Home screen; deleting a room clears assignments instead of
  deleting nodes. The Home screen and PWA group/filter by room.
- **Scenes**: `iot_scenes` and ordered `iot_scene_actions` reference endpoints
  and raw values. Running a scene sends one command per action through the same
  broker path as a manual control. Deleting a scene cascades its actions and
  schedules.
- **Schedules**: `iot_schedules` stores a name, one scene, hour, minute, a
  weekday bitmask, an enabled flag, and `last_run_at`. One shared 20-second
  evaluator runs due scenes; the timestamp prevents duplicate runs in a minute.
- **PWA Home tab**: lists rooms, nodes, latest endpoint state, scenes, and
  schedules. Toggles, numeric steppers, and scene buttons are shown only with
  `homeControl`; read-only access uses `homeRead`.
- **Device capabilities**: `homeRead` and `homeControl`, both sensitive.
  `homeControl` is required for commands and scene runs.
- **LAN routes**: `GET /api/v1/home`, `POST /api/v1/home/command`, and
  `POST /api/v1/home/scene`, all authenticated and audited.
- **SQLite schema v6**: adds `iot_rooms`, `iot_scenes`, `iot_scene_actions`,
  `iot_schedules`, and the node room reference.

### Resource budget

The host baseline was ~121 MB RSS in Debug before this phase. The IoT module is
designed to stay below **+15 MB** for ≤10 nodes:

- one connection object per node, not per endpoint;
- one global keep-alive/retention scheduler, not a timer per node;
- no telemetry arrays in `@Observable` state;
- retained messages capped at 256;
- state written in small SQLite statements, with no per-message file I/O.

### Security and electrical safety

- MQTT credentials are separate from LAN device credentials, so revoking a
  phone does not disable a light and vice versa.
- Commands carry an `id` and `expires_at`. Firmware must ignore expired commands
  and enforce its own rate limits.
- Default fail-safe is **off** when the node boots or loses the broker.
- Mains loads require a certified relay/SSR, opto-isolation, fuse, earth,
  enclosure, and a physical override switch. Never connect an MCU pin directly
  to mains.
- AC fans need inrush/snubber review; dimmers need hardware and wiring that
  support them. Nexora only sends commands; safety stays in firmware and
  hardware.

### Testing

- Codec round-trips, malformed/oversized packets, and wildcard matching.
- Broker authentication, ACL rejection, QoS 1 acknowledgment, retained
  delivery, last will on abnormal close, will suppression on graceful
  disconnect, keep-alive expiry, and duplicate client replacement.
- Repository migrations, cascade deletion, state upsert, event pruning,
  command audit, and token-hash authentication.
- One loopback integration test through `NWListener` verifies real framing and
  CONNACK delivery.
- **External Python interop client** (`Scripts/test-mqtt-client.sh`) against the
  real Swift broker over TLS: 13 checks covering token auth, wildcard
  subscription, retained state, `/set`, `/ack`, LWT, retained offline
  availability, ACL rejection, and bad-token rejection. The harness compiles
  the same broker/TLS sources into an unsandboxed process because the app's
  XCTest host cannot spawn Python. See
  `Documentation/MQTT-Test-Client.md`.
- Last verified: **340 Swift tests, 0 failures** plus **13/13 external checks**.

### Known limitations (Phase 9A/9B)

- QoS 2, persistent sessions, MQTT 5, MQTT-over-WebSocket, a Mosquitto/Home
  Assistant bridge, topic mapping for existing firmware, automation rules, and
  a telemetry history UI are not implemented.
- Scenes are fire-and-forget. They do not wait for `/ack` or verify that a node
  reached the requested state; the next `/state` corrects the UI.
- Schedules are local-time and evaluated while Nexora is running. They do not
  catch up missed runs after the app was closed.
- The PWA Home tab is read/control only; creating rooms, scenes, and schedules
  happens in the Mac app.
- The MQTT client must trust the self-signed host certificate (pin the
  fingerprint or trust it manually), exactly like the HTTPS LAN server.
- No firmware is shipped. The topic contract and token flow are the contract;
  board-specific code stays in the user's ESP32/STM32/Jetson projects.
- Physical hardware round-trip and long-run memory measurement were not
  performed in this environment.
- Arduino Uno boards without networking are represented by an ESP32 or Jetson
  gateway; Nexora never talks to them directly over serial.

### Phase 9C+ (proposed)

- **9C** — topic mapping for existing firmware and an optional
  Mosquitto/Home Assistant bridge.
- **9D** — telemetry history views, richer automation rules, and MQTT 5 only if
  a real need appears.

---

# 14. DEVELOPMENT WORKFLOW

## 14.1 Development Rules

- Build one phase at a time.
- Do not implement future phases prematurely.
- Keep the project buildable after every meaningful change.
- Run tests after relevant modifications.
- Avoid unnecessary abstractions.
- Document architectural decisions.
- Do not silently change product requirements.
- Report limitations honestly.

## 14.2 Definition of Done

A feature is complete only when:

1. Implementation is complete.
2. Project builds successfully.
3. Relevant tests pass.
4. Error states are handled.
5. UI states are implemented.
6. Security implications are reviewed.
7. Documentation is updated.
8. No known regression remains unreported.

## 14.3 Change Management

For major architecture decisions, create an Architecture Decision Record.

Example:

```text
Documentation/
└── ADR/
    ├── ADR-001-SwiftUI-Primary-Application.md
    ├── ADR-002-SQLite-Local-Storage.md
    ├── ADR-003-Google-Drive-Hybrid-Sync.md
    ├── ADR-004-Apple-Notes-Integration.md
    └── ADR-005-LAN-First-Architecture.md
```

Every ADR should include:

- Context
- Decision
- Alternatives
- Consequences
- Status

---

# 15. TESTING STRATEGY

## 15.1 Unit Testing

Test:

- Core services
- Database repositories
- Data models
- Configuration
- Validation
- Module logic

## 15.2 Integration Testing

Test:

- SQLite integration
- Clipboard integration
- Google Drive integration
- Apple Notes integration
- Ollama integration
- LAN API
- Cross-device clipboard (Phase 8): pairing, permissions, deduplication, TLS, payload limits

## 15.3 UI Testing

Test:

- Application launch
- Sidebar navigation
- Empty states
- Loading states
- Error states
- Main module workflows

## 15.4 Ecosystem Testing

Test on actual devices:

- Mac mini M4 Pro
- MacBook Pro
- iPhone 13
- Huawei MatePad Mini / HarmonyOS 4.3.0
- Future Android device when available

Do not treat simulator or browser-only success as proof of cross-device compatibility.

For Phase 8, test every supported device pair explicitly. Huawei/OPPO clipboard
access must be validated in their real browsers over HTTPS, and iPhone behavior
must be documented as manual and best-effort.

---

# 16. BACKUP AND RECOVERY

Nexora must distinguish between application data and source-of-truth data.

| Data | Recovery Strategy |
|---|---|
| Google Drive files | Google Drive recovery/versioning capabilities |
| Apple Notes | Apple Notes / iCloud backup mechanisms |
| Nexora SQLite | Local backup and migration |
| Nexora configuration | Local backup |
| Device credentials | Re-pair if credentials cannot be safely restored |
| Clipboard history | Local retention; no cloud backup by default |
| Local attachments | Backup according to data ownership and retention |

Do not automatically back up secrets or clipboard content to Google Drive.

Database backups must use a SQLite-safe backup mechanism.

---

# 17. FUTURE EXPANSION

Potential future capabilities:

- Advanced file search
- Local AI knowledge retrieval
- Semantic search
- Note-to-file linking
- Smart inbox
- Device-to-device sharing
- Automated file organization
- Advanced PWA support
- Native Android client
- Additional cloud storage adapters
- Optional encrypted remote access

Cross-device clipboard synchronization has been promoted to **Phase 8** (§13).
The remaining items are future directions, not initial implementation
requirements.

Prioritize stability and reliability over feature count.

---

# 18. AI CODING AGENT RULES

This section is mandatory for any AI agent working on Nexora.

## 18.1 Project Initialization Rules

The project starts from a clean Xcode macOS application.

The agent must:

- Work with the newly created local project.
- Inspect the actual project structure before modifying it.
- Use Swift and SwiftUI.
- Preserve existing working code.
- Create only files required for the current phase.
- Avoid unnecessary dependencies.
- Keep the application buildable.

The agent must NOT:

- Assume an existing GitHub repository.
- Clone an existing repository.
- Introduce Pesty.
- Import a third-party clipboard engine.
- Replace SwiftUI with Electron.
- Introduce Rust without explicit approval.
- Create a separate backend without justification.
- Implement future modules prematurely.
- Invent completed tests or build results.

## 18.2 Coding Standards

- Use clear Swift naming conventions.
- Prefer small, focused types.
- Keep UI and business logic separated.
- Use dependency injection where appropriate.
- Use structured concurrency appropriately.
- Avoid force unwraps unless demonstrably safe.
- Handle errors explicitly.
- Avoid unnecessary global state.
- Keep database operations off the main thread.
- Respect SwiftUI state management conventions.

## 18.3 Architecture Standards

- Core owns shared infrastructure.
- Modules own their domain logic.
- Integrations isolate external system dependencies.
- UI communicates through appropriate application services.
- Data access must be explicit.
- Secrets must use Keychain.
- External service failures must not crash the application.

## 18.4 Work Execution Protocol

For every task:

1. Inspect the existing implementation.
2. Identify the exact scope.
3. Explain the implementation plan briefly.
4. Modify only relevant files.
5. Build the project.
6. Run relevant tests.
7. Fix errors introduced by the changes.
8. Report the result.
9. List remaining limitations.

## 18.5 Completion Report

Every phase must end with:

```text
PHASE:
IMPLEMENTED:
FILES CREATED:
FILES MODIFIED:
BUILD STATUS:
TEST STATUS:
KNOWN ISSUES:
SECURITY NOTES:
NEXT RECOMMENDED STEP:
```

Never claim that a feature works on Huawei, iPhone, or another physical device without actual testing on that device.

---

# 19. IMMEDIATE IMPLEMENTATION TASK

The first task for the AI coding agent is **PHASE 1 — APPLICATION FOUNDATION**.

Do not implement all Nexora modules now.

## Initial Scope

Implement only:

1. Nexora application entry point.
2. Main SwiftUI window.
3. Sidebar navigation.
4. Dashboard placeholder.
5. Core application environment.
6. Configuration foundation.
7. Logging.
8. SQLite initialization.
9. Basic module registration.
10. Basic unit tests.

## Expected Main Navigation

```text
NEXORA

Overview

Workspace
  Clip
  Files
  Notes

Ecosystem
  Devices

Intelligence
  AI

System
  Settings
```

For this phase, non-Dashboard pages can be simple placeholders.

They must not contain unfinished feature logic.

## Phase 1 Completion Conditions

- Clean Xcode project.
- Successful build.
- Application launches.
- Main window displays correctly.
- Sidebar navigation works.
- Dashboard placeholder works.
- Core initialization works.
- SQLite database initializes.
- Logging is operational.
- Basic tests pass.
- No unnecessary third-party dependencies.
- No Pesty or other clipboard engine.

**STOP after Phase 1.**

Do not proceed to Phase 2 until the implementation has been reviewed and approved.

---

# 20. FINAL ARCHITECTURAL DIRECTION

Nexora should evolve into a native personal ecosystem platform centered on the Mac mini.

The Mac mini provides the integration layer.

Apple Notes remains the primary note source.

Google Drive remains the file synchronization engine.

SwiftUI provides the native macOS experience.

PWA provides access for Huawei and Android clients.

SQLite provides local application persistence.

Ollama provides local AI capabilities.

The LAN API connects trusted devices.

The system should remain modular, secure, lightweight, and maintainable.

**The priority is not to build every feature immediately. The priority is to establish a reliable foundation that can support the entire Nexora ecosystem over time.**

**NEXORA — Connect your digital world.**

---

# 21. IMPLEMENTATION STATUS

**Last updated:** 2026-12-10
**Toolchain:** Xcode 27.2, Swift 6.3 toolchain, Swift language mode 5, macOS 14 deployment target, arm64
**Dependencies:** none (no SPM packages, no third-party code)

## 21.1 Phase Status

| Phase | Status |
|---|---|
| 0 — Clean Project Setup | Complete |
| 1 — Application Foundation | Complete |
| 2 — Nexora Clip | Complete |
| 3 — Nexora Files | Complete (local hybrid; Drive API deferred) |
| 4 — Nexora Notes | Complete (local Apple Notes bridge; read-only LAN Notes delivered in 5B) |
| 5 — Nexora Devices | Complete (local pairing, credentials, permissions, revocation) |
| 5B — LAN Server | Complete (HTTPS over `NWListener`, Bonjour + `IP:port`, rate-limited pairing, read-only Notes/Files) |
| 6 — Nexora AI | Complete (local Ollama runtime, dynamic model discovery, explicit text/notes/documents/opt-in clipboard) |
| 7 — Ecosystem Integration | Complete for 7A/7B/7C/7D/7E/7G (Share browse/download/upload/rename/delete + folder rules + streamed transfers + media playback); 7F SMB status pending |
| 8 — Cross-Device Clipboard (proposed) | Not started; depends on Phases 5 and 7 |
| 9 — Nexora Home (MQTT) | Phase 9A complete (Swift MQTT 3.1.1 broker over TLS, node registry, ACL, retained/LWT, Home UI); Phase 9B complete (rooms/zones, scenes, schedules, PWA Home) |

## 21.2 Actual Project Layout

```text
Nexora/
├── ARCHITECTURE_FLOW.md
├── README.md
├── CHANGELOG.md
├── .gitignore
├── Config/
│   ├── Nexora.entitlements          # Sandbox, network server/client, user-selected files, bookmarks, Notes Apple Events
│   └── Info.plist                   # NSBonjourServices (_nexora._tcp), NSLocalNetworkUsageDescription
├── Scripts/                          # build-app.sh, test.sh, make-shortcut.sh, measure-memory.sh
├── Nexora.xcodeproj/
│   ├── project.pbxproj              # synchronized folder groups
│   └── xcshareddata/xcschemes/Nexora.xcscheme
├── Nexora/
│   ├── App/                         # NexoraApp, AppDelegate, AppEnvironment
│   ├── Core/
│   │   ├── Configuration/           # ConfigurationManager
│   │   ├── Database/                # DatabaseManager, SQLiteConnection, migrations
│   │   ├── Errors/
│   │   ├── Logging/                 # Logging protocol, AppLogger (OSLog)
│   │   ├── Modules/                 # NexoraModule, ModuleRegistry, identifiers
│   │   └── Utilities/               # AppDirectories
│   ├── UI/
│   │   ├── Components/              # StatusCard
│   │   ├── Layout/                  # RootView, placeholders, initialization views
│   │   ├── Navigation/              # AppSection, SidebarView
│   │   ├── Settings/                # SettingsView
│   │   └── Theme/
│   ├── Modules/
│   │   ├── Dashboard/               # DashboardModule, DashboardView
│   │   ├── Clipboard/               # Models, Services, Repositories, Views
│   │   ├── Files/                   # Models, Services, Repositories, Views
│   │   ├── Notes/                   # Models, Services, Repositories, Views (Apple Notes bridge)
│   │   ├── Devices/                 # Models, Services, Repositories, Views (pairing + credentials)
│   │   ├── Home/                    # Models, Repositories, Services, Views (MQTT nodes, state, commands)
│   │   └── AI/                      # Models, Services (OllamaAdapter, AIService), Views (AIView)
│   ├── Integrations/
│   │   ├── LAN/                     # NWListener HTTP/1.1+TLS server, X.509/Keychain TLS, rate limiter, router, PWA shell
│   │   └── MQTT/                    # MQTT 3.1.1 codec, broker, NWListener TLS transport
│   └── Resources/                   # Assets.xcassets, Localizable.xcstrings
├── NexoraTests/
│   ├── Core/
│   ├── Integrations/
│   ├── Modules/
│   └── Support/
└── Documentation/
    └── ADR/
        ├── ADR-004-Apple-Notes-Integration.md
        ├── ADR-005-Device-Pairing-And-Credentials.md
        ├── ADR-006-LAN-Server-And-TLS.md
        └── ADR-007-Local-Ollama-AI.md
```

Deviation from §5.1: the entitlements file lives in `Config/` outside the
synchronized source folder so it is never treated as a bundled resource.
`Documentation/ADR` contains ADR-004 (Apple Notes) and ADR-005 (device pairing);
earlier decisions are recorded here and in code comments.

## 21.3 Phase 1 — Application Foundation

Implemented:

- `NexoraApp` entry point, `AppDelegate`, single `WindowGroup`, minimum window 960×600.
- Sidebar navigation matching §19: Overview, Workspace (Clip/Files/Notes), Ecosystem (Devices), Intelligence (AI), System (Settings).
- Dashboard with Core, Database, Modules, and Platform status plus module lifecycle rows.
- `AppEnvironment` as explicit composition root; no per-service global singletons.
- `ConfigurationManager` over `UserDefaults` for non-secret preferences only.
- `AppLogger` using OSLog with levels, categories, and private metadata. Message text is public, therefore sensitive values must never be interpolated into messages.
- `DatabaseManager` actor: WAL mode, `synchronous=NORMAL`, foreign keys, busy timeout, `PRAGMA user_version` schema versioning, `schema_migrations` audit table, migration runner, transactions, typed bindings.
- `ModuleRegistry` with statuses `registered/initializing/initialized/failed` and a `shutdown` lifecycle hook.
- App Sandbox enabled; ad-hoc signing for local development.
- 24 unit tests at the end of Phase 1.

Phase 1 known limitations at the time (now partially resolved): no graceful
database shutdown on app termination; no UI tests; empty app icon; Debug builds
without Hardened Runtime.

## 21.4 Phase 2 — Nexora Clip

### Data model (schema version 1)

`clipboard_items`:

| Column | Notes |
|---|---|
| `id` | UUID string, primary key |
| `kind` | `text`, `richText`, `url`, `image`, `files`, `color` |
| `text_content` | plain text, URL, hex color, or file-name preview |
| `rich_text_rtf` | preserved RTF blob for rich text items |
| `file_paths` | JSON array of file paths |
| `color_hex` | `#RRGGBB` |
| `attachment_file_name` | PNG file name in attachment storage |
| `byte_size` | captured payload size |
| `source_app_name`, `source_app_bundle_id` | originating application |
| `created_at` | Unix timestamp (REAL) |
| `is_pinned` | 0/1, pinned items sort first |

Indexes: `created_at DESC`, `is_pinned`.

Image attachments are stored at
`Application Support/Nexora/Attachments/Clipboard/<uuid>.png`, separate from
SQLite, and are deleted when their parent record is deleted, cleared, or expired.

### Capture behavior

Capture priority per pasteboard snapshot:

1. File references → `files` (max 50 paths).
2. Non-empty string:
   - `http`, `https`, `mailto`, or `file` URL → `url`
   - otherwise RTF present (≤ 1 MB) → `richText`
   - otherwise → `text`
3. Color → `color` (`#RRGGBB`, sRGB).
4. Image (PNG directly or TIFF converted to PNG, ≤ 25 MB) → `image` + attachment.
5. Anything else → ignored.

Limits: text ≤ 1 MB, RTF ≤ 1 MB, image ≤ 25 MB, 50 file references.
Oversized or unsupported content fails silently (debug log only, no content logged).

### Monitoring and retention

- `ClipboardMonitor` compares `NSPasteboard.changeCount` every 0.75 s on the
  main run loop (`common` mode). Pasteboard contents are read only when the
  count changes; no aggressive polling.
- Monitoring runs while Nexora is open, independent of the selected sidebar page.
- Session pause/resume from the Clip toolbar; resuming resets the change counter
  so content copied during the pause is not captured.
- Global capture switch and per-application exclusions in Settings. The app's own
  bundle is always skipped.
- Retention cleanup runs at startup and every 10 minutes. Unpinned items older
  than the configured retention (default 24 h) are removed with attachments.
- **Decision:** pinned items are exempt from retention cleanup, so “pinned”
  remains meaningful. This is a documented clarification of the 24-hour default.
- **Decision:** “paste” copies the record back to `NSPasteboard`. Synthetic
  Cmd+V is not implemented because it requires Accessibility permission.

### User interface

- Clip screen: searchable history list + preview pane (HSplitView).
- Preview supports text, links, images, files, colors; rich text previews as
  plain text while RTF is preserved for copy.
- Actions: Copy, Pin/Unpin, Delete, Clear History (with confirmation),
  context menu equivalents.
- Settings screen: capture toggle, retention stepper (1–720 h), exclusion list
  populated from currently running applications.

### Verification

- `xcodebuild ... build` → `** BUILD SUCCEEDED **`
- `xcodebuild ... test` → **49 tests, 0 failures**
  (Core: database, configuration, modules, environment, navigation;
  Clipboard: repository, capture, paste, service/monitor integration)
- End-to-end smoke test: app launched, `pbcopy` content captured, row present in
  `clipboard_items`, `PRAGMA user_version = 1`.

## 21.5 Phase 3 — Nexora Files (local hybrid)

### Scope delivered

Google Drive for desktop remains the synchronization engine. Phase 3 adds a
local metadata catalog over the folder the user selects; it never uploads,
downloads, or mutates file contents.

- Root selection through `NSOpenPanel`; Google Drive mount paths are not
  hardcoded.
- App-scoped security-scoped bookmark persisted in `ConfigurationManager`,
  restored on launch, and refreshed when macOS reports it stale. A failed
  resolution clears the bookmark and asks the user to choose the folder again.
- Sandbox entitlements: `files.user-selected.read-write` and
  `files.bookmarks.app-scope`.
- Schema version 2:
  - `indexed_files`: `relative_path` (primary key), `name`, `kind`, `mime_type`,
    `byte_size`, `modified_at`, `is_directory`, `availability`,
    `offline_policy`, `section`, `is_favorite`, `indexed_at`, `scan_token`.
  - Indexes on name (NOCASE), modified time, section, and favorite.
  - `file_index_state`: selected root path, last index time, indexed count, and
    the current scan token.
- Metadata-only scanner using `FileManager.enumerator`, run on a detached task,
  emitting batches of 500. Hidden files, package descendants, and symlinks are
  skipped. File contents are never read.
- Incremental re-index behavior: each run writes a new scan token, then prunes
  rows that were not seen. Cancelled or failed runs remove only their partial
  rows. Favorites survive re-indexing because the upsert never overwrites
  `is_favorite`.
- Cancellation stops enumeration and rolls back partial rows.
- Offline policy is resolved from the recommended PEB structure (§8.3) and is
  display-only.
- Availability is resolved as `Local`, `Cloud`, or `Unknown`:
  - iCloud/ubiquitous items use the system downloading status.
  - File Provider streamed items are treated as cloud when the logical size is
    non-zero but allocated blocks are zero.
  - Directories and ambiguous results are `Unknown` rather than guessed.
- Files screen:
  - Sections: Overview, Shared, Personal, Devices, Recent, Favorites.
  - Searchable table with Name, Type, Size, Location, Availability, and
    Modified.
  - A remembered "shown" size filter (All, 1 KB, 4 KB, 16 KB, 64 KB, 1 MB+)
    hides tiny junk entries. Folders are always kept visible so the list stays
    browsable. The filter is display-only; hidden rows stay indexed and become
    searchable again when the filter returns to All sizes.
  - Detail pane with kind, size, timestamps, location, availability, offline
    policy, MIME type, and indexed time.
  - Inline **Quick Look** preview for non-folder entries, rendered by the system
    preview agent. One `QLPreviewView` exists for the current selection and is
    closed when the pane disappears. Cloud-only files that are not on disk show
    a download placeholder instead.
  - Actions: Open, Reveal in Finder, Copy Path, Add/Remove Favorite, Index Now,
    Choose Folder. Context menu and double-click equivalents.
  - Search is debounced; the UI shows at most 2,000 rows and 500 recent rows
    while the database keeps the full index.
- Settings: selected folder, Index Now, Cancel, Clear Local Index, and the
  indexed/last-indexed status.

### Verification

- `xcodebuild ... build` → `** BUILD SUCCEEDED **`
- `xcodebuild ... test` → **71 tests, 0 failures**
  (Core 26, Clip 24, Files 21: policy resolution, repository pruning and
  favorites, indexer metadata and batching, service orchestration/restoration)
- Schema version 2 is applied by the existing migration runner.

## 21.6 Phase 2 Known Limitations

- Rich text preview is plain text; RTF is preserved for copy/paste only.
- HTML clipboard representations are not preserved.
- Captured file references store paths only. Reading file contents later is
  subject to sandbox/security-scoped access and belongs to Phase 3.
- No synthetic paste (Cmd+V) and no global hotkey yet.
- Exclusions can only be added from currently running applications.
- No clipboard search ranking, collections, or categorization.
- No cloud synchronization of clipboard data (intentional).
- Monitoring requires the application to be running; no login item/background
  agent yet.
- Cleanup runs on a fixed 10-minute timer plus startup; it is not rescheduled by
  preference changes until restart of the module.
- App icon: a native blue node-and-link "N" ships in every macOS size
  (16–1024 px) through the asset catalog plus an `AppIcon.icns` fallback.
  `Scripts/make-icon.sh` regenerates it.
- No UI tests yet; visual verification requires launching the app manually.

## 21.7 Phase 3 Known Limitations

- Google Drive OAuth, Drive API calls, incremental `changes.list` tracking,
  Drive file IDs, checksums, and versions are **not implemented**. They are
  deferred to Phase 3B because they require a Google Cloud OAuth client,
  network entitlements, and a security review. The local index is the current
  source of truth.
- Index refresh is manual: the first folder selection and **Index Now**. There is
  no file-system watcher yet, so changes appear after a re-index.
- Availability is a metadata heuristic for File Provider mounts and may label
  unusual providers as `Unknown`. No public API exposes every provider's
  download state.
- Offline policy is display-only. Nexora does not change Google Drive's offline
  settings and does not claim to.
- Quick Look preview was added in 0.9.2. The list still has no thumbnails, and
  there are still no content operations. Opening a cloud-only file may cause
  Google Drive to materialize it.
- Search uses substring `LIKE` matching, not full-text ranking or filters beyond
  section and favorite.
- The table shows at most 2,000 rows and 500 recent rows; the database stores
  the full index.
- Bookmarks must be granted again if the folder is moved, deleted, or its
  permission is revoked. The app detects this but cannot repair it silently.
- Cancelling a large index discards that run; the next run starts from the
  beginning.
- A single unreadable subfolder is skipped without a per-entry error report; only
  an unreadable root aborts the run.
- No UI tests yet. Visual verification requires launching the app manually; the
  environment could not capture screenshots.

## 21.8 Phase 4 — Nexora Notes (local bridge)

### Scope delivered

Apple Notes remains the source of truth. Nexora never opens or modifies Apple's
private Notes database.

- Integration through native AppleScript automation (`NSAppleScript`), not
  direct database access.
- App Sandbox entitlement `com.apple.security.automation.apple-events` and
  `NSAppleEventsUsageDescription`; macOS Automation permission is requested on
  the first user-initiated sync.
- Documented entitlement exception (§10.2):
  `com.apple.security.temporary-exception.apple-events` scoped to
  `com.apple.notes`. On macOS 26 the App Sandbox still denies
  `appleevent-send com.apple.notes` with only the automation entitlement, so
  every Apple Event fails with the misleading `-600` ("application isn't
  running") before macOS can prompt. The exception grants no TCC consent by
  itself; macOS still asks the user before Nexora may control Notes.
- Sandboxed apps must preflight with `AEDeterminePermissionToAutomateTarget`
  so the Automation prompt is requested deliberately instead of relying on a
  failed event send. `AutomationPermission` runs that preflight on a background
  queue before the first script, launching Notes if needed, and maps denial,
  timeout, and "target not running" to explicit errors.
- No automatic Apple Notes access at launch. The app loads the local cache and
  waits for an explicit **Sync Now**, so launch never blocks or prompts. After
  that first manual sync, an optional in-app timer can refresh the cache every
  1 or 5 minutes (Settings → Notes → Auto-refresh, default 5 minutes).
- The timer is conservative: it stays idle until a manual sync has granted
  Automation access, skips when Apple Notes is not running (so it never
  launches the app on its own), and pauses during a sync, save, or unresolved
  conflict. It runs only while Nexora is open; there is no background agent or
  login item.
- **iCloud sync is untouched.** Nexora never reads Apple's private Notes
  database, never controls iCloud or Notes' sync engine, and never runs a
  separate background process. Manual and automatic refresh only read what the
  local Notes app already has. Cross-device propagation is handled entirely by
  macOS/iCloud, so Nexora cannot delay, pause, or break it.
- **No deletes in Apple Notes.** The adapter has no delete AppleScript. When a
  note disappears from the source, Nexora only removes its own cached row;
  Apple Notes keeps the note (and its own Recently Deleted copy).
- Writes to Apple Notes happen only from explicit user actions: Save, New Note,
  and Resolve Conflict. Browsing, searching, selecting, manual sync, and
  automatic refresh are read-only; a unit test asserts that sync never calls
  `createNote` or `updateNote`.
- When the cache is older than 24 hours, the Notes screen shows a banner with
  the cache time and a **Sync Now** button. This distinguishes "Nexora has not
  refreshed its cache" from "iCloud has not synced"; Nexora cannot trigger or
  block iCloud itself.
- Schema version 3:
  - `notes`: `id` (Nexora UUID), `source`, `source_note_id` (Apple Notes ID),
    `title`, `content_html`, `plain_text`, `folder_id`, `folder_name`,
    `created_at`, `modified_at`, `source_modified_at`, `revision`,
    `sync_status`, `last_synced_at`, `remote_title`, `remote_content_html`,
    `remote_modified_at`, `last_error`.
  - Unique index on `(source, source_note_id)`; indexes on folder, modified
    time, and sync status.
  - `note_folders`: folder ID, name, account name, last sync time.
  - `note_sync_state`: last sync, cached count, permission state, last error.
- Sync behavior:
  - **Incremental by default:** a metadata-only AppleScript pass
    (`fetchNoteSummaries`) lists ids, titles, folders, and modification dates.
    Bodies are fetched only for new or changed notes, so syncing an unchanged
    library reads no note HTML.
  - **Body-free diffing:** `NoteSyncInfo` keeps id, source id, status, source
    modification date, and revision. Sync never loads the whole cache.
  - **Bounded writes:** changed bodies are upserted in batches of 25, so an
    initial sync of a large library does not hold every note in memory before
    the first write.
  - New source notes are inserted with a stable Nexora UUID.
  - Unchanged local rows are refreshed from the source, preserving the Nexora
    UUID.
  - Rows with local edits are never overwritten silently. If the source
    modification date advanced, both versions are preserved in the row and the
    note is marked `conflict`.
  - Every cached row missing from the source is pruned, including rows with
    local edits or an unresolved conflict. Apple Notes is the source of truth,
    and its own Recently Deleted folder remains the recovery copy. A single-note
    save or refresh that finds the note missing still preserves the draft as a
    conflict until the next full sync removes it.
  - Password-protected or otherwise unreadable notes are skipped by the script.
  - The "Recently Deleted" folder is filtered by name on a best-effort basis.
- Editing:
  - Reads show plain text extracted from the Apple Notes HTML body.
  - Saving writes back plain text converted to simple HTML and replaces rich
    formatting for that note.
  - Save performs a revision check first; a concurrent source change produces a
    conflict instead of an overwrite.
  - Conflict resolution offers **Keep My Version** (pushes the latest editor
    content after re-checking the source) or **Use Apple Notes Version**
    (applies the stored remote snapshot). Reload is disabled until the conflict
    is resolved.
- Creating notes is supported, including choosing an existing folder.
- UI:
  - Notes screen with folder filter, debounced search, note list, and editor.
  - The list binds to `NoteSummary` rows with a 200-character snippet. Selecting
    a note loads its body from SQLite on demand; the list never holds note
    bodies. The AI notes picker follows the same pattern.
  - Conflict banner with a preview of the Apple Notes version; the editor marks
    unsaved local changes in its footer. Failures surface as an alert.
  - New Note sheet; Sync Now toolbar action; empty, loading, and permission
    states.
  - Settings section for source status, cached count, last sync, automation
    permission, sync, and clearing the cache. Clearing removes cached notes and
    folders; Apple Notes is untouched.
- Notes are local-only. No LAN endpoint or web client is exposed until Phase 5B
  provides the authenticated server; Phase 5 now supplies the credentials and
  capability checks it needs.

### Verification performed

- `swiftc -typecheck` over all app sources with the macOS 14 SDK: **passed**.
- All AppleScript templates (folder list, note list, single note, create, and
  update) compiled with `osacompile`: **passed**.
- A temporary executable harness compiled the real database, migration,
  repository, and Notes service sources and ran the core flows: **passed**
  (fresh v3 schema, v2→v3 upgrade, repository round trip, upsert deduplication,
  sync, local save, both conflict resolutions, create, search, folder filter,
  pruning, permission denial).
- `xcodebuild build` (Xcode 27.2, Debug, macOS destination): **BUILD SUCCEEDED**
  with no compiler warnings. The built `Nexora.app` carries
  `NSAppleEventsUsageDescription`, `CFBundleShortVersionString 0.4.0`, the
  `com.apple.security.automation.apple-events` entitlement, and the
  `com.apple.security.temporary-exception.apple-events` exception scoped to
  `com.apple.notes`.
- A signed sandbox probe with the same entitlements reproduced the original
  `appleevent-send com.apple.notes` sandbox denial with only the automation
  entitlement, and succeeded once the Notes-scoped exception was added (macOS
  then showed its Automation prompt). This is what motivated the preflight and
  the entitlement exception.
- `xcodebuild test`: **TEST SUCCEEDED** — all **98** unit tests executed with
  **0 failures**, including the content transformer, repository, and service
  sync/conflict suites.
- Final re-verification after reconciling duplicate draft files: `xcodebuild
  build` succeeded, the full suite passed **131/131** (27 of them Notes tests),
  and a smoke launch stayed alive against the existing schema-v4 database. The
  container database already contains `notes`, `note_folders`, and
  `note_sync_state` with zero cached notes, so no migration work remains.
- The full Apple Notes round trip was **not** tested on a machine with Notes
  automation permission. It requires manual verification on the Mac mini.
- v0.7.3 (lazy list, incremental sync): `xcodebuild test` → **200 tests, 0
  failures**. New coverage asserts that summaries truncate to 200 characters,
  sync metadata excludes bodies, selection loads a body on demand, and an
  unchanged sync performs zero note-body reads while a single edit performs
  exactly one.

### Memory profile (v0.7.3)

- Fresh launch: **46–60 MB physical footprint, 67–85 MB peak** (sampled with
  `Scripts/measure-memory.sh`). RSS reads ~112–136 MB because it includes
  shared framework pages; the footprint is what Activity Monitor reports and
  is the fair comparison against Apple Notes.
- Stress test with **543 cached notes / 61 MB of bodies**: **60 MB footprint,
  81 MB peak**, because the list reads snippets and sync reads metadata only.
- Target: stay below Apple Notes' ~150 MB baseline. Do not reintroduce
  `SELECT *` note queries on the list or sync paths.
- Opening the Notes tab with 500 rows was not UI-automated in this
  environment; the measurements cover launch, background services, and the
  notes data layer.

## 21.9 Phase 4 Known Limitations

- The real Apple Notes round trip, Automation prompt, and permission denial
  recovery require manual testing on the host Mac. AppleScript output was not
  executed here.
- Automation permission is tied to the app's code signature. Ad-hoc Debug
  builds may need to be re-approved after a rebuild, because the ad-hoc code
  requirement includes the build's hash. Developer ID signing removes that
  churn for distribution.
- The consent prompt is requested through `AEDeterminePermissionToAutomateTarget`
  and can only appear while Notes is running. If the system never answers, the
  request times out after 60 seconds instead of leaving the sync spinner stuck.
- `com.apple.security.temporary-exception.apple-events` is a temporary
  exception entitlement. It is acceptable for this local build, but Mac App
  Store distribution would need an alternative (Apple usually requires
  `com.apple.security.scripting-targets` access groups, which Notes does not
  publish). Revisit before any App Store submission.
- Editing is plain-text based. Saving an edited note replaces rich text,
  lists, tables, images, and other attachments with simple HTML. Images, tables,
  checklists, handwriting, and attachments are not supported yet.
- Sync still enumerates every note's metadata through one serial AppleScript
  pass. Changes are detected by comparing modification dates, so an unchanged
  library reads no bodies, but the metadata walk itself grows with library size.
- HTML-to-text conversion is pure Swift and runs off the main actor. Conflict
  previews convert the remote HTML on demand while the banner is shown.
- The LAN notes list still returns full note text for the requested page
  (default 100, max 500). Large libraries over LAN are bounded per request, not
  by a streaming or summary DTO.
- Search uses `LIKE` over title and plain text; SQLite FTS5 is not implemented.
- Conflict notes must be resolved explicitly. **Reload from Apple Notes** is
  disabled while a conflict is unresolved so the stored local draft cannot be
  discarded silently.
- Full HTML bodies are stored in SQLite, so the cache can grow with note size.
  Attachments are not cached.
- "Recently Deleted" is filtered by a fixed list of localized folder names. A
  trash folder with an unrecognized name could still be indexed.
- Password-protected notes are skipped because AppleScript cannot read them.
- Deleting a note from Nexora's own UI is not implemented. Deleting it in Apple
  Notes removes the cached row on the next sync, including rows with local
  edits. Folder creation, folder renaming, moving notes between folders, and
  conflict history are not implemented.
- Search uses substring `LIKE` matching over title and plain text. The UI shows
  at most 500 cached rows per query.
- There is no background sync, file-system watcher, or automatic refresh.
- The Notes LAN API is read-only and delivered in Phase 5B. Interactive note
  editing in the PWA remains Phase 7.
- No UI tests yet; visual verification requires launching the app manually.

## 21.10 Phase 5 — Nexora Devices (local core)

### Delivered scope

Phase 5 delivers the security foundation the LAN server and the Notes PWA
depend on. It deliberately does **not** open a socket. This local core is also
referred to as **Phase 5A** to distinguish it from Phase 5B (LAN server).

Implemented:

- Device records with platform, status, capabilities, creation, last-seen, and
  revocation timestamps.
- One-time pairing codes with a five-minute TTL and single use.
- 256-bit bearer credentials issued once and stored only as SHA-256 hashes.
- `DeviceAuthService` for token verification and capability checks (the only
  authentication path; Phase 5B must call it rather than reimplement it).
- Least-privilege capability management, credential rotation, revocation, and
  removal.
- Devices screen and a once-only credential sheet.
- Clipboard privacy guard: pasteboard content marked `ConcealedType` or
  `TransientType` is never captured (also protects password-manager copies).

Deferred to Phase 5B:

- HTTP listener, Bonjour advertisement, TLS, rate limiting, and LAN client
  registration.
- Any network-facing pairing request. The current pairing sheet stands in for
  the future client submission.

### Data model (schema version 4)

`devices`:

| Column | Notes |
|---|---|
| `id` | UUID string, primary key |
| `name` | host-visible device name |
| `platform` | `macOS`, `iOS`, `harmonyOS`, `android`, `web` |
| `status` | `active` or `revoked` |
| `capabilities` | comma-separated capability raw values; default `status` |
| `note` | optional host note |
| `created_at` | pairing time (REAL) |
| `last_seen_at` | updated on every successful authentication |
| `revoked_at` | set when access is revoked |

`device_credentials`:

| Column | Notes |
|---|---|
| `id` | UUID string, primary key |
| `device_id` | foreign key, `ON DELETE CASCADE` |
| `token_hash` | unique SHA-256 of the bearer token |
| `created_at` | issuance time |
| `last_used_at` | updated on successful authentication |
| `revoked_at` | set on rotation or device revocation |

`device_pairing_codes`:

| Column | Notes |
|---|---|
| `id` | UUID string, primary key |
| `code_hash` | unique SHA-256 of the canonical code |
| `created_at` | generation time |
| `expires_at` | creation + 5 minutes |
| `consumed_at` | set atomically when pairing succeeds |

Indexes cover device status/last-seen, credential lookup by device, and code
expiry. Expired codes are pruned on load; consumed codes are kept for a day so
a repeated attempt reports "already used" instead of "not valid".

### Pairing flow

1. The host opens **Pair Device**. Generating a code invalidates any previous
   unused code in the same transaction, so exactly one code is active even if
   two generate requests race.
2. The code is eight characters from a 31-symbol alphabet (`A–Z` without
   `I/L/O`, plus `2–9`), displayed as `ABCD-EFGH`. It is stored as a SHA-256
   hash, never as plaintext.
3. The host enters the device name and platform. The service canonicalizes the
   code (uppercase, letters and digits only), looks up its hash, rejects used
   or expired codes, and consumes it with a conditional update
   (`consumed_at IS NULL`). The conditional update is what makes a code
   single-use even if two requests race.
4. A `Device` row is created with `.status` only. A 256-bit token
   (`nxr_` + base64url of 32 random bytes) is generated; its hash is stored.
5. The plaintext token is displayed exactly once. Copying it writes the
   concealed pasteboard marker as well; the clipboard monitor skips both
   concealed and transient content.

Re-pairing a revoked device creates a new device record. There is no
"un-revoke" action, by design.

### Credentials and authentication

- Tokens are high-entropy random values, so an unsalted SHA-256 is sufficient;
  this is intentionally **not** password hashing. The token itself is never
  written to SQLite or the log.
- Pairing codes are lower entropy (about 39.6 bits), so they are protected by
  a short TTL, one active code, single use, and a future per-IP rate limit in
  Phase 5B.
- `DeviceAuthService.authenticate(token:)` hashes the presented token, looks up
  the credential, rejects revoked credentials and revoked devices, then updates
  `last_used_at` and `last_seen_at` in one transaction.
- `authenticate(token:requiring:)` adds a capability check. The result type is
  detailed for host logs and tests (`invalidCredential`, `revoked`,
  `insufficientPermission`, `unavailable`); the LAN layer must map every
  failure to a generic `401`/`403` without leaking which check failed.
- Paired device credentials do not expire. Explicit revocation is the control;
  short-lived PWA sessions belong to Phase 7.
- Revocation updates the device row and revokes every credential in one
  transaction. Rotation revokes the previous credential and inserts a new one
  in one transaction. A database failure rolls the whole operation back.

### Permissions

`DeviceCapability` values:

| Capability | Meaning | Default |
|---|---|---|
| `status` | read availability/version | granted; mandatory |
| `notesRead` | read cached notes | no |
| `notesWrite` | create/edit notes | no |
| `filesRead` | browse/download the shared folder and file index | no |
| `filesWrite` | upload files into the shared folder | no |
| `filesManage` | rename and delete items in the shared folder | no |
| `clipboard` | clipboard exchange, reserved for Phase 8 | no |
| `stock` | read-only stock watchlists, quotes, and charts | no |

The host toggles capabilities per device. `status` cannot be removed. Sensitive
capabilities carry explanatory copy in the UI. Every LAN handler checks its
required capability on each protected request; `DeviceAuthService` also rejects
revoked devices and invalid credentials.

### UI

- Devices screen: active/revoked counts, a card per device, last-seen and access
  summary, an **Access** disclosure with per-capability switches, rename,
  rotate credential, revoke, and remove (revoked devices only).
- Pairing sheet: device name, platform, one-time code with a live countdown,
  and a **Pair Device** action.
- Credential sheet: the plaintext token, selectable text, a **Copy Credential**
  action, and a warning that it cannot be shown again.
- Errors surface in an alert; permission changes and revocations reload the
  list from SQLite.

### Files added or changed

| Path | Role |
|---|---|
| `Nexora/Core/Database/DatabaseMigrations.swift` | schema v4 tables and indexes |
| `Nexora/Core/Database/DatabaseManager.swift` | generic transaction return value |
| `Nexora/Modules/Devices/Models/Device.swift` | device, platform, status, capability, pairing, auth result types |
| `Nexora/Modules/Devices/Services/DeviceSecrets.swift` | code/token generation and SHA-256 hashing |
| `Nexora/Modules/Devices/Services/DevicesService.swift` | host-side pairing and management workflow |
| `Nexora/Modules/Devices/Services/DeviceAuthService.swift` | token verification and capability checks |
| `Nexora/Modules/Devices/Repositories/DevicesRepository.swift` | device, credential, and pairing-code persistence |
| `Nexora/Modules/Devices/Views/DevicesView.swift` | Devices screen, pairing sheet, credential sheet |
| `Nexora/Modules/Devices/DevicesModule.swift` | module wiring and `AppEnvironment` accessors |
| `Nexora/UI/Navigation/AppSection.swift` | Devices is no longer a planned section |
| `Nexora/UI/Layout/RootView.swift` | routes `.devices` to `DevicesView` |
| `Nexora/Modules/Clipboard/Services/ClipboardCaptureService.swift` | concealed/transient pasteboard guard |
| `NexoraTests/Modules/DeviceSecretTests.swift` | generation and canonicalization |
| `NexoraTests/Modules/DevicesRepositoryTests.swift` | persistence, cascade, code consumption, pruning |
| `NexoraTests/Modules/DevicesServiceTests.swift` | pairing, permissions, rotation, revoke, remove |
| `NexoraTests/Modules/DevicesLifecycleTests.swift` | relaunch persistence of pairing, capabilities, rotation, revocation, removal |
| `NexoraTests/Modules/DeviceAuthServiceTests.swift` | authentication, revocation, capabilities |
| `NexoraTests/Core/DatabaseManagerTests.swift` | v3 → v4 upgrade test |
| `NexoraTests/Modules/ClipboardCaptureServiceTests.swift` | concealed/transient capture tests |
| `Documentation/ADR/ADR-005-Device-Pairing-And-Credentials.md` | security decisions and alternatives |

### Verification performed

- `xcodebuild build` (Xcode 27.2, Debug, macOS destination): **BUILD
  SUCCEEDED** with no compiler warnings.
- `xcodebuild test`: **TEST SUCCEEDED** — **134** tests, **0 failures**. The 36
  new tests cover secret generation and canonicalization, repository round
  trips, code single-use and pruning, device creation and least privilege,
  invalid/expired/used codes, capability changes, revocation, rotation,
  removal, credential authentication, last-seen updates, revoked tokens and
  devices, capability denial, multi-device independence, concealed clipboard
  content, and relaunch persistence.
- `DevicesLifecycleTests` closes and reopens the same SQLite file between
  sessions. It proves that pairing and capability changes survive a relaunch,
  that only the credential hash is stored, that a rotated token invalidates the
  old one across restarts, and that revocation and removal remain effective
  after relaunch.
- Database schema version advanced from 3 to 4; the migration applies cleanly
  to both a fresh database and an existing v3 database (the migration runner
  and tests exercise the same code path).
- `DatabaseManager.transaction` was generalized to return a value so a
  conditional pairing-code consumption and its `changes()` check stay inside
  one transaction.
- The Devices UI was **not** clicked through manually in this environment;
  screen capture and Accessibility automation are unavailable. Its behavior is
  covered at the service and repository layers, including a simulated relaunch
  in `DevicesLifecycleTests`. The app was launched once to confirm it starts and
  creates schema v4 in its sandbox container.

## 21.11 Phase 5 Known Limitations

- There is no HTTP server, no Bonjour advertisement, and no TLS yet. A client
  cannot submit a pairing request remotely; all pairing happens on the host.
  This is the main Phase 5B task.
- Pairing attempts are not rate-limited at the network layer because there is
  no network layer. Phase 5B must add per-IP throttling; the pairing code's
  TTL and single-use rule alone are not enough for an exposed LAN service.
- Pairing codes are stored as unsalted SHA-256 hashes. Because they are
  low-entropy, a leaked database plus a code that is still within its five
  minute window could be brute-forced offline. The window, single active code,
  and single use keep the practical risk low; a keyed hash or Keychain-held
  pepper is a possible hardening step.
- A credential is shown only once. Losing it requires rotation; there is no
  recovery path. That is intentional, but the UI has no "download credential"
  or QR flow yet.
- Paired-device credentials never expire. Revocation is manual.
- Capability checks are ready but no endpoint consumes them yet.
- There are no UI automation tests. The Devices screen still needs a manual
  click-through, although the host workflow is covered across a simulated
  relaunch.
- The clipboard capability is visible in the UI but reserved for Phase 8; it
  grants nothing today.
- Device names are not unique. Two devices with the same name are distinguished
  only by UUID and pairing time.
- The device list has no audit log of permission changes or authentication
  attempts; only `last_seen_at` and `last_used_at` are retained.

## 21.12 Phase 5B — LAN Server

### Delivered scope

- Swift-only HTTP/1.1 + TLS server over `NWListener` (`LANHTTPServer`,
  `HTTPCodec`, `LANRouter`, `LANServerService`) with zero external
  dependencies.
- Pure-Swift ASN.1 DER X.509 v3 P-256 certificate generator
  (`X509CertificateGenerator`) and macOS Keychain persistence
  (`TLSIdentityManager`, `KeychainTLSIdentityStore`).
- LAN-only / loopback-only peer IP guard (`LANAddressUtilities`) enforced
  before parsing HTTP bytes, plus `getifaddrs` IPv4 enumeration for explicit
  `https://<ip>:<port>` fallback.
- Bonjour advertisement (`_nexora._tcp`) backed by `Config/Info.plist`
  (`NSBonjourServices`, `NSLocalNetworkUsageDescription`) and
  `Config/Nexora.entitlements` (`network.server`, `network.client`).
- `PairingRateLimiter` (5 failures / 5 min → 15 min `429` lockout with
  `Retry-After`) protecting `POST /api/v1/devices/pair`.
- Authenticated read routes using `DeviceAuthService`:
  `GET /api/v1/status` (`.status`), `GET /api/v1/notes`,
  `GET /api/v1/notes/folders`, `GET /api/v1/notes/{id}` (`.notesRead`),
  `GET /api/v1/files` (`.filesRead`), and the read-only Share routes
  `GET /api/v1/share` / `GET /api/v1/share/download` (`.filesRead`).
- Minimal zero-data static PWA shell (`/`, `/index.html`, `/styles.css`,
  `/app.js`, `/manifest.webmanifest`, `/sw.js`).
- **Settings -> LAN Server** controls and **Devices** LAN server banner.
- Bounded in-memory audit log (`LANAuditEvent`, max 100 entries; never stores
  tokens or pairing codes).

### Known limitations (Phase 5B)

- Self-signed TLS certificate requires either certificate pinning or manual
  trust onboarding on client browsers (documented in
  `Documentation/ADR/ADR-006-LAN-Server-And-TLS.md`).
- Ad-hoc Debug signing changes the binary signature hash on rebuilds, so macOS
  firewall / Local Network prompts may repeat during development.
- Only read-only Notes/Files and pairing are exposed; interactive PWA workflows
  (`notesWrite`) belong to Phase 7 and cross-device clipboard belongs to Phase 8.
- Physical cross-device testing (MacBook Pro, iPhone 13, Huawei MatePad Mini on
  HarmonyOS 4.3.0) was not run in this environment and must be verified on real
  hardware.

## 21.13 Phase 7A/7B/7C/7D/7E/7G — Nexora Share (read, upload, manage, rules, streaming, playback)

### Decisions taken for the efficient path

- **Backend stays on `NWListener` + TLS + device auth.** Hummingbird and other
  third-party servers are rejected: they add a dependency and a rewrite without
  changing the delivered behaviour. The blueprint's no-third-party rule holds.
- **No folder-structure move.** `Web/nexora-web/` and an Angular app are
  deferred until the REST surface is stable; the built-in PWA shell remains the
  client so Huawei and iPhone browsers work today with zero build tooling.
- **Share has an optional dedicated root and falls back to Files.** The folder
  is chosen in **Settings -> Shared Folder (LAN)** with its own security-scoped
  bookmark, so it can be any directory on the Mac (including a Mac mini volume).
  **Use Files Folder** removes the override; until then the Files root keeps the
  feature working without a second prompt.
- **Source filtering keeps the server local.** Only physical Ethernet/Wi-Fi/
  hotspot interfaces are advertised; VPN tunnels, Apple peer-to-peer links, and
  cellular interfaces are excluded from LAN addresses and the TLS certificate.
  The peer guard still accepts only loopback and private/link-local addresses.
- **SMB stays macOS-managed.** `Integrations/SMB` will only report status and
  link to macOS File Sharing. The browser Share route is the Huawei path, since
  HarmonyOS has no dependable native SMB client.
- **Auth is not downgraded.** Read routes require a paired device credential
  with `.filesRead`; the LAN stays HTTPS-only and LAN-scoped.
- **Folder rules are host-wide and relative to the shared root.** A rule can
  only restrict the matching device capability, never grant one. The most
  specific path wins and unmatched paths keep full access, so the default
  behaviour is unchanged. Rules are cleared when the root changes.

### Delivered scope

- `ShareService` (actor) with strict path validation: absolute paths, `..`,
  NUL bytes, and symlinks escaping the resolved root are rejected before any
  read.
- `GET /api/v1/share?path=` lists one directory (directories first, hidden files
  and symlinks skipped) using relative paths only, so the host path is never
  leaked.
- `GET /api/v1/share/download?path=` returns the file with `Content-Type`,
  RFC 5987 `Content-Disposition`, and `X-Content-Type-Options: nosniff`.
  The response carries an `HTTPFileBody` lease; the server writes it in 256 KB
  chunks, keeps the security scope open until the last chunk, and releases it
  exactly once on completion, failure, or disconnect. Cap: 8 GiB.
- `POST /api/v1/share/upload?path=&overwrite=` streams the request body to a
  host temporary file as it arrives, then copies it through a hidden sibling
  and moves or atomically replaces the destination. It requires `.filesWrite`,
  refuses silent overwrite (`409`), applies the same traversal/symlink checks,
  and caps uploads at 2 GiB.
- The HTTP server parses only the request head for Share uploads
  (`HTTPRequestParser.parseHead`), so `Content-Length` can exceed the 32 MB
  buffered limit without allocating the body. An idle timeout restarts on each
  received chunk, and pending temporary files are deleted on disconnect.
- `GET /api/v1/share/download` accepts a single `Range: bytes=start-end`,
  `start-`, or `-suffix` and answers `206` with `Content-Range`,
  `Content-Length` for the slice, and `Accept-Ranges: bytes`. A syntactically
  valid range past the end returns `416` with `Content-Range: bytes */<size>`;
  malformed or multi-range headers fall back to `200`. The server seeks once
  and still releases the file lease after the last byte.
- `inline=true` changes `Content-Disposition` to `inline` only for passive
  media (`video/*`, `audio/*`, JPEG/PNG/GIF/WebP/AVIF/BMP/TIFF/HEIC/HEIF).
  HTML, SVG, and unknown types remain `attachment` so uploaded content cannot
  run script on the LAN origin with the paired device cookie.
- PWA Shared rows expose **Play** for video/audio and **View** for images. The
  modal uses native `<video controls playsinline>` / `<audio controls>` /
  `<img>`, so the browser handles buffering and seeking. If the session has the
  pairing cookie the element streams the route directly; a bearer-only session
  fetches the file into a Blob first and shows a memory warning for large
  files.
- `POST /api/v1/share/rename?path=&to=` moves a file or folder atomically
  within the root, requires `.filesManage`, refuses an existing destination
  (`409`), and rejects the root or a destination inside the source.
- `DELETE /api/v1/share?path=&recursive=` deletes one item, requires
  `.filesManage`, refuses the root, and returns `409 directory_not_empty` for a
  non-empty folder unless `recursive=true`.
- PWA **Shared Folder** rows gain **Rename** and **Delete** actions, shown only
  with `.filesManage`.
- `ShareAccessPolicy` rules (path + Read/Upload/Manage flags) are decoded from
  configuration and enforced inside `ShareService` before any filesystem
  operation. Denied subtrees are filtered from listings; denied operations
  return `403 permission_denied`.
- **Settings -> Shared Folder (LAN) -> Folder rules** adds/edits/removes rules
  with an `NSOpenPanel`, relative to the shared root. Device capabilities still
  apply on top of the rules.
- PWA **Shared Folder** card: breadcrumb path, folder navigation, a per-file
  Download button (fetch + blob, so no bearer token is put in a URL), and an
  **Upload** button shown only with `.filesWrite`.
- PWA shell uses tabs (Overview / Notes / Files / Shared) so modules are not one
  long scroll; tabs are capability-gated and the connect form is hidden once a
  session is established. The shell uses a light/dark gradient theme, glass
  cards, segmented tabs, a status dot, focus rings, and responsive mobile
  spacing with system fonts and no external assets.
- **Settings -> Shared Folder (LAN)** with its own `NSOpenPanel` and
  security-scoped bookmark, plus **Use Files Folder** to clear the override and
  **Remove Shared Folder** to disable sharing immediately without revoking
  device credentials.
- Audit events for every Share request, including rejected paths.

### Local-only guarantee

- `NWParameters.prohibitedInterfaceTypes = [.cellular]` and no port forwarding
  or cloud relay exist in the app.
- Incoming peers must be loopback or private/link-local IPv4/IPv6; public
  addresses are rejected before HTTP parsing.
- Only physical LAN/Wi-Fi/hotspot interfaces are advertised, so VPN and
  cellular addresses never appear in the host URLs or TLS SANs.
- Mobile data cannot route to a `192.168.x.x` / `10.x.x.x` Mac address on the
  home LAN; the host does not listen on a public interface.

### Known limitations (Phase 7A/7B/7C/7D/7E/7G)

- Folder rules are host-wide; there is no per-device folder scope yet. Rules
  can only restrict device capabilities, not grant them. A denied parent hides
  its children even if a child has a more permissive rule, so keep the path to
  an allowed subtree readable.
- Uploads are single-file and cannot create missing subfolders.
- Deleting a folder with `recursive=true` is immediate and does not use the
  macOS Trash, so it cannot be undone from Nexora.
- The host streams both directions, but regular downloads in the PWA still
  assemble into a browser Blob. Very large files are therefore limited by the
  Huawei browser's available memory, not by the Mac. **Play/View** avoids this
  by streaming through the media element when the cookie session is active.
- There is no server-side transcoding. Playback depends on the browser's
  codecs; MP4/H.264 + AAC is the safest combination, while MKV and some HEVC
  files may not play.
- Physical Huawei MatePad Mini / iPhone 13 / MacBook Pro testing has not been
  run in this environment.

## 21.14 Phase 9A — Nexora Home (MQTT broker)

### Delivered scope

- `Integrations/MQTT/MQTTPacket.swift` — MQTT 3.1.1 wire codec with a strict
  8 KiB packet cap. Supports CONNECT/CONNACK, PUBLISH QoS 0/1, PUBACK,
  SUBSCRIBE/SUBACK, UNSUBSCRIBE/UNSUBACK, PINGREQ/PINGRESP, DISCONNECT,
  retained messages, last will, and `+` / `#` filters.
- `Integrations/MQTT/MQTTBroker.swift` — transport-independent broker state,
  per-node ACL, retained-message cap (256), subscription cap (32/client),
  duplicate-client replacement, keep-alive expiry, and LWT on abnormal close.
- `Integrations/MQTT/MQTTNetworkServer.swift` — `NWListener` transport with
  optional TLS 1.2+, LAN/loopback peer guard, 16-client cap, 32 KiB
  per-connection buffer cap, and one shared keep-alive timer.
- `Modules/Home` — node registry, SQLite repository, token-hash authenticator,
  state/command service, and Home UI.
- Schema v5 tables: `iot_nodes`, `iot_endpoints`, `iot_endpoint_state`,
  `iot_events`, `iot_commands`.
- Settings → **Home MQTT Broker**: opt-in toggle, port (default `8883`),
  status, connected/registered counts, and errors.
- Unit and integration tests: codec, broker, token authentication, repository,
  retention pruning, and a real loopback `NWListener` CONNACK round-trip.
- **External interop tooling**:
  `Scripts/mqtt-test-client/mqtt_test_client.py` (Python standard library only)
  and `Scripts/test-mqtt-client.sh`. The script compiles
  `Scripts/mqtt-test-client/MQTTTestHost.swift` with the real MQTT/TLS sources,
  starts a temporary TLS broker on an ephemeral port with a loopback-only peer
  policy, and runs 13
  end-to-end checks: token auth, wildcard subscribe, retained state, QoS 1
  PUBACK, PING, `/set` delivery, `/ack`, late-subscriber retained replay,
  last will, retained offline availability, ACL subscribe/publish rejection,
  and bad-token rejection. Result: 13/13 passed.
  See `Documentation/MQTT-Test-Client.md`.

### Deliberate non-goals

- No UART/serial/ESP-NOW handling in Nexora. Firmware keeps those.
- No QoS 2, persistent sessions, MQTT 5, WebSocket transport, Mosquitto bridge,
  Home Assistant bridge, topic mapping, automation rules, or telemetry history UI.
- No cloud relay and no public listener.

### Phase 9B additions

- Rooms/zones (`iot_rooms`, `iot_nodes.room_id`), scenes
  (`iot_scenes`, `iot_scene_actions`), and weekday schedules
  (`iot_schedules`) in schema v6.
- One shared 20-second scheduler evaluates due schedules and guards against
  duplicate runs with `last_run_at`.
- LAN routes `GET /api/v1/home`, `POST /api/v1/home/command`, and
  `POST /api/v1/home/scene` with `homeRead` / `homeControl` capabilities.
- PWA Home tab for state, toggles, numeric steppers, and scene runs.
- Tests increased to **246 Swift tests, 0 failures**.

### Known limitations (Phase 9A)

- Real ESP32/STM32/Jetson hardware and long-run memory measurements were not
  performed in this environment.
- MQTT clients must trust the host's self-signed TLS certificate (pin the
  fingerprint or trust it manually).
- Mains wiring safety remains a hardware responsibility (certified relay/SSR,
  opto-isolation, fuse, earth, enclosure, physical switch, fail-safe off).

## 21.15 Next Step

Phase 5B, Phase 6 (AI), Phase 7A/7B/7C/7D/7E/7G (Share browse/download/
upload/rename/delete/folder rules/streaming/media playback), Phase 9A
(Home MQTT broker), and Phase 9B (rooms, scenes, schedules, PWA Home) are
complete. The Phase 9A broker also passes the external Python interoperability
scenario (13/13). Recommended next steps:

1. **Physical LAN smoke test** on the Mac mini host + Huawei MatePad Mini /
   MacBook Pro (firewall allow, explicit `https://<ip>:<port>`, TLS trust,
   pairing, and `401`/`403` behaviour), including upload, rename, delete, a
   folder rule that blocks one subtree, a file larger than the old 64 MB
   download / 32 MB upload caps, and video seeking through **Play**.
2. **MQTT hardware smoke test**: connect one ESP32 node, verify TLS trust,
   retained availability, `light/state`, `light/set`, `ack`, LWT, token
   rotation, and memory after 24 hours with ≤10 nodes.
3. **Phase 7F — SMB status/guidance** (macOS File Sharing detection only).
4. **Phase 8 — Browser Clip** (read-only, opt-in) after the Phase 8 security
   review.
5. **Angular client** once the REST surface is considered stable.
