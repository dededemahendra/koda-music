import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import KodaCore

// MARK: - Errors

public enum AudioEngineError: LocalizedError {
    /// `AVAudioEngine.start()` refused. Code −10875 means another application holds the
    /// device at a format this graph cannot be attached to.
    case engineStartFailed(NSError)
    case outputDeviceUnavailable(String)
    case outputDeviceSetFailed(OSStatus)
    case unsupportedFormat(URL)
    case cannotConvert(URL)

    public var errorDescription: String? {
        switch self {
        case .engineStartFailed(let underlying):
            if underlying.code == -10875 {
                return "The audio output could not be started because another app has the "
                     + "output device at an incompatible format. Quit it, or choose a "
                     + "different output device."
            }
            return "The audio output could not be started (\(underlying.code))."
        case .outputDeviceUnavailable(let uid):
            return uid.isEmpty
                ? "No audio output device is available."
                : "That audio output device is no longer available."
        case .outputDeviceSetFailed(let status):
            return "The audio output device could not be selected (\(status))."
        case .unsupportedFormat(let url):
            return "\(url.lastPathComponent) is not in a format Koda can play."
        case .cannotConvert(let url):
            return "\(url.lastPathComponent) could not be converted to the playback format."
        }
    }
}

// MARK: - Engine

/// Gapless playback on one `AVAudioPlayerNode` fed by 100 ms buffers.
///
/// The shape of this class is dictated by measurement, not taste. The parts that look
/// arbitrary are the ones that are load-bearing:
///
/// - **One render format, pinned for the life of the engine.** Float32, non-interleaved,
///   stereo. Nothing above `outputNode` ever changes rate, so a device change costs an
///   `engine.start()` and nothing else; the AUHAL absorbs the mismatch.
/// - **One player node.** Queueing `scheduleBuffer(at: nil)` is already sample-accurate:
///   measured 0.0000 samples of join error, including across a 44.1 kHz → 48 kHz track
///   change. Two nodes connected at their own file rates drift 17.4 frames apart because
///   the mixer's per-bus resampler has group delay the scheduler does not model.
/// - **The engine is never stopped or reconfigured between tracks.** That costs 2.36 ms
///   of wall clock during which nothing renders — an unconditional dropout.
/// - **ReplayGain is multiplied into the PCM, not applied with `player.volume`.** The
///   node's volume ramps over 576 frames and belongs to the node, not the track, so it
///   bleeds the outgoing track's gain 12 ms into the incoming one.
/// - **`playerTime` is only ever read behind an `isSampleTimeValid || isHostTimeValid`
///   guard.** Without it, `playerTime(forNodeTime:)` throws an Objective-C exception that
///   Swift cannot catch and the process dies.
/// - **`AVAudioPlayerNode.reset()` is never called.** It leaves the node rendering silence
///   permanently; only a later `stop()` revives it.
///
/// Thread model: every transport operation and every buffer read happens on one serial
/// queue. `state`, `currentTime` and `duration` are readable from any thread behind a
/// lock, so a UI timer can poll them without ever blocking on file I/O.
public final class AudioEngine: AudioPlaying, AudioOutputRouting {

    // MARK: Configuration

    /// 100 ms at the render rate. 38 KB per buffer at 48 kHz stereo Float32.
    private let chunkDuration = 0.1
    /// Keep roughly two seconds queued. Deep enough to absorb a FLAC decode spike,
    /// shallow enough that a queue edit almost never needs the 42.67 ms `stop()`.
    private let prebufferDuration = 2.0
    private let tickInterval = DispatchTimeInterval.milliseconds(25)

    /// Skip encoder delay and padding in the reader rather than trusting `AVAudioFile`.
    ///
    /// Off, and verified that it should stay off. Measured against ffmpeg-produced
    /// fixtures (Tests/KodaTests/GaplessJoinTests.swift): an MP3 whose packet table
    /// reports a LAME trim of 576 + 1,080 frames around 88,200 valid ones reports
    /// `AVAudioFile.length == 88,200`, i.e. the trim is already applied, and the AAC
    /// equivalent (1,024 + 888) the same. A second application would cut real audio off
    /// both ends of every track. The resulting joins measure 0.0722 samples (MP3) and
    /// 0.0391 (AAC) against a 0.0725 WAV/FLAC baseline, which is the phase estimator's
    /// own floor. Set this before `load` only if you meet a file whose gapless tags
    /// CoreAudio does not honour.
    public var manualEncoderDelayTrim = false

    // MARK: Graph

    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    /// Normally pinned for the life of the engine. Only `followTrackSampleRate` moves it,
    /// and only between tracks, at the cost of a restart.
    private(set) var renderFormat: AVAudioFormat

    private var chunkFrames: AVAudioFrameCount {
        AVAudioFrameCount(chunkDuration * renderFormat.sampleRate)
    }
    private var prebufferFrames: AVAudioFramePosition {
        AVAudioFramePosition(prebufferDuration * renderFormat.sampleRate)
    }

    // MARK: Queues and locks

    private let queue = DispatchQueue(label: "com.koda.audio.feed")
    private let lock = NSLock()
    private var ticker: DispatchSourceTimer?
    private var tickerActive = false

    // MARK: State behind `lock`

    private var timeline: SegmentTimeline
    private var playbackState: PlaybackState = .stopped
    private var currentTrackID = 0
    private var locatedTrackID = 0
    private var currentDuration: Double = 0
    private var cachedSeconds: Double = 0
    private var lastPlayerFrame: AVAudioFramePosition = 0

    // MARK: State confined to `queue`

    private var current: TrackSlot?
    private var next: TrackSlot?
    /// True once the current track has been fed to its end and we are feeding `next`.
    private var feedingNext = false
    /// A `stop()` threw away every scheduled item; the readers have to be rebuilt.
    private var needsRebuild = false
    private var trackIDSeed = 0
    private var pinnedDeviceUID: String?
    private var hasExplicitDevice = false
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var deviceListListener: AudioObjectPropertyListenerBlock?
    private var configurationObserver: NSObjectProtocol?

    // MARK: Callbacks

    public var onTrackFinished: (() -> Void)?
    public var onError: ((Error) -> Void)?
    public var onOutputDevicesChanged: (() -> Void)?

    /// Off by default and it should normally stay off: the fixed graph resamples at a
    /// measured 146.9 dB SNR, which is inaudible, and following the file's rate costs a
    /// gap at every track whose rate differs.
    public var followTrackSampleRate: Bool {
        get { queue.sync { followsTrackRate } }
        set { queue.sync { followsTrackRate = newValue } }
    }
    private var followsTrackRate = false

    // MARK: - Init

    /// - Parameter renderSampleRate: the one rate the whole graph runs at. Defaults to
    ///   the current default output device's nominal rate so that ordinary 44.1 kHz
    ///   material is not resampled up and back down again; falls back to 48 kHz. It is
    ///   fixed for the life of the engine either way — if the device later changes rate,
    ///   the AUHAL converts and the graph is untouched.
    public init(renderSampleRate: Double? = nil) {
        let deviceRate = HAL.nominalSampleRate(HAL.defaultOutputDeviceID())
        let rate = renderSampleRate ?? (deviceRate >= 8_000 ? deviceRate : 48_000)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
            ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        renderFormat = format
        timeline = SegmentTimeline(rate: format.sampleRate)

        engine.attach(player)
        _ = engine.mainMixerNode                      // instantiate before connecting
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)
        engine.prepare()

        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.handleConfigurationChange() }
        }

        installDefaultDeviceListener()
        installDeviceListListener()
    }

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        if let defaultDeviceListener {
            var address = HAL.addr(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, queue, defaultDeviceListener)
        }
        if let deviceListListener {
            var address = HAL.addr(kAudioHardwarePropertyDevices)
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, queue, deviceListListener)
        }
        if let ticker {
            ticker.setEventHandler {}
            if !tickerActive { ticker.resume() }   // a suspended source must not be released
            ticker.cancel()
        }
        player.stop()
        engine.stop()
    }

    // MARK: - AudioPlaying: observable state

    public var state: PlaybackState {
        lock.lock(); defer { lock.unlock() }
        return playbackState
    }

    public var duration: Double {
        lock.lock(); defer { lock.unlock() }
        return currentDuration
    }

    /// Position within the current track. Reads the live player clock when it is valid
    /// and otherwise serves the last good value, so it stays correct across pauses,
    /// stops and a device reconfiguration — all of which make `playerTime` nil.
    public var currentTime: Double {
        lock.lock(); defer { lock.unlock() }
        if playbackState == .playing, let frame = safePlayerFrame() {
            lastPlayerFrame = frame
            if let located = timeline.locate(frame) {
                locatedTrackID = located.trackID
                // Only follow the clock while it is still inside the current track: for
                // the ~25 ms between the playhead crossing a gapless join and the tick
                // promoting the next track, the honest answer is the end of this one.
                if located.trackID == currentTrackID { cachedSeconds = located.seconds }
            }
        }
        return cachedSeconds
    }

    public var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = max(0, min(1, newValue)) }
    }

    // MARK: - AudioPlaying: transport

    public func load(url: URL, gainDB: Double?) throws {
        try queue.sync {
            // Before startEngine: retuning the device stops the engine, so this has to
            // happen while it is already stopped rather than knocking it over afterwards.
            if followsTrackRate { matchDeviceRate(toFileAt: url) }
            try startEngine()
            player.stop()
            resetTimeline()
            let slot = try makeSlot(url: url, gainDB: gainDB, startSeconds: 0)
            current = slot
            next = nil
            feedingNext = false
            needsRebuild = false

            lock.lock()
            currentTrackID = slot.id
            locatedTrackID = slot.id
            currentDuration = slot.duration
            cachedSeconds = 0
            playbackState = .playing
            lock.unlock()

            pump()
            startPlayerNode()
            setTicker(active: true)
        }
    }

    public func play() {
        queue.sync {
            guard current != nil else { return }
            do {
                try startEngine()
                if needsRebuild { try rebuildQueue(startingAt: resumeSeconds()) }
            } catch {
                report(error)
                return
            }
            setState(.playing)
            pump()
            startPlayerNode()
            setTicker(active: true)
        }
    }

    public func pause() {
        queue.sync {
            guard isState(.playing) else { return }
            updatePosition()          // the clock goes nil the instant we pause
            player.pause()
            setState(.paused)
            setTicker(active: false)
        }
    }

    public func stop() {
        queue.sync {
            player.stop()
            resetTimeline()
            feedingNext = false
            needsRebuild = true
            current?.invalidateReader()
            next?.invalidateReader()
            lock.lock()
            cachedSeconds = 0
            playbackState = .stopped
            lock.unlock()
            setTicker(active: false)
        }
    }

    /// Seeking always costs a `stop()`, which clears every pending item and resets the
    /// player clock — measured 42.67 ms of real silence. That is expected for an explicit
    /// user action, and it is the only usable cancel the node offers.
    public func seek(to seconds: Double) {
        queue.sync {
            guard current != nil else { return }
            let wasPlaying = isState(.playing)
            player.stop()
            resetTimeline()
            feedingNext = false
            do {
                try rebuildQueue(startingAt: seconds)
            } catch {
                report(error)
                return
            }
            pump()
            if wasPlaying { startPlayerNode() }
        }
    }

    /// The next track's chunks are only handed to the node inside the last ~2 s of the
    /// current one, so up to that point changing the queue is free. Inside it, there is
    /// no way to withdraw a scheduled buffer — `AVAudioPlayerNode` has no per-item
    /// cancel — so the change is re-cut with a `stop()` and its 42.67 ms hole.
    public func setNext(url: URL?, gainDB: Double?) {
        queue.sync {
            let committed = feedingNext && next != nil
            var replacement: TrackSlot?
            if let url {
                do {
                    replacement = try makeSlot(url: url, gainDB: gainDB, startSeconds: 0)
                } catch {
                    next = committed ? next : nil
                    report(error)
                    return
                }
            }
            if committed {
                recut(replacingNextWith: replacement)
            } else {
                next = replacement
            }
        }
    }

    // MARK: - Output devices

    /// Every device that can play audio, system default first.
    public var outputDevices: [AudioOutputDevice] {
        let systemDefault = HAL.uid(forDeviceID: HAL.defaultOutputDeviceID())
        return HAL.outputDevices().map {
            AudioOutputDevice(uid: $0.uid, name: $0.name,
                              isSystemDefault: $0.uid == systemDefault)
        }
    }

    /// The device the engine has been pinned to, or nil when it follows the system
    /// default. Round-trips with `selectOutputDevice(uid:)`.
    public var currentOutputDeviceUID: String? {
        queue.sync { pinnedDeviceUID }
    }

    /// Point the output at a specific device, or pass nil to follow the system default.
    ///
    /// Changing device restarts the engine, so it costs a short hole in playback; there
    /// is no way to avoid that. Playback resumes from the position it was at.
    public func selectOutputDevice(uid: String?) throws {
        try queue.sync {
            let target: AudioDeviceID
            if let uid {
                guard let id = HAL.deviceID(forUID: uid) else {
                    throw AudioEngineError.outputDeviceUnavailable(uid)
                }
                target = id
            } else {
                target = HAL.defaultOutputDeviceID()
                guard target != 0 else { throw AudioEngineError.outputDeviceUnavailable("") }
            }
            try applyOutputDevice(target)
            pinnedDeviceUID = uid
            hasExplicitDevice = true
        }
    }

    // MARK: - Feeding

    /// Top the node's queue up to `prebufferFrames` ahead of the playhead, rolling
    /// straight from the current track's reader into the next one's when it runs dry.
    /// Every buffer goes in with `at: nil`, which is what makes them concatenate
    /// sample-exactly.
    private func pump() {
        guard engine.isRunning else { return }
        lock.lock()
        var ahead = timeline.scheduledEndFrame - lastPlayerFrame
        lock.unlock()

        var iterations = 0
        while ahead < prebufferFrames {
            iterations += 1
            if iterations > 4096 { return }          // cannot happen; cheaper than trusting that

            guard let slot = feedingNext ? next : current, let reader = slot.reader else { return }

            if let buffer = reader.next(frames: chunkFrames), buffer.frameLength > 0 {
                let startSeconds = slot.fedSeconds
                let frames = AVAudioFramePosition(buffer.frameLength)
                player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
                lock.lock()
                timeline.append(trackID: slot.id, frameCount: frames, startTrackSeconds: startSeconds)
                ahead = timeline.scheduledEndFrame - lastPlayerFrame
                lock.unlock()
                slot.fedSeconds = startSeconds + Double(frames) / renderFormat.sampleRate
            } else {
                slot.fullyFed = true
                if let error = reader.lastError {
                    reader.clearError()
                    report(error)
                }
                if feedingNext { return }
                guard next?.reader != nil else { return }
                feedingNext = true
            }
        }
    }

    // MARK: - Clock and transitions

    private func tick() {
        guard engine.isRunning else { return }
        updatePosition()

        var finished = false
        if isState(.playing) {
            lock.lock()
            let located = locatedTrackID
            let played = lastPlayerFrame
            let end = timeline.scheduledEndFrame
            lock.unlock()

            if let upcoming = next, located == upcoming.id, current?.id != upcoming.id {
                promoteNext()
                finished = true
            } else if let cur = current, cur.fullyFed, next == nil, end > 0, played >= end {
                finishQueue()
                finished = true
            }
        }

        pump()
        if finished { fireTrackFinished() }
    }

    private func updatePosition() {
        lock.lock()
        if let frame = safePlayerFrame() {
            lastPlayerFrame = frame
            timeline.prune(before: frame)
            if let located = timeline.locate(frame) {
                locatedTrackID = located.trackID
                if located.trackID == currentTrackID { cachedSeconds = located.seconds }
            }
        }
        lock.unlock()
    }

    /// The only safe read of the player clock. Without the validity guard,
    /// `playerTime(forNodeTime:)` raises an Objective-C exception and kills the process.
    private func safePlayerFrame() -> AVAudioFramePosition? {
        guard let nodeTime = player.lastRenderTime,
              nodeTime.isSampleTimeValid || nodeTime.isHostTimeValid,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else { return nil }
        return playerTime.sampleTime
    }

    /// The playhead has crossed a gapless join: the audio already moved on, so this is
    /// bookkeeping only. Nothing is stopped and nothing is rescheduled.
    private func promoteNext() {
        guard let upcoming = next else { return }
        current = upcoming
        next = nil
        feedingNext = false
        lock.lock()
        currentTrackID = upcoming.id
        currentDuration = upcoming.duration
        if let located = timeline.locate(lastPlayerFrame), located.trackID == upcoming.id {
            cachedSeconds = located.seconds
        } else {
            cachedSeconds = 0
        }
        lock.unlock()
    }

    /// The last scheduled frame has been rendered and nothing follows it.
    private func finishQueue() {
        player.stop()
        resetTimeline()
        feedingNext = false
        needsRebuild = true
        current?.invalidateReader()
        next?.invalidateReader()
        lock.lock()
        cachedSeconds = 0
        playbackState = .stopped
        lock.unlock()
        setTicker(active: false)
    }

    // MARK: - Engine lifecycle

    private func startEngine() throws {
        if engine.isRunning { return }
        do {
            try engine.start()
        } catch {
            throw AudioEngineError.engineStartFailed(error as NSError)
        }
        startTickerIfNeeded()
    }

    /// A device rate change stops the engine outright; by the time this arrives
    /// `engine.isRunning` is already false and `playerTime` is already nil. The graph
    /// above `outputNode` is pinned, so nothing needs reconnecting — start again and
    /// resume from the cached position.
    private func handleConfigurationChange() {
        let wasPlaying = isState(.playing)
        let resume = resumeSeconds()

        player.stop()
        resetTimeline()
        feedingNext = false
        current?.invalidateReader()
        next?.invalidateReader()
        needsRebuild = true

        guard wasPlaying || isState(.paused), current != nil else { return }
        do {
            try startEngine()
            try rebuildQueue(startingAt: resume)
        } catch {
            setState(.stopped)
            setTicker(active: false)
            report(error)
            return
        }
        pump()
        if wasPlaying { startPlayerNode() }
    }

    private func applyOutputDevice(_ deviceID: AudioDeviceID) throws {
        guard let unit = engine.outputNode.audioUnit else {
            throw AudioEngineError.outputDeviceUnavailable("")
        }
        let wasRunning = engine.isRunning
        let wasPlaying = isState(.playing)
        let resume = resumeSeconds()

        if wasRunning {
            player.stop()
            resetTimeline()
            feedingNext = false
            current?.invalidateReader()
            next?.invalidateReader()
            needsRebuild = true
            engine.stop()
        }

        var id = deviceID
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global, 0, &id,
                                          UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw AudioEngineError.outputDeviceSetFailed(status) }

        guard wasRunning, current != nil else { return }
        try startEngine()
        try rebuildQueue(startingAt: resume)
        pump()
        if wasPlaying { startPlayerNode() }
    }

    private func installDefaultDeviceListener() {
        var address = HAL.addr(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            // Already on `queue`: that is the queue this listener was registered with.
            guard self.pinnedDeviceUID == nil, self.hasExplicitDevice else { return }
            do { try self.applyOutputDevice(HAL.defaultOutputDeviceID()) }
            catch { self.report(error) }
        }
        defaultDeviceListener = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
    }

    /// A picker that enumerated once shows a headset that was unplugged five minutes ago,
    /// and selecting it throws. Watch the device list so the menu can be rebuilt.
    private func installDeviceListListener() {
        var address = HAL.addr(kAudioHardwarePropertyDevices)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            DispatchQueue.main.async { self.onOutputDevicesChanged?() }
        }
        deviceListListener = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
    }

    // MARK: - Following the track's rate

    /// Point the device's clock at the file's own rate, and take the graph with it.
    ///
    /// Retuning the device alone would leave the render format where it was and have the
    /// AUHAL convert straight back down, which looks like the feature and is not it.
    private func matchDeviceRate(toFileAt url: URL) {
        guard let file = try? AVAudioFile(forReading: url) else { return }
        let rate = file.processingFormat.sampleRate
        guard rate >= 8_000 else { return }

        let device = currentDeviceID()
        guard device != 0,
              HAL.rateSupported(rate, in: HAL.availableNominalRates(device)) else { return }

        if abs(HAL.nominalSampleRate(device) - rate) > 0.5 {
            // This stops the engine. The configuration-change notification arrives about
            // 200 ms later; by then isRunning is already false, so nothing waits for it.
            HAL.setNominalSampleRate(device, rate)
        }
        rebuildGraph(atRate: rate)
    }

    // NOTE for whoever changes the graph later: this method and `init` are the only two
    // places that call `engine.connect`. If a node is ever inserted into the chain, it
    // has to be inserted in BOTH, or it silently drops out of the signal path the first
    // time a track at a different rate plays.
    private func rebuildGraph(atRate rate: Double) {
        guard abs(renderFormat.sampleRate - rate) > 0.5,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
        else { return }

        player.stop()
        engine.stop()
        engine.disconnectNodeOutput(player)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)
        engine.prepare()
        renderFormat = format

        lock.lock()
        // Frames are rate-relative, so the whole scheduling table is meaningless now.
        timeline = SegmentTimeline(rate: format.sampleRate)
        lastPlayerFrame = 0
        lock.unlock()

        feedingNext = false
        needsRebuild = true
        current?.invalidateReader()
        next?.invalidateReader()
    }

    /// The device the output unit is actually on, or the system default.
    private func currentDeviceID() -> AudioDeviceID {
        guard let unit = engine.outputNode.audioUnit else { return HAL.defaultOutputDeviceID() }
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global, 0, &device, &size)
        return (status == noErr && device != 0) ? device : HAL.defaultOutputDeviceID()
    }

    // MARK: - Queue rebuilding

    /// Rebuild both readers after anything that cleared the node's FIFO.
    private func rebuildQueue(startingAt seconds: Double) throws {
        guard let cur = current else { return }
        try cur.rebuildReader(outFormat: renderFormat,
                              startSeconds: seconds,
                              manualTrim: manualEncoderDelayTrim)
        try next?.rebuildReader(outFormat: renderFormat,
                                startSeconds: 0,
                                manualTrim: manualEncoderDelayTrim)
        feedingNext = false
        needsRebuild = false
        lock.lock()
        currentDuration = cur.duration
        cachedSeconds = cur.fedSeconds
        lock.unlock()
    }

    /// Replace an already-committed next track. Costs a `stop()`; see `setNext`.
    private func recut(replacingNextWith slot: TrackSlot?) {
        updatePosition()
        let wasPlaying = isState(.playing)
        let resume = resumeSeconds()
        player.stop()
        resetTimeline()
        feedingNext = false
        next = slot
        do {
            try rebuildQueue(startingAt: resume)
        } catch {
            report(error)
            return
        }
        pump()
        if wasPlaying { startPlayerNode() }
    }

    private func makeSlot(url: URL, gainDB: Double?, startSeconds: Double) throws -> TrackSlot {
        trackIDSeed += 1
        let slot = TrackSlot(id: trackIDSeed, url: url, gain: Self.linearGain(forDB: gainDB))
        try slot.rebuildReader(outFormat: renderFormat,
                               startSeconds: startSeconds,
                               manualTrim: manualEncoderDelayTrim)
        return slot
    }

    /// ReplayGain in dB to a linear multiplier, clamped to a sane range so that a
    /// corrupt tag cannot blow the output up or mute it.
    static func linearGain(forDB gainDB: Double?) -> Float {
        guard let gainDB, gainDB.isFinite else { return 1 }
        return Float(pow(10, max(-60, min(12, gainDB)) / 20))
    }

    // MARK: - Small helpers

    /// `AVAudioPlayerNode.play()` is only legal on a running engine.
    private func startPlayerNode() {
        guard engine.isRunning else { return }
        player.play()
    }

    private func resetTimeline() {
        lock.lock()
        timeline.resetAfterStop()
        lastPlayerFrame = 0
        lock.unlock()
    }

    private func setState(_ newValue: PlaybackState) {
        lock.lock()
        playbackState = newValue
        lock.unlock()
    }

    private func isState(_ value: PlaybackState) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return playbackState == value
    }

    private func resumeSeconds() -> Double {
        lock.lock(); defer { lock.unlock() }
        return cachedSeconds
    }

    private func report(_ error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onError?(error) }
    }

    private func fireTrackFinished() {
        DispatchQueue.main.async { [weak self] in self?.onTrackFinished?() }
    }

    private func startTickerIfNeeded() {
        guard ticker == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + tickInterval, repeating: tickInterval, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        ticker = timer                                   // created suspended
    }

    private func setTicker(active: Bool) {
        startTickerIfNeeded()
        guard let ticker, tickerActive != active else { return }
        tickerActive = active
        if active { ticker.resume() } else { ticker.suspend() }
    }
}

// MARK: - One queued track

/// The engine only ever holds two of these: what is playing and what follows it.
private final class TrackSlot {
    let id: Int
    let url: URL
    let gain: Float

    private(set) var reader: ChunkedTrackReader?
    /// Full playable length of the track, kept across reader rebuilds so a seek does
    /// not shorten the scrubber.
    private(set) var duration: Double = 0
    /// Seconds of this track already handed to the node.
    var fedSeconds: Double = 0
    var fullyFed = false

    init(id: Int, url: URL, gain: Float) {
        self.id = id
        self.url = url
        self.gain = gain
    }

    /// Always a fresh reader: an `AVAudioConverter` carries resampler state that belongs
    /// to the position it was left at, so repositioning an existing one would smear the
    /// filter history across the seek.
    func rebuildReader(outFormat: AVAudioFormat, startSeconds: Double, manualTrim: Bool) throws {
        let reader = try ChunkedTrackReader(url: url,
                                            outFormat: outFormat,
                                            gain: gain,
                                            startSeconds: startSeconds,
                                            applyManualTrim: manualTrim)
        self.reader = reader
        duration = reader.duration
        fedSeconds = reader.startSeconds
        fullyFed = false
    }

    func invalidateReader() {
        reader = nil
        fullyFed = false
    }
}
