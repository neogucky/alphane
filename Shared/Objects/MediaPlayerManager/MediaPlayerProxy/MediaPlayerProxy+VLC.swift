//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import Foundation
import JellyfinAPI
import SwiftUI
import SwiftVLC

@MainActor
class VLCMediaPlayerProxy: VideoMediaPlayerLayoutConfigurable,
    MediaPlayerOffsetConfigurable,
    MediaPlayerSubtitleConfigurable
{
    let isBuffering: PublishedBox<Bool> = .init(initialValue: false)
    let videoSize: PublishedBox<CGSize> = .init(initialValue: .zero)
    let droppedFrames: PublishedBox<Int> = .init(initialValue: 0)
    let corruptedFrames: PublishedBox<Int> = .init(initialValue: 0)
    let player = Player()

    private var pendingStartTime: Duration?
    private var readiness = VLCPlaybackReadiness()
    private var loadedItem: MediaPlayerItem?

    @Published
    private(set) var outputWaitRevision = 0

    private var outputCount: UInt64 {
        guard let statistics = player.statistics else { return 0 }

        if loadedItem?.baseItem.mediaType == .audio || loadedItem?.baseItem.type == .audio {
            return statistics.playedAudioBuffers
        }
        return statistics.displayedPictures
    }

    private func waitForOutput(restartingObservation: Bool = false) {
        let wasWaiting = readiness.isWaiting
        readiness.waitForOutput(after: outputCount)
        isBuffering.value = true
        if !wasWaiting || restartingObservation {
            outputWaitRevision &+= 1
        }
    }

    private func waitForSeek(to seconds: Duration, after count: UInt64) {
        readiness.waitForSeek(to: seconds, after: count)
        isBuffering.value = true
        outputWaitRevision &+= 1
    }

    private func clearOutputWait() {
        readiness.reset()
        isBuffering.value = false
    }

    private func observeNativeTime(_ time: Duration) {
        readiness.nativeTimeChanged(time, outputCount: outputCount)
    }

    private func observeOutput(for item: MediaPlayerItem) {
        guard loadedItem === item, manager?.playbackItem === item else { return }

        let count = outputCount
        if count > 0 {
            manager?.videoFramePresented(for: item)
        }
        if readiness.observeOutput(count) {
            isBuffering.value = false
        }
    }

    weak var manager: MediaPlayerManager? {
        didSet {
            for var o in observers {
                o.manager = manager
            }
        }
    }

    var observers: [any MediaPlayerObserver] = [
        NowPlayableObserver(),
    ]

    func play() {
        waitForOutput(restartingObservation: true)
        if player.state == .paused {
            player.resume()
        } else {
            do {
                try player.play()
            } catch {
                failPlayback(error)
            }
        }
    }

    func pause() {
        player.pause()
    }

    func stop() {
        pendingStartTime = nil
        loadedItem = nil
        clearOutputWait()
        player.stop()
    }

    func jumpForward(_ seconds: Duration) {
        jump(by: seconds)
    }

    func jumpBackward(_ seconds: Duration) {
        jump(by: .zero - seconds)
    }

    private func jump(by offset: Duration) {
        if player.isSeekable, manager?.item.isLiveStream != true {
            // Native relative jumps use the input clock, which can still be at
            // the old position while an earlier seek waits for data. Accumulate
            // VOD jumps from the requested position and seek there absolutely.
            let current = readiness.pendingSeekTarget ?? player.currentTime
            var target = max(.zero, current + offset)
            if let runtime = player.duration ?? manager?.item.runtime {
                target = min(target, runtime)
            }
            guard target != current else { return }

            setSeconds(target)
        } else {
            // Live/unknown timelines retain libVLC's lenient relative operation.
            // Its UI estimate cannot acknowledge an absolute target.
            let count = outputCount
            if player.jump(by: offset) {
                readiness.reset()
                readiness.waitForOutput(after: count)
                isBuffering.value = true
                outputWaitRevision &+= 1
            }
        }
    }

    func setRate(_ rate: Double) {
        do {
            try player.setPlaybackRate(PlaybackRate(Float(rate)))
        } catch {
            log(error)
        }
    }

    func setSeconds(_ seconds: Duration) {
        guard player.isSeekable else { return }

        pendingStartTime = nil

        do {
            let count = outputCount
            try player.seek(to: seconds)
            waitForSeek(to: seconds, after: count)
        } catch {
            log(error)
        }
    }

    func setAudioStream(_ stream: MediaStream) {
        guard let index = stream.index, player.audioTracks.indices.contains(index) else {
            player.selectedAudioTrack = nil
            return
        }

        let track = player.audioTracks[index]
        guard player.selectedAudioTrack != track else { return }

        player.selectedAudioTrack = track
    }

    func setSubtitleStream(_ stream: MediaStream) {
        guard let index = stream.index, player.subtitleTracks.indices.contains(index) else {
            player.selectedSubtitleTrack = nil
            return
        }

        let track = player.subtitleTracks[index]
        guard player.selectedSubtitleTrack != track else { return }

        player.selectedSubtitleTrack = track
    }

    func setAudioOffset(_ seconds: Duration) {
        do {
            try player.setAudioDelay(seconds)
        } catch {
            log(error)
        }
    }

    func setSubtitleOffset(_ seconds: Duration) {
        do {
            try player.setSubtitleDelay(seconds)
        } catch {
            log(error)
        }
    }

    func setSubtitleConfiguration(_ configuration: SubtitleConfiguration) {
        player.setSubtitleScale(.init(approximatePoints: Double(25 - configuration.size)))
    }

    @ViewBuilder
    func videoPlayerBody(layout: VideoPlayer.VideoLayout) -> some View {
        VLCPlayerView(proxy: self, videoLayout: layout)
    }

    private func log(_ error: Error) {
        manager?.logger.warning("SwiftVLC operation rejected: \(error)")
    }

    private func failPlayback(_ error: Error) {
        clearOutputWait()
        manager?.logger.error("SwiftVLC error: \(error)")
        manager?.error(ErrorMessage("VLC player error: \(error.localizedDescription)"))
    }

    /// Applies the resume position as an absolute seek once libVLC has
    /// established the media timeline. Using `:start-time` rebases some
    /// inputs and makes the player's reported time relative to that offset.
    @discardableResult
    private func applyPendingStartTimeIfPossible() -> Bool {
        guard let pendingStartTime else { return false }
        guard player.isSeekable else { return false }

        self.pendingStartTime = nil

        do {
            let count = outputCount
            try player.seek(to: pendingStartTime)
            waitForSeek(to: pendingStartTime, after: count)
            manager?.seconds = pendingStartTime
        } catch {
            log(error)
        }

        return true
    }

    private func play(_ item: MediaPlayerItem, subtitleConfiguration: SubtitleConfiguration) {
        do {
            loadedItem = item
            readiness.reset()
            readiness.waitForOutput(after: 0)
            isBuffering.value = true
            let media = try Media(url: item.url)

            let startSeconds = max(
                .zero,
                (item.baseItem.startSeconds ?? .zero) - Duration.seconds(Defaults[.VideoPlayer.resumeOffset])
            )

            pendingStartTime = !item.baseItem.isLiveStream && startSeconds > .zero ? startSeconds : nil

            if let client = manager?.userSession?.client {
                for subtitle in item.subtitleStreams.sidecarSubtitles {
                    guard let url = subtitle.url(with: client) else { continue }

                    try media.addSlave(from: url, type: .subtitle)
                }
            }

            // libVLC 4 applies font and color options when opening media.
            // Size remains adjustable during playback through SubtitleScale.
            media.addOption(":freetype-font=\(subtitleConfiguration.fontName)")
            if let color = Int(subtitleConfiguration.color.hexString.prefix(6), radix: 16) {
                media.addOption(":freetype-color=\(color)")
            }

            try player.play(media)
            outputWaitRevision &+= 1
            setSubtitleConfiguration(subtitleConfiguration)
        } catch {
            pendingStartTime = nil
            failPlayback(error)
        }
    }
}

extension VLCMediaPlayerProxy {

    struct VLCPlayerView: View {

        @ObservedObject
        var proxy: VLCMediaPlayerProxy

        @Default(.VideoPlayer.Subtitle.configuration)
        private var subtitleConfiguration

        @Environment(VideoPlayer.ViewState.self)
        private var viewState
        @EnvironmentObject
        private var manager: MediaPlayerManager

        let videoLayout: VideoPlayer.VideoLayout

        private var isScrubbing: Bool {
            viewState.isScrubbing
        }

        private var videoSurface: some View {
            VideoView(proxy.player)
                .onChange(of: videoLayout.behavior, initial: true) { _, behavior in
                    // libVLC applies sample aspect ratio and orientation before fitting.
                    proxy.player.aspectRatio = behavior == .fill ? .fill : .default
                }
                .onChange(of: proxy.player.videoSize, initial: true) { _, size in
                    proxy.videoSize.value = size ?? .zero
                }
        }

        var body: some View {
            if let playbackItem = manager.playbackItem, manager.state != .stopped {
                videoSurface
                    .task(id: ObjectIdentifier(playbackItem)) {
                        // Subscribe before starting playback; UI currentTime also
                        // publishes optimistic positions without native time events.
                        let events = proxy.player.events(filter: { event in
                            if case .timeChanged = event {
                                return true
                            }
                            return false
                        })
                        proxy.play(playbackItem, subtitleConfiguration: subtitleConfiguration)
                        for await event in events {
                            guard !Task.isCancelled, manager.playbackItem === playbackItem else { return }

                            if case let .timeChanged(time) = event {
                                proxy.observeNativeTime(time)
                            }
                        }
                    }
                    .task(id: proxy.outputWaitRevision) {
                        // Inspect output only during startup or a pending stall/seek.
                        // A .playing event or 100% input fill can precede decoding.
                        while !Task.isCancelled,
                              proxy.loadedItem === playbackItem,
                              manager.playbackItem === playbackItem,
                              manager.state != .stopped,
                              manager.state != .error,
                              !manager.hasPresentedVideoFrame || (proxy.readiness.isWaiting && manager.playbackRequestStatus == .playing)
                        {
                            proxy.observeOutput(for: playbackItem)
                            do {
                                try await Task.sleep(for: .milliseconds(100))
                            } catch {
                                return
                            }
                        }
                    }
                    .onChange(of: proxy.player.currentTime) { _, newSeconds in
                        // Ignore an initial or already superseded timestamp while
                        // the absolute resume seek is being established.
                        guard proxy.player.state == .playing || proxy.player.state == .paused,
                              !proxy.applyPendingStartTimeIfPossible(),
                              newSeconds == proxy.player.currentTime
                        else { return }

                        let position = proxy.readiness.pendingSeekTarget ?? newSeconds
                        if !isScrubbing {
                            viewState.scrubbedSeconds.value = position
                        }

                        manager.seconds = position

                        if let statistics = proxy.player.statistics {
                            proxy.droppedFrames.value = Int(clamping: statistics.lostPictures)
                            proxy.corruptedFrames.value = Int(clamping: statistics.demuxCorrupted)
                        }
                    }
                    .onChange(of: proxy.player.state) { _, state in
                        manager.logger.trace("SwiftVLC state updated: \(state)")

                        switch state {
                        case .buffering, .opening:
                            proxy.waitForOutput()

                        case .error:
                            proxy.clearOutputWait()
                            manager.error(ErrorMessage("VLC player is unable to perform playback"))

                        case .playing:
                            proxy.applyPendingStartTimeIfPossible()
                            manager.setPlaybackRequestStatus(status: .playing)
                            proxy.setRate(manager.rate)
                            playbackItem.switchTrack(type: .audio, index: playbackItem.selectedAudioStreamIndex)
                            playbackItem.switchTrack(type: .subtitle, index: playbackItem.selectedSubtitleStreamIndex)
                            manager.applyPlaybackOffsets()

                        case .paused:
                            manager.setPlaybackRequestStatus(status: .paused)

                        case .idle, .stopped, .stopping: ()
                        }
                    }
                    .onChange(of: proxy.player.bufferFill) { _, fill in
                        guard proxy.player.state == .playing else { return }

                        if fill < 0.9 {
                            proxy.waitForOutput()
                        }
                    }
                    .onChange(of: proxy.player.isSeekable) { _, isSeekable in
                        guard isSeekable else { return }

                        proxy.applyPendingStartTimeIfPossible()
                    }
                    .onChange(of: proxy.player.didReachEnd) { _, didReachEnd in
                        guard didReachEnd, manager.playbackItem?.baseItem.isLiveStream == false else { return }

                        // libVLC resets its clock on stop. Report the completed
                        // timeline before the manager decides whether to advance.
                        if let runtime = playbackItem.baseItem.runtime {
                            manager.seconds = runtime
                        }
                        proxy.clearOutputWait()
                        manager.ended()
                    }
                    .onChange(of: proxy.player.audioTracks) {
                        playbackItem.switchTrack(type: .audio, index: playbackItem.selectedAudioStreamIndex)
                    }
                    .onChange(of: proxy.player.subtitleTracks) {
                        let subtitleTracks = proxy.player.subtitleTracks.enumerated().map {
                            (playerIndex: $0.offset, id: $0.element.id)
                        }
                        playbackItem.updateSubtitleTrackMapping(subtitleTracks: subtitleTracks)
                    }
                    .onChange(of: manager.rate) {
                        proxy.setRate(manager.rate)
                    }
                    .onChange(of: subtitleConfiguration) {
                        proxy.setSubtitleConfiguration(subtitleConfiguration)
                    }
            }
        }
    }
}
