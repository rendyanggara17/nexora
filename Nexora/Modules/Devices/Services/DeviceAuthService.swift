import Foundation

/// Verifies device credentials for future LAN requests.
///
/// Phase 5 does not expose a server yet. This actor is the single place where a
/// bearer token becomes an `AuthenticatedDevice`, so the Phase 5B HTTP layer
/// only has to map the result to a status code.
actor DeviceAuthService {
    private let repository: DevicesRepository
    private let logger: Logging

    init(database: DatabaseManager, logger: Logging) {
        self.repository = DevicesRepository(database: database)
        self.logger = logger
    }

    init(repository: DevicesRepository, logger: Logging) {
        self.repository = repository
        self.logger = logger
    }

    /// Authenticates a bearer token and, on success, records last-use times.
    ///
    /// All failure cases must map to the same generic 401 response in the LAN
    /// layer; the detailed case exists for host logs and tests.
    func authenticate(token: String, at date: Date = Date()) async -> DeviceAuthenticationResult {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalidCredential }

        do {
            guard let credential = try await repository.credential(
                tokenHash: DeviceSecretHasher.hash(trimmed)
            ) else {
                logger.debug("Rejected an unknown device credential.")
                return .invalidCredential
            }

            guard credential.revokedAt == nil else {
                logger.notice("Rejected a revoked device credential.")
                return .revoked
            }

            guard var device = try await repository.device(id: credential.deviceID) else {
                logger.notice("Rejected a credential with no device record.")
                return .invalidCredential
            }

            guard device.isActive else {
                logger.notice("Rejected a credential for a revoked device.")
                return .revoked
            }

            try await repository.recordUse(
                credentialID: credential.id,
                deviceID: device.id,
                at: date
            )
            device.lastSeenAt = date

            return .authorized(
                AuthenticatedDevice(device: device, credentialID: credential.id)
            )
        } catch {
            logger.error("Device authentication failed: \(error.localizedDescription)")
            return .unavailable
        }
    }

    /// Authenticates and checks a specific capability.
    func authenticate(
        token: String,
        requiring capability: DeviceCapability,
        at date: Date = Date()
    ) async -> DeviceAuthenticationResult {
        let result = await authenticate(token: token, at: date)

        guard case .authorized(let authenticated) = result else {
            return result
        }

        guard authenticated.device.can(capability) else {
            return .insufficientPermission
        }

        return result
    }
}
