import Foundation
import os

import KodaCore

/// The hot part of a session: where we are, and how the player is set up.
/// Small enough to write to UserDefaults every few seconds.
public struct PlaybackSnapshot: Codable, Equatable, Sendable {
    public var trackURL: URL?
    public var elapsed: Double
    public var volume: Float
    public var isShuffled: Bool
    /// Stored as the raw value because `RepeatMode` is not `Codable` in KodaCore,
    /// and a retroactive conformance here would collide with any other module's.
    public var repeatModeRaw: String
    public var savedAt: Date

    public var repeatMode: RepeatMode {
        get { RepeatMode(rawValue: repeatModeRaw) ?? .off }
        set { repeatModeRaw = newValue.rawValue }
    }

    public init(trackURL: URL? = nil, elapsed: Double = 0, volume: Float = 1,
                isShuffled: Bool = false, repeatMode: RepeatMode = .off,
                savedAt: Date = Date()) {
        self.trackURL = trackURL
        self.elapsed = elapsed
        self.volume = volume
        self.isShuffled = isShuffled
        self.repeatModeRaw = repeatMode.rawValue
        self.savedAt = savedAt
    }
}

/// The list-shaped part of a session. Too big for UserDefaults, so it goes to
/// Application Support as atomic JSON, and only when it has actually changed.
public struct QueueSnapshot: Codable, Equatable, Sendable {
    public var trackURLs: [URL]
    public var currentIndex: Int
    public var savedAt: Date

    public init(trackURLs: [URL], currentIndex: Int, savedAt: Date = Date()) {
        self.trackURLs = trackURLs
        self.currentIndex = currentIndex
        self.savedAt = savedAt
    }
}

/// Saves and restores the playing position and the queue.
///
/// `applicationWillTerminate` fires on Cmd-Q and on an AppleEvent quit, but not on
/// SIGTERM and not on SIGKILL, so a clean-exit hook alone loses the session on a
/// Force Quit or a crash. The periodic autosave is what actually protects the user;
/// the terminate hook and the signal handler are the tidy paths on top of it.
///
/// Call `startAutosave()`, `save(reason:)` and `stopAutosave()` from the main thread.
public final class PlaybackPersistence {

    /// Return the current position, or nil to skip this save.
    public var playbackProvider: (() -> PlaybackSnapshot?)?
    /// Return the current queue, or nil to leave the stored one untouched.
    public var queueProvider: (() -> QueueSnapshot?)?

    /// `~/Library/Application Support/<folder>`.
    public let directory: URL
    public var queueURL: URL { directory.appendingPathComponent("queue.json") }

    private let defaults: UserDefaults
    private let defaultsKey: String
    private var timer: Timer?
    private var lastWrittenQueue: QueueSnapshot?
    private var signalSources: [DispatchSourceSignal] = []

    public init(folderName: String = "Koda",
                defaults: UserDefaults = .standard,
                defaultsKey: String = "koda.playbackSnapshot") {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        self.directory = base.appendingPathComponent(folderName, isDirectory: true)
        self.defaults = defaults
        self.defaultsKey = defaultsKey
    }

    // MARK: - Saving

    /// Writes the position to UserDefaults and, if it changed, the queue to disk.
    /// `reason` is only for the log.
    public func save(reason: String) {
        if let snapshot = playbackProvider?() {
            if let data = try? JSONEncoder().encode(snapshot) {
                defaults.set(data, forKey: defaultsKey)
            }
        }
        if let queue = queueProvider?(), queue != lastWrittenQueue {
            writeQueue(queue)
        }
        kodaSystemLog.debug("persistence save (\(reason, privacy: .public))")
    }

    /// Save and push UserDefaults to disk now. Use on the way out, where the
    /// process may not live long enough for cfprefsd to flush on its own.
    public func flush(reason: String) {
        save(reason: reason)
        defaults.synchronize()
    }

    private func writeQueue(_ queue: QueueSnapshot) {
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(queue)
            try data.write(to: queueURL, options: .atomic)
            lastWrittenQueue = queue
        } catch {
            kodaSystemLog.error("could not write queue: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Loading

    public func loadPlayback() -> PlaybackSnapshot? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(PlaybackSnapshot.self, from: data)
    }

    public func loadQueue() -> QueueSnapshot? {
        guard let data = try? Data(contentsOf: queueURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let queue = try? decoder.decode(QueueSnapshot.self, from: data)
        lastWrittenQueue = queue
        return queue
    }

    /// Forget everything we have stored. Used by "start fresh" in the UI and by tests.
    public func clear() {
        defaults.removeObject(forKey: defaultsKey)
        try? FileManager.default.removeItem(at: queueURL)
        lastWrittenQueue = nil
    }

    // MARK: - Autosave

    /// Every `interval` seconds while the app runs. Eight seconds costs nothing and
    /// bounds how much of a session a Force Quit can throw away.
    public func startAutosave(interval: TimeInterval = 8) {
        stopAutosave()
        let period = min(max(interval, 5), 10)
        let timer = Timer(timeInterval: period, repeats: true) { [weak self] _ in
            self?.save(reason: "autosave")
        }
        // .common so the timer keeps firing while a menu is tracking.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stopAutosave() {
        timer?.invalidate()
        timer = nil
    }

    /// Save on SIGTERM and SIGINT, which never reach `applicationWillTerminate`.
    /// SIGKILL cannot be caught at all; only the autosave covers that.
    public func installTerminationSignalHandlers() {
        guard signalSources.isEmpty else { return }
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)  // the source replaces the default action
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                self?.flush(reason: "signal \(number)")
                exit(EXIT_SUCCESS)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
