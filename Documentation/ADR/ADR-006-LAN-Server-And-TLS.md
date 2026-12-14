# ADR-006 — Phase 5B LAN Server, TLS Identity, and Client Onboarding

## Status

Accepted — Phase 5B (HTTPS LAN Server, Bonjour advertisement, rate-limited LAN pairing, and read-only Notes/Files endpoints).

## Context

Phase 5 established device records, one-time pairing codes, SHA-256 hashed 256-bit bearer tokens (`nxr_...`), and `DeviceAuthService`, without opening any network socket. Phase 5B exposes authenticated Nexora capabilities over the local network while respecting the architecture rules:

- Swift-only implementation with zero third-party dependencies (`Network.framework` `NWListener`, no Vapor or SwiftNIO).
- LAN-only binding by default; no public internet exposure or router port forwarding (§9.4, §10.4).
- All protected endpoints authenticate through `DeviceAuthService` and enforce per-device capabilities (§8.5, §21.10).
- Every authentication failure maps to a generic `401 Unauthorized` response; missing capability after valid authentication maps to `403 Forbidden` (§13 Phase 5B).
- Pairing codes are protected by per-IP rate limiting and lockout in addition to their 5-minute TTL and single-use constraint.
- TLS is required for LAN traffic, with documented client trust onboarding and certificate pinning (§9.4).

## Decision

1. **HTTP/1.1 Server over `NWListener`**:
   - Implemented directly in Swift (`LANHTTPServer`, `HTTPCodec`) using `Connection: close`, bounded headers (16 KB) and request bodies (64 KB), and explicit rejection of `Transfer-Encoding` to avoid request-smuggling ambiguity.
   - Peer endpoints are checked against LAN/loopback IP allowlists (`LANAddressUtilities`) before any HTTP bytes are parsed:
     - `lan` scope allows loopback (`127.0.0.0/8`, `::1`), RFC1918 IPv4 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), IPv4 link-local (`169.254.0.0/16`), IPv6 link-local (`fe80::/10`), and IPv6 ULA (`fc00::/7`), including IPv4-mapped IPv6 (`::ffff:...`).
     - `loopbackOnly` scope allows only `127.0.0.0/8`, `::1`, and `::ffff:127.0.0.1`.
   - The server is opt-in (`isLANServerEnabled` defaults to `false`) and configurable in Settings (port `1024...65535`, default `8443`, listening scope, and Bonjour toggle).

2. **Discovery (Bonjour + Explicit `IP:port` Fallback)**:
   - Advertises `_nexora._tcp` via `NWListener.Service` when `bindScope == .lan` and Bonjour is enabled, backed by `NSBonjourServices` and `NSLocalNetworkUsageDescription` in `Config/Info.plist`.
   - Active LAN IPv4 addresses are enumerated via `getifaddrs` and displayed in **Settings** and **Devices** as explicit `https://<ip>:<port>` URLs because Android and HarmonyOS browsers frequently fail `.local` mDNS resolution.

3. **Pure-Swift TLS Identity in Keychain**:
   - `X509CertificateGenerator` encodes a self-signed ECDSA P-256 X.509 v3 certificate in ASN.1 DER (800-day validity, `basicConstraints: CA=false`, `keyUsage: digitalSignature`, `extKeyUsage: serverAuth`, and SANs for `localhost`, `<host>.local`, `127.0.0.1`, `::1`, and active LAN IPv4 addresses).
   - `KeychainTLSIdentityStore` stores the private key and DER certificate in macOS Keychain (`kSecClassGenericPassword`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) so the certificate fingerprint stays stable across launches without writing key material to SQLite or `UserDefaults`.
   - `SecIdentityCreate` binds the `SecCertificate` and `SecKey` for `NWProtocolTLS.Options` (minimum TLS 1.2).

4. **Per-IP Rate Limiting and Auth Mapping**:
   - `POST /api/v1/devices/pair` delegates to `DevicesService.pairFromLAN` (sharing the exact same atomic pairing-code consumption and `nxr_` credential generation as host pairing) and is guarded by `PairingRateLimiter` (5 failures within 5 minutes triggers a 15-minute lockout returning `429 Too Many Requests` + `Retry-After`).
   - Invalid, expired, and already-used pairing codes all return the same generic `401` (`invalid_pairing_request`) over the network.
   - Protected routes (`/api/v1/status`, `/api/v1/notes`, `/api/v1/notes/folders`, `/api/v1/notes/{id}`, `/api/v1/files`) call `DeviceAuthService.authenticate(token:requiring:)` and return generic `401` (`unauthorized`) for all auth failures and `403` (`forbidden`) for insufficient capability.

5. **Minimal Static PWA Shell**:
   - `GET /` (and `/index.html`, `/styles.css`, `/app.js`, `/manifest.webmanifest`, `/sw.js`) serves a zero-data static shell for Phase 5B testing; the full interactive PWA remains Phase 7.

## Client Trust Onboarding & Certificate Pinning

Because Nexora generates a local self-signed certificate rather than relying on a public CA:

- **Native Swift / macOS / Future Apple Clients (Pinning)**:
  - Pin the host certificate's SHA-256 fingerprint displayed in **Settings -> LAN Server** (and returned in `POST /api/v1/devices/pair` as `certificateFingerprint`).
  - Compare `SecCertificateCopyData(leaf)` SHA-256 in `URLSessionDelegate` (`urlSession(_:didReceive:completionHandler:)`) against the pinned fingerprint instead of trusting arbitrary self-signed certificates.
- **macOS Browser (Safari / Chrome)**:
  - Copy the PEM certificate from **Settings -> LAN Server -> Copy Certificate (PEM)**, save as `nexora-host.cer` / `.pem`, import into **Keychain Access**, and set **When using this certificate** to **Always Trust** for SSL.
- **iPhone (iOS)**:
  - Transfer the `.cer` / `.pem` file via AirDrop or Files, install the configuration profile in **Settings -> General -> VPN & Device Management**, then enable full trust in **Settings -> General -> About -> Certificate Trust Settings**.
- **Huawei MatePad Mini (HarmonyOS 4.3.0) & Android**:
  - Open the explicit `https://<lan-ip>:<port>` URL shown in Nexora (do not rely on `.local` mDNS).
  - For initial validation, browsers allow proceeding past the local certificate warning after verifying the SHA-256 fingerprint matches **Settings -> LAN Server**.
  - For persistent PWA installation without warnings, install the exported certificate as a **CA / VPN & Apps** user certificate (requires leaf/CA trust behavior supported by the target OS) or plan a local root CA flow in Phase 7 if HarmonyOS/Android WebView requires a separate CA cert.

## macOS Firewall Prompt Behavior

When **Enable HTTPS LAN Server** is turned on with `Local network (LAN)` scope, macOS Application Firewall (if enabled in **System Settings -> Network -> Firewall**) may display:

> *Do you want the application "Nexora.app" to accept incoming network connections?*

Click **Allow**. Ad-hoc Debug builds change their code signature hash on every rebuild, so macOS may re-prompt during local development until Developer ID signing is used.

## Consequences

- Devices can now pair and read status, cached Apple Notes, and indexed file metadata over HTTPS on the LAN using the exact Phase 5 credential and capability model.
- `Settings` and `Devices` expose explicit `IP:port` URLs, TLS fingerprint, PEM export, and certificate regeneration.
- Full PWA features, write endpoints (`notesWrite`), and cross-device clipboard (`clipboard`) remain gated to Phases 7 and 8.
