import Foundation
import Observation

/// Owns the Devices workflow: pairing, permission changes, credential rotation,
/// and revocation.
///
/// The service only runs on the host. Client requests will call
/// `DeviceAuthService` from the LAN layer in Phase 5B; the two share the same
/// repository and credential format.
@MainActor
@Observable
final class DevicesService {
    private(set) var devices: [Device] = []
    private(set) var activePairingCode: PairingCode?
    private(set) var issuedCredential: IssuedDeviceCredential?
    private(set) var isWorking = false
    private(set) var lastErrorMessage: String?

    private let logger: Logging
    private let repository: DevicesRepository
    private let secrets: any DeviceSecretGenerating
    private let now: @Sendable () -> Date
    private var didStart = false

    init(
        logger: Logging,
        repository: DevicesRepository,
        secrets: any DeviceSecretGenerating = SystemDeviceSecretGenerator(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.logger = logger
        self.repository = repository
        self.secrets = secrets
        self.now = now
    }

    // MARK: - Derived state

    var activeCount: Int {
        devices.filter(\.isActive).count
    }

    var revokedCount: Int {
        devices.filter { $0.status == .revoked }.count
    }

    var hasActivePairingCode: Bool {
        guard let activePairingCode else { return false }
        return !activePairingCode.isExpired(at: now())
    }

    // MARK: - Lifecycle

    func start() async {
        guard !didStart else { return }
        didStart = true
        await reload()
    }

    func shutdown() async {
        didStart = false
        activePairingCode = nil
        issuedCredential = nil
    }

    func reload() async {
        do {
            devices = try await repository.allDevices()

            if let activePairingCode, activePairingCode.isExpired(at: now()) {
                self.activePairingCode = nil
            }

            try await repository.prunePairingCodes(at: now())
        } catch {
            report("The device list could not be loaded.", error: error)
        }
    }

    func clearError() {
        lastErrorMessage = nil
    }

    func dismissIssuedCredential() {
        issuedCredential = nil
    }

    // MARK: - Pairing

    /// Generates a single active pairing code. Any older unused code is
    /// invalidated so only one code can ever complete a pairing.
    @discardableResult
    func generatePairingCode() async -> PairingCode? {
        let date = now()
        let rawCode = secrets.makePairingCode()
        let record = StoredPairingCode(
            id: UUID(),
            codeHash: DeviceSecretHasher.hash(DeviceSecretHasher.canonicalPairingCode(rawCode)),
            createdAt: date,
            expiresAt: date.addingTimeInterval(PairingCode.lifetime),
            consumedAt: nil
        )

        do {
            try await repository.prunePairingCodes(at: date)
            try await repository.replacePairingCode(record, at: date)

            let code = PairingCode(
                id: record.id,
                code: rawCode,
                createdAt: date,
                expiresAt: record.expiresAt
            )
            activePairingCode = code
            lastErrorMessage = nil
            return code
        } catch {
            report("A pairing code could not be created.", error: error)
            return nil
        }
    }

    /// Completes pairing with a one-time code.
    ///
    /// The plaintext credential is returned once in `issuedCredential`; only its
    /// hash is persisted. Calling this with a wrong, used, or expired code
    /// creates nothing and leaves the existing code untouched.
    @discardableResult
    func pair(
        using code: String,
        name: String,
        platform: DevicePlatform
    ) async -> IssuedDeviceCredential? {
        switch await performPair(using: code, name: name, platform: platform, presentOnHost: true) {
        case .success(let issued):
            return issued
        case .failure(let error):
            lastErrorMessage = error.errorDescription
            return nil
        }
    }

    /// Completes pairing initiated by a client over the Phase 5B LAN server.
    ///
    /// Reuses the exact same verification, atomic code consumption, and
    /// credential issuance path as host pairing, but returns the typed error
    /// directly without presenting the host's one-time credential sheet.
    func pairFromLAN(
        using code: String,
        name: String,
        platform: DevicePlatform
    ) async -> Result<IssuedDeviceCredential, DevicePairingError> {
        await performPair(using: code, name: name, platform: platform, presentOnHost: false)
    }

    private func performPair(
        using code: String,
        name: String,
        platform: DevicePlatform,
        presentOnHost: Bool
    ) async -> Result<IssuedDeviceCredential, DevicePairingError> {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return .failure(.emptyName)
        }

        let canonicalCode = DeviceSecretHasher.canonicalPairingCode(code)
        guard !canonicalCode.isEmpty else {
            return .failure(.invalidCode)
        }

        let date = now()

        do {
            guard let stored = try await repository.pairingCode(
                codeHash: DeviceSecretHasher.hash(canonicalCode)
            ) else {
                return .failure(.invalidCode)
            }

            if stored.consumedAt != nil {
                return .failure(.consumedCode)
            }

            if date >= stored.expiresAt {
                activePairingCode = nil
                return .failure(.expiredCode)
            }

            guard try await repository.consumePairingCode(id: stored.id, at: date) else {
                return .failure(.consumedCode)
            }

            let device = Device(
                name: trimmedName,
                platform: platform,
                createdAt: date
            )
            let token = secrets.makeCredentialToken()
            let credential = StoredDeviceCredential(
                id: UUID(),
                deviceID: device.id,
                tokenHash: DeviceSecretHasher.hash(token),
                createdAt: date,
                lastUsedAt: nil,
                revokedAt: nil
            )

            try await repository.create(device, credential: credential)

            let issued = IssuedDeviceCredential(
                deviceID: device.id,
                deviceName: device.name,
                token: token,
                issuedAt: date
            )
            if presentOnHost {
                issuedCredential = issued
            }
            activePairingCode = nil
            lastErrorMessage = nil
            await reload()
            logger.info("Paired device '\(device.name)' (\(device.platform.rawValue)).")
            return .success(issued)
        } catch {
            logger.error("The device could not be paired: \(error.localizedDescription)")
            return .failure(.unavailable)
        }
    }

    // MARK: - Management

    func rename(_ device: Device, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastErrorMessage = DevicePairingError.emptyName.errorDescription
            return
        }

        guard let current = await currentDevice(id: device.id) else { return }

        isWorking = true
        defer { isWorking = false }

        var updated = current
        updated.name = trimmed
        await save(updated, failureMessage: "The device could not be renamed.")
    }

    func setCapability(_ capability: DeviceCapability, enabled: Bool, for device: Device) async {
        guard let current = await currentDevice(id: device.id) else { return }

        guard current.isActive else {
            lastErrorMessage = DevicePairingError.deviceRevoked.errorDescription
            return
        }

        if capability == .status, !enabled {
            lastErrorMessage = DevicePairingError.emptyCapabilitySelection.errorDescription
            return
        }

        isWorking = true
        defer { isWorking = false }

        var updated = current
        if enabled {
            updated.capabilities.insert(capability)
        } else {
            updated.capabilities.remove(capability)
        }

        await save(updated, failureMessage: "The device permission could not be changed.")
    }

    /// Revokes the device and all of its credentials. The row stays visible so
    /// the host can see what was connected.
    func revoke(_ device: Device) async {
        guard let current = await currentDevice(id: device.id) else { return }
        guard current.isActive else { return }

        isWorking = true
        defer { isWorking = false }

        let date = now()
        var updated = current
        updated.status = .revoked
        updated.revokedAt = date

        do {
            try await repository.revokeDevice(updated, at: date)
            lastErrorMessage = nil
            await reload()
            logger.info("Revoked device '\(updated.name)'.")
        } catch {
            report("The device could not be revoked.", error: error)
        }
    }

    /// Issues a fresh credential and revokes the previous one. Useful if a
    /// token may have leaked without losing the device's permissions.
    @discardableResult
    func rotateCredential(for device: Device) async -> IssuedDeviceCredential? {
        guard let current = await currentDevice(id: device.id) else { return nil }
        guard current.isActive else {
            lastErrorMessage = DevicePairingError.deviceRevoked.errorDescription
            return nil
        }

        isWorking = true
        defer { isWorking = false }

        let date = now()
        let token = secrets.makeCredentialToken()
        let credential = StoredDeviceCredential(
            id: UUID(),
            deviceID: current.id,
            tokenHash: DeviceSecretHasher.hash(token),
            createdAt: date,
            lastUsedAt: nil,
            revokedAt: nil
        )

        do {
            try await repository.replaceCredential(
                deviceID: current.id,
                credential: credential,
                at: date
            )

            let issued = IssuedDeviceCredential(
                deviceID: current.id,
                deviceName: current.name,
                token: token,
                issuedAt: date
            )
            issuedCredential = issued
            lastErrorMessage = nil
            await reload()
            logger.info("Rotated the credential for '\(current.name)'.")
            return issued
        } catch {
            report("The credential could not be rotated.", error: error)
            return nil
        }
    }

    func remove(_ device: Device) async {
        guard let current = await currentDevice(id: device.id) else { return }
        guard current.status == .revoked else {
            lastErrorMessage = DevicePairingError.activeDeviceCannotBeRemoved.errorDescription
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            try await repository.delete(id: current.id)
            lastErrorMessage = nil
            await reload()
            logger.info("Removed device '\(current.name)'.")
        } catch {
            report("The device could not be removed.", error: error)
        }
    }

    // MARK: - Private

    /// Reads the latest row before mutating it so a stale UI snapshot cannot
    /// overwrite a newer name, permission set, or revocation.
    private func currentDevice(id: UUID) async -> Device? {
        do {
            guard let device = try await repository.device(id: id) else {
                lastErrorMessage = DevicePairingError.deviceNotFound.errorDescription
                return nil
            }
            return device
        } catch {
            report("The device could not be loaded.", error: error)
            return nil
        }
    }

    private func save(_ device: Device, failureMessage: String) async {
        do {
            try await repository.save(device)
            lastErrorMessage = nil
            await reload()
        } catch {
            report(failureMessage, error: error)
        }
    }

    private func report(_ message: String, error: Error) {
        lastErrorMessage = message
        logger.error("\(message) \(error.localizedDescription)")
    }
}
