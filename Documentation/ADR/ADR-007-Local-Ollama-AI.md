# ADR-007 — Local AI Integration via Ollama

## Status

Accepted — Phase 6 (Nexora AI).

## Context

Phase 6 introduces local AI assistance across Nexora modules. `ARCHITECTURE_FLOW.md` (§8.6, §10.5, §13) mandates:

- Ollama as the local AI runtime with no external AI provider required.
- Configurable model discovery — never hardcoding a single model name.
- Optional AI: the core application must continue working normally when Ollama is unavailable.
- Privacy-first execution: no automatic background upload or processing of notes, documents, or clipboard items; explicit user action is required, and clipboard AI assistance is opt-in.
- Non-blocking inference with explicit timeouts, cancellation, and visible model attribution.

## Decision

1. **Local Ollama HTTP API (`OllamaAdapter`)**:
   - Inside macOS App Sandbox, spawning `/usr/local/bin/ollama` via `Process` is restricted by sandbox execution rules.
   - `OllamaAdapter` communicates with the local Ollama REST API (`http://127.0.0.1:11434` by default) over an ephemeral `URLSession`:
     - `GET /api/tags` (the exact API endpoint used by `ollama list`) for model discovery.
     - `GET /api/version` for runtime availability and version status.
     - `POST /api/generate` (`stream: false`) for inference with explicit timeout and `Task` cancellation.
   - `OllamaListParser` is also provided to parse `ollama list` CLI table output cleanly.
   - Endpoint validation (`LANAddressUtilities`) permits only loopback (`127.0.0.1`, `localhost`, `::1`) or private LAN hosts; public internet endpoints are rejected.
   - `Config/Info.plist` adds `NSAppTransportSecurity` with `NSAllowsLocalNetworking = true` so local HTTP requests to Ollama are not blocked by ATS.

2. **Dynamic Model Selection**:
   - Models are populated from `/api/tags` and stored in `ConfigurationManager.aiSelectedModel` without ever hardcoding a default model name in code.
   - Every response displays the exact model name and inference duration.

3. **Privacy and Explicit Consent**:
   - `AppEnvironment.start()` initializes `AIModule` without making unsolicited network calls or scanning user content.
   - Users explicitly trigger inference on custom text, a selected cached note (read-only; Apple Notes is never mutated automatically), a selected local UTF-8 file under the Files root (skipping cloud-only Drive items and files over 256 KB), or an explicitly selected clipboard item only when `isAIClipboardAssistanceEnabled` (default `false`) is turned on.
   - Inputs are bounded (`24,000` characters) to keep local inference responsive, and prompt/content strings are never written to OSLog.

## Consequences

- Nexora works cleanly offline or without Ollama installed; when Ollama is running locally, `Check Models` discovers every model returned by `ollama list` and enables local summarization, key-point extraction, action items, draft polishing, and document assistance.
- Streaming token output, local embeddings/RAG, and LAN AI routes (`/api/v1/ai`) remain deferred to Phase 7+ after ecosystem integration.
