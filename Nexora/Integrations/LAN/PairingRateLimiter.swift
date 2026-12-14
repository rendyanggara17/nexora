import Foundation

enum RateLimitDecision: Equatable, Sendable {
    case allowed
    case lockedOut(retryAfterSeconds: Int)
}

/// Per-IP rate limiter and temporary lockout for LAN pairing attempts.
///
/// Pairing codes are short human-typable values; network throttling is
/// required alongside TTL and single-use enforcement.
actor PairingRateLimiter {
    private struct AttemptState {
        var failures: [Date] = []
        var lockedUntil: Date?
    }

    private let maxFailures: Int
    private let windowSeconds: TimeInterval
    private let lockoutSeconds: TimeInterval
    private let maxTrackedIPs: Int
    private var states: [String: AttemptState] = [:]

    init(
        maxFailures: Int = 5,
        windowSeconds: TimeInterval = 300,
        lockoutSeconds: TimeInterval = 900,
        maxTrackedIPs: Int = 1_024
    ) {
        self.maxFailures = max(1, maxFailures)
        self.windowSeconds = max(1, windowSeconds)
        self.lockoutSeconds = max(1, lockoutSeconds)
        self.maxTrackedIPs = max(16, maxTrackedIPs)
    }

    func checkAllowed(ip: String, at now: Date = Date()) -> RateLimitDecision {
        pruneIfNeeded(at: now)

        guard var state = states[ip] else {
            return .allowed
        }

        if let lockedUntil = state.lockedUntil {
            if now < lockedUntil {
                let remaining = max(1, Int(ceil(lockedUntil.timeIntervalSince(now))))
                return .lockedOut(retryAfterSeconds: remaining)
            }
            // Lockout expired; reset window.
            state.lockedUntil = nil
            state.failures.removeAll()
            states[ip] = state
        }

        return .allowed
    }

    @discardableResult
    func recordFailure(ip: String, at now: Date = Date()) -> RateLimitDecision {
        pruneIfNeeded(at: now)

        var state = states[ip] ?? AttemptState()
        if let lockedUntil = state.lockedUntil, now < lockedUntil {
            let remaining = max(1, Int(ceil(lockedUntil.timeIntervalSince(now))))
            return .lockedOut(retryAfterSeconds: remaining)
        }

        let cutoff = now.addingTimeInterval(-windowSeconds)
        state.failures.removeAll { $0 <= cutoff }
        state.failures.append(now)

        if state.failures.count >= maxFailures {
            let lockedUntil = now.addingTimeInterval(lockoutSeconds)
            state.lockedUntil = lockedUntil
            state.failures.removeAll()
            states[ip] = state
            return .lockedOut(retryAfterSeconds: max(1, Int(ceil(lockoutSeconds))))
        }

        states[ip] = state
        return .allowed
    }

    func recordSuccess(ip: String) {
        states.removeValue(forKey: ip)
    }

    private func pruneIfNeeded(at now: Date) {
        let cutoff = now.addingTimeInterval(-windowSeconds)
        states = states.filter { _, state in
            if let lockedUntil = state.lockedUntil {
                return now < lockedUntil
            }
            return state.failures.contains { $0 > cutoff }
        }

        if states.count > maxTrackedIPs {
            let overflow = states.count - maxTrackedIPs
            for key in states.keys.prefix(overflow) {
                states.removeValue(forKey: key)
            }
        }
    }
}
