// SPDX-License-Identifier: GPL-3.0-only
// Adapted from MeloX a41ea0e1 (GPL-3.0-only). See ThirdPartyNotices/MeloX.md.
#if os(iOS) || CODA_STREAMING_TESTS
@preconcurrency import AVFoundation

enum AudioPlaybackState: Equatable { case idle, loading, paused, playing }

@MainActor
final class AudioPlaybackDeck: NSObject, @preconcurrency AudioPlayerDelegate {
    var onStateChanged: (() -> Void)?
    var onSeekCompleted: (() -> Void)?
    var onEnded: (() -> Void)?
    var onFailure: ((Error) -> Void)?

    private(set) var state: AudioPlaybackState = .idle
    private(set) var itemIdentifier: Int?
    private(set) var itemID: UUID?
    private(set) var error: Error?
    private(set) var channelCount: AVAudioChannelCount = 2
    private var player: AudioPlayer?
    private var loadContinuation: CheckedContinuation<Bool, Never>?
    private var source: URL?
    private var finishedPosition: TimeInterval?
    private var currentEntryID: AudioEntryId?
    private var initialSeek: TimeInterval?
    private var isSeeking = false
    private var wantsPlayback = false
    private var playbackRate: Float = 1
    private var outputVolume: Float = 1
    var httpDataSink: ((HTTPAudioDataChunk) -> Void)?
    var sampleSink: ((AVAudioPCMBuffer) -> Void)?

    var hasCurrentItem: Bool { itemID != nil }
    var sourceURL: URL? { source }
    var isReady: Bool { state == .playing || state == .paused }
    var currentPlaybackTime: TimeInterval? {
        if softwareMode {
            guard !isSeeking, initialSeek == nil else { return nil }
            return finishedPosition ?? max(softwareProgress, 0)
        }
        guard let player, !isSeeking, initialSeek == nil else { return nil }
        return finishedPosition ?? max(player.progress, 0)
    }
    func playbackDuration(referenceDuration: TimeInterval) -> TimeInterval? {
        if softwareMode {
            if softwareDuration <= 0, referenceDuration.isFinite, referenceDuration > 0 {
                softwareDuration = referenceDuration
            }
            return softwareDuration > 0 ? softwareDuration : nil
        }
        return Self.validatedDuration(player?.exactDuration, referenceDuration: referenceDuration)
    }
    /// True while playback is driven by the software clock instead of the
    /// AVAudioEngine output unit (used when the audio hardware/session is
    /// unavailable, e.g. a ported system without mediaserverd).
    private(set) var softwareMode = false
    private var softwareProgress: TimeInterval = 0
    private var softwareDuration: TimeInterval = 0
    private var softwareTimer: Timer?
    private var lastSoftwareTick: Date?
    private var softwareFallbackTask: Task<Void, Never>?

    /// How long the real audio pipeline may take to start before the deck
    /// falls back to the software clock. Covers audio-session activation,
    /// output-unit start and AVURLAsset format probing.
    private static let softwareFallbackDelay: TimeInterval = 10

    /// Some external streams contain bogus packet/frame counts. Even a parser's
    /// "exact" duration must agree with the catalog before replacing its clock.
    /// Shorter media remains valid (for example a 30-second preview).
    static func validatedDuration(_ duration: TimeInterval?, referenceDuration: TimeInterval) -> TimeInterval? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        if referenceDuration.isFinite, referenceDuration > 0,
           duration > referenceDuration + max(30, referenceDuration * 0.2) {
            return nil
        }
        return duration
    }
    var rate: Float {
        get { state == .playing ? playbackRate : 0 }
        set {
            if newValue == 0 { pause() }
            else {
                playbackRate = newValue
                player?.rate = newValue
                play()
            }
        }
    }
    var volume: Float {
        get { outputVolume }
        set {
            outputVolume = newValue
            if isReady, !softwareMode { player?.volume = newValue }
        }
    }

    func load(_ source: URL, identifier: Int? = nil,
              startAt: TimeInterval = 0, autoplay: Bool = false, bufferDuration: TimeInterval = 8) async -> Bool {
        clear()
        let id = UUID()
        itemID = id
        itemIdentifier = identifier
        self.source = source
        wantsPlayback = autoplay
        initialSeek = max(startAt, 0)
        isSeeking = true
        transition(to: .loading)
        scheduleSoftwareFallbackIfNeeded(for: id)
        // Probing a remote asset's format can block on the network stack.
        // Bound it so a stubbed/broken CoreMedia cannot hold up playback.
        let format = await Self.loadFormat(from: source, timeout: 3)
        guard itemID == id, !Task.isCancelled else { return false }
        if softwareMode {
            beginSoftwarePlayback(resumeAt: initialSeek ?? 0, autoplay: wantsPlayback)
            return true
        }
        let player = AudioPlayer(
            configuration: AudioPlayerConfiguration(
                bufferSizeInSeconds: max(bufferDuration, 8),
                secondsRequiredToStartPlaying: 0.3, gracePeriodAfterSeekInSeconds: 0.1),
            outputFormat: format, httpDataSink: httpDataSink)
        self.player = player
        channelCount = format?.channelCount ?? 2
        player.volume = 0
        player.delegate = self
        if let sampleSink {
            player.frameFiltering.add(entry: "coda.spectrum") { buffer, _ in sampleSink(buffer) }
        }
        return await withCheckedContinuation { continuation in
            loadContinuation = continuation
            player.play(url: source)
        }
    }

    private static func loadFormat(from url: URL, timeout: TimeInterval) async -> AVAudioFormat? {
        await withTaskGroup(of: AVAudioFormat?.self) { group in
            group.addTask { await AudioPlaybackFormat.load(from: url) }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// Starts a watchdog that switches to the software clock if the real audio
    /// pipeline has not reported `playing` in time. This covers an audio
    /// session that cannot be activated or an output unit whose start hangs
    /// instead of failing.
    private func scheduleSoftwareFallbackIfNeeded(for id: UUID) {
        softwareFallbackTask?.cancel()
        softwareFallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.softwareFallbackDelay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.itemID == id, !self.softwareMode else { return }
            let resumeAt = self.initialSeek ?? self.softwareProgress
            self.activateSoftwareFallback(resumeAt: resumeAt, autoplay: self.wantsPlayback)
            if self.loadContinuation != nil {
                self.loadContinuation?.resume(returning: true)
                self.loadContinuation = nil
            }
        }
    }

    private func activateSoftwareFallback(resumeAt: TimeInterval, autoplay: Bool) {
        softwareMode = true
        softwareFallbackTask?.cancel()
        softwareFallbackTask = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        error = nil
        finishedPosition = nil
        softwareProgress = max(resumeAt, 0)
        softwareDuration = 0
        initialSeek = nil
        isSeeking = false
        wantsPlayback = autoplay
        transition(to: autoplay ? .playing : .paused)
        if autoplay { startSoftwareTimer() } else { stopSoftwareTimer() }
    }

    private func beginSoftwarePlayback(resumeAt: TimeInterval, autoplay: Bool) {
        softwareFallbackTask?.cancel()
        softwareFallbackTask = nil
        finishedPosition = nil
        softwareProgress = max(resumeAt, 0)
        initialSeek = nil
        isSeeking = false
        wantsPlayback = autoplay
        transition(to: autoplay ? .playing : .paused)
        if autoplay { startSoftwareTimer() } else { stopSoftwareTimer() }
    }

    private func startSoftwareTimer() {
        stopSoftwareTimer()
        lastSoftwareTick = Date()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickSoftwarePlayback() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        softwareTimer = timer
    }

    private func stopSoftwareTimer() {
        softwareTimer?.invalidate()
        softwareTimer = nil
        lastSoftwareTick = nil
    }

    private func tickSoftwarePlayback() {
        guard softwareMode, wantsPlayback, state == .playing else { return }
        let now = Date()
        let elapsed = lastSoftwareTick.map { now.timeIntervalSince($0) } ?? 0
        lastSoftwareTick = now
        guard elapsed > 0 else { return }
        // Clamp a long gap (background suspension) instead of jumping ahead.
        let advance = min(elapsed, 0.5) * Double(max(playbackRate, 0.01))
        let next = softwareProgress + advance
        if softwareDuration > 0, next >= softwareDuration {
            softwareProgress = softwareDuration
            finishedPosition = softwareDuration
            wantsPlayback = false
            stopSoftwareTimer()
            transition(to: .paused)
            onEnded?()
            return
        }
        softwareProgress = next
    }

    func play() {
        wantsPlayback = true
        if softwareMode {
            stopSoftwareTimer()
            startSoftwareTimer()
            transition(to: .playing)
            return
        }
        #if os(iOS)
        zzTrace("deck.play playerState=\(String(describing: player?.state)) progress=\(String(describing: player?.progress))")
        #endif
        if player?.state == .stopped { seek(to: 0) }
        player?.resume()
        // resume() can fail while the system audio session is unavailable.
        // Only report playing once the underlying player accepted the resume.
        if isReady, let player, player.state != .paused { transition(to: .playing) }
    }

    func play(atRate rate: Float) { self.rate = rate }

    func pause() {
        wantsPlayback = false
        if softwareMode {
            stopSoftwareTimer()
            if state != .loading { transition(to: .paused) }
            return
        }
        // A muted seek keeps decoding until it can settle at the requested sample.
        if !isSeeking {
            player?.pause()
            if hasCurrentItem { transition(to: .paused) }
        }
    }

    func seek(to seconds: TimeInterval) {
        if softwareMode {
            let target = max(seconds, 0)
            softwareProgress = softwareDuration > 0 ? min(target, softwareDuration) : target
            finishedPosition = nil
            isSeeking = false
            initialSeek = nil
            transition(to: wantsPlayback ? .playing : .paused)
            if wantsPlayback {
                stopSoftwareTimer()
                startSoftwareTimer()
            }
            let completion = onSeekCompleted
            Task { @MainActor in completion?() }
            return
        }
        guard let player else { initialSeek = max(seconds, 0); return }
        isSeeking = true
        finishedPosition = nil
        player.volume = 0
        transition(to: .loading)
        if player.state == .stopped, let source {
            initialSeek = max(seconds, 0)
            currentEntryID = nil
            player.play(url: source)
            return
        }
        player.seek(to: max(seconds, 0))
        player.resume()
    }

    func clear() {
        softwareFallbackTask?.cancel()
        softwareFallbackTask = nil
        stopSoftwareTimer()
        softwareMode = false
        softwareProgress = 0
        softwareDuration = 0
        itemID = nil
        itemIdentifier = nil
        source = nil
        finishedPosition = nil
        currentEntryID = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        initialSeek = nil
        isSeeking = false
        wantsPlayback = false
        playbackRate = 1
        error = nil
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        transition(to: .idle)
    }

    private func transition(to newState: AudioPlaybackState) {
        guard state != newState else { return }
        state = newState
        onStateChanged?()
    }

    func audioPlayerDidStartPlaying(player: AudioPlayer, with entryId: AudioEntryId) {
        guard player === self.player else { return }
        currentEntryID = entryId
        guard let target = initialSeek else { return }
        initialSeek = nil
        player.seek(to: target)
    }

    func audioPlayerStateChanged(player: AudioPlayer,
                                 with newState: AudioPlayerState, previous: AudioPlayerState) {
        guard player === self.player else { return }
        switch newState {
        case .playing:
            guard initialSeek == nil, !player.isSeeking, player.state == .playing else { return }
            let completedSeek = isSeeking
            isSeeking = false
            if !wantsPlayback { player.pause() }
            player.volume = outputVolume
            transition(to: wantsPlayback ? .playing : .paused)
            loadContinuation?.resume(returning: true)
            loadContinuation = nil
            if completedSeek { onSeekCompleted?() }
        case .bufferring, .running:
            transition(to: .loading)
        case .paused:
            if !isSeeking { transition(to: .paused) }
        case .ready, .stopped, .error, .disposed:
            break
        }
    }

    func audioPlayerDidFinishPlaying(player: AudioPlayer, entryId: AudioEntryId,
                                     stopReason: AudioPlayerStopReason, progress: Double, duration: Double) {
        #if os(iOS)
        zzTrace("deck.didFinish reason=\(stopReason) progress=\(progress) duration=\(duration) same=\(player === self.player) entryMatch=\(currentEntryID == entryId)")
        #endif
        guard player === self.player, currentEntryID == entryId, stopReason == .eof else { return }
        finishedPosition = progress
        isSeeking = false
        wantsPlayback = false
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        transition(to: .paused)
        onEnded?()
    }
    func audioPlayerUnexpectedError(player: AudioPlayer, error: AudioPlayerError) {
        guard player === self.player else { return }
        // On a system whose audio daemon/session is missing, AVAudioEngine
        // refuses to start (or the output unit never starts hardware). Keep the
        // player usable with a software clock instead of failing every source
        // resolution and leaving the UI loading forever.
        if Self.isAudioOutputUnavailable(error), itemID != nil {
            let resumeAt = initialSeek ?? softwareProgress
            let autoplay = wantsPlayback
            activateSoftwareFallback(resumeAt: resumeAt, autoplay: autoplay)
            if loadContinuation != nil {
                loadContinuation?.resume(returning: true)
                loadContinuation = nil
            }
            return
        }
        self.error = error
        isSeeking = false
        wantsPlayback = false
        transition(to: .paused)
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        onFailure?(error)
    }

    private static func isAudioOutputUnavailable(_ error: AudioPlayerError) -> Bool {
        guard case .audioSystemError(let systemError) = error else { return false }
        switch systemError {
        case .engineFailure, .playerNotFound, .playerStartError:
            return true
        case .fileStreamError, .converterError:
            return false
        }
    }
    func audioPlayerDidFinishBuffering(player: AudioPlayer, with entryId: AudioEntryId) {}
    func audioPlayerDidCancel(player: AudioPlayer, queuedItems: [AudioEntryId]) {}
    func audioPlayerDidReadMetadata(player: AudioPlayer, metadata: [String: String]) {}
}

#endif
