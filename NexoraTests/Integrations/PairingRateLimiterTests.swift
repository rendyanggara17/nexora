@testable import Nexora
import XCTest

final class PairingRateLimiterTests: XCTestCase {
    func testLocksOutAfterThresholdAndExpiresAfterLockoutWindow() async {
        let limiter = PairingRateLimiter(maxFailures: 3, windowSeconds: 60, lockoutSeconds: 120)
        let clock = MutableClock()
        let ip = "192.168.1.44"

        let initialAllowed = await limiter.checkAllowed(ip: ip, at: clock.now)
        XCTAssertEqual(initialAllowed, .allowed)

        let firstFailure = await limiter.recordFailure(ip: ip, at: clock.now)
        XCTAssertEqual(firstFailure, .allowed)
        let secondFailure = await limiter.recordFailure(ip: ip, at: clock.now)
        XCTAssertEqual(secondFailure, .allowed)
        let thirdFailure = await limiter.recordFailure(ip: ip, at: clock.now)
        XCTAssertEqual(thirdFailure, .lockedOut(retryAfterSeconds: 120))

        clock.advance(60)
        let midLockout = await limiter.checkAllowed(ip: ip, at: clock.now)
        XCTAssertEqual(midLockout, .lockedOut(retryAfterSeconds: 60))

        clock.advance(61)
        let afterLockout = await limiter.checkAllowed(ip: ip, at: clock.now)
        XCTAssertEqual(afterLockout, .allowed)
    }

    func testSuccessResetsFailureCountAndIsolatesOtherIPs() async {
        let limiter = PairingRateLimiter(maxFailures: 2, windowSeconds: 60, lockoutSeconds: 120)
        let clock = MutableClock()

        _ = await limiter.recordFailure(ip: "192.168.1.10", at: clock.now)
        await limiter.recordSuccess(ip: "192.168.1.10")

        let afterReset = await limiter.recordFailure(ip: "192.168.1.10", at: clock.now)
        XCTAssertEqual(afterReset, .allowed)
        let peerAllowed = await limiter.checkAllowed(ip: "192.168.1.11", at: clock.now)
        XCTAssertEqual(peerAllowed, .allowed)
    }
}
