# ADR-005 — Device Pairing and Credential Storage

## Status

Accepted — Phase 5 (local pairing and authentication core). The LAN listener is
deferred to Phase 5B.

## Context

Phase 5 must provide secure device registration, per-device permissions,
credential storage, revocation, and an authentication check that later LAN
routes can rely on. The architecture requires:

- explicit pairing approval (§8.5, §10.3)
- unique per-device credentials and revocation (§10.3)
- no anonymous write access (§8.5)
- Keychain for secrets (§10.2)
- least-privilege access (§8.5)
- LAN-only, authenticated endpoints (§9.4, §10.4)

There is no LAN server yet, and the Notes LAN API cannot exist before
per-device authentication. Phase 5 therefore has to deliver a reusable auth
foundation without opening a socket.

## Decision

1. Model devices in SQLite (schema v4) with `name`, `platform`, `status`,
   `capabilities`, `created_at`, `last_seen_at`, and `revoked_at`.
2. Pair with a host-generated one-time code:
   - 8 characters from a 31-symbol unambiguous alphabet
   - 5-minute TTL
   - one active code; generating a new code invalidates the old one in the
     same transaction
   - single use, enforced by a conditional `consumed_at IS NULL` update
   - stored as SHA-256, never plaintext
3. Issue a 256-bit random bearer token (`nxr_` + base64url) exactly once. Store
   only its SHA-256 hash in `device_credentials`; never write the token to
   SQLite, logs, or the UI after the one-time sheet.
4. Start every device with the `.status` capability only. Grant `notesRead`,
   `notesWrite`, `filesRead`, and `clipboard` explicitly. `status` is mandatory.
5. Revoke a device and all of its credentials in one transaction. Rotate a
   credential by revoking the old one and inserting a new one in one
   transaction.
6. Verify tokens only through `DeviceAuthService`. It updates `last_used_at` and
   `last_seen_at` on success and returns a detailed result for host logs; the
   Phase 5B HTTP layer must translate failures into generic `401`/`403`
   responses.
7. Keep paired-device credentials non-expiring. Revocation is the control.
   Short-lived browser sessions belong to Phase 7.
8. Do not implement an HTTP listener, Bonjour, or TLS in Phase 5. Phase 5B adds
   them on top of this service.

## Alternatives considered

- **One shared API token for all clients** — rejected: no per-device revocation
  or least privilege.
- **Store plaintext or reversibly encrypted tokens in SQLite** — rejected: a
  database leak would hand out live credentials. Only hashes are persisted.
- **Use Keychain for device tokens on the host** — rejected for the host side
  because the host never needs the plaintext again. The hash-in-SQLite model
  gives the same verification property with easier backup and rotation. The
  client stores its token in its own Keychain (Phase 5B/7).
- **Long-lived pairing codes for convenience** — rejected: codes are
  deliberately short-lived, single-use, and one-at-a-time.
- **Immediate LAN API with a "pairing code" only** — rejected: pairing codes are
  not request authentication. Every protected request needs a device credential
  and a capability check.
- **Expiring device credentials** — rejected for now: it complicates clients
  without improving the local threat model. Revocation and rotation cover the
  operational need; the PWA will use sessions.
- **Third-party web framework** — rejected: the no-dependency rule and the
  need for a small, auditable surface favor Network framework in Phase 5B.

## Consequences

- Phase 5 is useful on its own (device inventory, permissions, revocation) even
  before the server exists.
- The plaintext token is shown once. There is no recovery; a lost token must be
  rotated. This is intentional and documented in the UI.
- Pairing codes are low-entropy but short-lived. Phase 5B must add per-IP rate
  limiting; the TTL and single-use rule are not sufficient for an exposed LAN
  service. A keyed hash or Keychain pepper is a future hardening option.
- Pairing currently happens on the host because no client can submit a request.
  The Phase 5B server must use the same `DevicesService`/`DeviceAuthService`
  logic rather than a parallel implementation.
- Credential copying from the UI marks the pasteboard as concealed, and the
  clipboard monitor now skips `ConcealedType`/`TransientType`. This also
  protects password-manager copies.
- Capability names are forward-looking: `clipboard` grants nothing until Phase 8,
  and `notesWrite`/`filesRead` have no endpoint until Phase 5B.
- Device names are not unique. UUID is the identity.
- There is no audit table for permission changes or failed authentication. Only
  last-seen/last-used timestamps are retained; Phase 5B should add bounded
  authentication logging without storing tokens.
