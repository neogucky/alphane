//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

@testable import Alphane
import XCTest

final class VLCPlaybackReadinessTests: XCTestCase {
    func testSeekWaitsPastOldClockEventsAndFramesForOutputAtTheNewPosition() {
        var readiness = VLCPlaybackReadiness()
        readiness.waitForSeek(to: .seconds(30), after: 100)
        XCTAssertFalse(readiness.observeOutput(101), "Queued pictures before seek acknowledgement are insufficient")
        readiness.nativeTimeChanged(.seconds(120), outputCount: 101)
        XCTAssertFalse(readiness.observeOutput(102), "A queued timestamp from the previous position is insufficient")
        readiness.nativeTimeChanged(.seconds(30), outputCount: 102)
        XCTAssertFalse(readiness.observeOutput(102), "Reaching the clock position does not display a new frame")
        XCTAssertTrue(readiness.isWaiting)
        XCTAssertTrue(readiness.observeOutput(103))
        XCTAssertFalse(readiness.isWaiting)
    }

    func testAnUnchangedFrameNeverEndsTheWaitRegardlessOfElapsedSamples() {
        var readiness = VLCPlaybackReadiness()
        readiness.waitForOutput(after: 15)
        for _ in 0 ..< 300 {
            // .playing / full-buffer / UI-clock updates do not constitute output.
            readiness.nativeTimeChanged(.seconds(20), outputCount: 15)
            XCTAssertFalse(readiness.observeOutput(15))
            XCTAssertTrue(readiness.isWaiting)
        }
        XCTAssertTrue(readiness.observeOutput(16))
    }

    func testRepeatedBufferNotificationsDoNotMoveTheOutputBaseline() {
        var readiness = VLCPlaybackReadiness()
        readiness.waitForOutput(after: 10)
        readiness.waitForOutput(after: 11)
        XCTAssertTrue(readiness.observeOutput(11))
        XCTAssertFalse(readiness.observeOutput(12), "Normal playback must not restart loading")
    }

    func testASecondSeekCannotBeAcknowledgedByTheFirstSeeksClockOrFrames() {
        var readiness = VLCPlaybackReadiness()
        readiness.waitForSeek(to: .seconds(50), after: 10)
        readiness.nativeTimeChanged(.seconds(50), outputCount: 11)
        readiness.waitForSeek(to: .seconds(10), after: 11)
        readiness.nativeTimeChanged(.seconds(50), outputCount: 12)
        XCTAssertEqual(readiness.pendingSeekTarget, .seconds(10), "Queued native clocks must not change the next jump's origin")
        XCTAssertFalse(readiness.observeOutput(13))
        readiness.nativeTimeChanged(.seconds(10.25), outputCount: 13)
        XCTAssertNil(readiness.pendingSeekTarget)
        XCTAssertFalse(readiness.observeOutput(13))
        XCTAssertTrue(readiness.observeOutput(14))
    }

    func testOutputCounterResetAndTerminalResetCannotLeaveAPermanentWait() {
        var readiness = VLCPlaybackReadiness()
        readiness.waitForOutput(after: 100)
        XCTAssertFalse(readiness.observeOutput(0))
        XCTAssertTrue(readiness.observeOutput(1))
        readiness.waitForSeek(to: .seconds(30), after: 1)
        readiness.reset()
        XCTAssertFalse(readiness.isWaiting)
        readiness.waitForOutput(after: 0)
        XCTAssertTrue(readiness.observeOutput(1), "A replacement stream must not inherit an old seek target")
    }
}
