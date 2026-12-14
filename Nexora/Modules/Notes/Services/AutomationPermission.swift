import ApplicationServices
import Foundation

/// Asks macOS for Automation access to another app.
///
/// A sandboxed app cannot rely on the first `NSAppleScript` send to show the
/// consent prompt. `appleeventsd` checks the sandbox first, denies the event,
/// and `NSAppleScript` reports a misleading `-600` ("application isn't
/// running"). `AEDeterminePermissionToAutomateTarget` is the supported way to
/// request consent, so the adapter calls this before its first script and macOS
/// shows its regular "… wants to control …" prompt.
enum AutomationPermission {
    enum Outcome: Sendable, Equatable {
        case granted
        case denied
        /// The system never answered; usually a prompt nobody dismissed.
        case timedOut
        /// The target app is not running, so it cannot be asked.
        case targetNotRunning
        case failed(OSStatus)
    }

    /// The call blocks until the user answers the prompt, so a stuck prompt
    /// must not leave a sync spinner running forever.
    static let timeout: TimeInterval = 60

    static func request(forBundleID bundleID: String) async -> Outcome {
        await withCheckedContinuation { continuation in
            let gate = ResumeGate(continuation)

            DispatchQueue.global(qos: .userInitiated).async {
                gate.finish(Outcome(determine(forBundleID: bundleID)))
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                gate.finish(.timedOut)
            }
        }
    }

    private static func determine(forBundleID bundleID: String) -> OSStatus {
        var target = AEAddressDesc()
        let createStatus = bundleID.withCString { pointer in
            AECreateDesc(
                DescType(typeApplicationBundleID),
                pointer,
                bundleID.utf8.count,
                &target
            )
        }
        guard createStatus == noErr else { return OSStatus(createStatus) }
        defer { AEDisposeDesc(&target) }

        return AEDeterminePermissionToAutomateTarget(
            &target,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            true
        )
    }
}

private extension AutomationPermission.Outcome {
    init(_ status: OSStatus) {
        switch status {
        case noErr:
            self = .granted
        case -1743: // errAEEventNotPermitted
            self = .denied
        case -1744: // errAEEventWouldRequireUserConsent
            self = .denied
        case -600: // procNotFound: the target app is not running
            self = .targetNotRunning
        default:
            self = .failed(status)
        }
    }
}

/// Resumes a continuation exactly once, whichever of the two racing calls
/// finishes first. The permission call itself may still be blocked in the
/// system when the timeout wins, which is why it runs on a global queue.
private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AutomationPermission.Outcome, Never>?
    private var finished = false

    init(_ continuation: CheckedContinuation<AutomationPermission.Outcome, Never>) {
        self.continuation = continuation
    }

    func finish(_ outcome: AutomationPermission.Outcome) {
        lock.lock()
        defer { lock.unlock() }

        guard !finished, let continuation else { return }
        finished = true
        self.continuation = nil
        continuation.resume(returning: outcome)
    }
}
