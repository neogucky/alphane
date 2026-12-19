//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Foundation

/// Buffer fill and the optimistic seek clock are not evidence of video output.
struct VLCPlaybackReadiness {
    private(set) var isWaiting = false
    private var outputBaseline: UInt64 = 0
    private var seekTarget: Duration?

    var pendingSeekTarget: Duration? {
        seekTarget
    }

    mutating func waitForOutput(after count: UInt64) {
        guard !isWaiting else { return }

        isWaiting = true
        outputBaseline = count
    }

    mutating func waitForSeek(to target: Duration, after count: UInt64) {
        isWaiting = true
        seekTarget = target
        outputBaseline = count
    }

    /// Only libVLC's native event stream may acknowledge the seek position.
    /// Ignore queued clock events from the old position. Allow normal clock drift
    /// around the precise seek target; this is not a timeout for hiding loading.
    mutating func nativeTimeChanged(_ time: Duration, outputCount: UInt64) {
        guard let seekTarget, abs((time - seekTarget).seconds) <= 2 else { return }

        self.seekTarget = nil
        // Exclude frames still draining from before the seek acknowledgement.
        outputBaseline = outputCount
    }

    @discardableResult
    mutating func observeOutput(_ count: UInt64) -> Bool {
        guard isWaiting, seekTarget == nil else { return false }

        if count < outputBaseline {
            outputBaseline = count
            return false
        }
        guard count > outputBaseline else { return false }

        isWaiting = false
        return true
    }

    mutating func reset() {
        self = .init()
    }
}
