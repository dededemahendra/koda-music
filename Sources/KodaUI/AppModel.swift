import AppKit
import Combine
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

import KodaArtwork
import KodaAudio
import KodaCore
import KodaLibrary
import KodaMetadata
import KodaScanner
import KodaSystem

// Notification.Name.kodaFocusSearch (⌘F) is declared alongside the view that
// observes it, in Views/Navigator.swift.

/// The one object that knows all six services exist and wires them together.
///
/// Everything the views need is published here. Nothing else in KodaUI talks to the
/// store, the engine or the scanner directly.
@MainActor
public final class AppModel: ObservableObject {

    // MARK: - Published library state

    @Published public private(set) var albums: [Album] = []
    @Published public private(set) var artists: [Artist] = []
    @Published public private(set) var tracks: [Track] = []

    @Published public var searchQuery: String = ""
    @Published public private(set) var searchResults: [Track] = []

    // MARK: - Published playback state

    @Published public private(set) var currentTrack: Track?
    @Published public private(set) var playbackState: PlaybackState = .stopped
    @Published public private(set) var currentTime: Double = 0
    @Published public var volume: Float = 1.0
    @Published public private(set) var repeatMode: RepeatMode = .off
    @Published public private(set) var shuffleEnabled: Bool = false
    @Published public private(set) var queue: [Track] = []
    @Published public private(set) var upNext: [Track] = []

    /// Bumped only when the user deliberately starts a track — `play(_:in:)`, `next()`,
    /// `previous()` — never by the engine's own auto-advance in `handleTrackFinished()`.
    /// RootView watches this (not `currentTrack`) to decide when a track change should
    /// take the keyboard away from search: auto-advance mid-search must not steal focus
    /// out from under someone still typing, but the user reaching for a different track
    /// should. Both paths can end up inside the shared `startCurrent()`, so the signal
    /// is raised by the callers that know which kind of change this is, not by the
    /// method they share.
    @Published public private(set) var userDidStartTrack = 0

    // MARK: - Published housekeeping

    @Published public private(set) var scanProgress: ScanProgress?
    @Published public private(set) var libraryFolders: [URL] = []
    @Published public private(set) var lastError: String?

    /// Views load their own thumbnails straight from the cache; it is the one service
    /// the view layer is allowed to hold.
    public let artwork: ArtworkCaching

    // MARK: - Services

    private let store: LibraryStoring
    private let audio: AudioPlaying
    private let system: SystemIntegration
    private let scanner: LibraryScanner

    // MARK: - Queue internals
    //
    // `queue` is the play context in its natural order. `order` is a permutation of
    // its indices — the identity when shuffle is off, a fixed shuffled order when it
    // is on. Keeping the order fixed rather than picking a random track each time is
    // what makes previous() coherent and stops a track repeating before the rest of
    // the queue has been heard.

    private var order: [Int] = []
    private var orderPos: Int = -1
    private var consecutiveLoadFailures = 0

    // MARK: - Plumbing

    private let defaults = UserDefaults.standard
    private let libraryQueue = DispatchQueue(label: "co.sistercreatives.koda.library", qos: .userInitiated)
    private var cancellables: Set<AnyCancellable> = []
    private var ticker: Timer?
    private var autosaveTimer: Timer?
    private var watchTask: Task<Void, Never>?
    private var didBootstrap = false
    private var isScanning = false
    private var searchGeneration = 0

    /// url -> track, rebuilt on every library reload. Used to restore a saved queue.
    private var tracksByURL: [URL: Track] = [:]
    /// albumKey -> tracks in disc/track order. Serves the synchronous `tracks(inAlbum:)`.
    private var tracksByAlbum: [String: [Track]] = [:]
    /// Last few PNG-encoded covers, so a play/pause push does not re-encode.
    private var nowPlayingArtwork: [String: Data] = [:]

    // MARK: - Init

    public init() {
        let services = KodaServices.live()
        self.store = services.store
        self.artwork = services.artwork
        self.audio = services.audio
        self.system = services.system
        self.scanner = services.scanner

        // Restore the cheap preferences before anything can observe them, so wiring
        // the observers below does not immediately write them straight back out.
        if defaults.object(forKey: Keys.volume) != nil {
            self.volume = max(0, min(1, defaults.float(forKey: Keys.volume)))
        }
        if let raw = defaults.string(forKey: Keys.repeatMode), let m = RepeatMode(rawValue: raw) {
            self.repeatMode = m
        }
        self.shuffleEnabled = defaults.bool(forKey: Keys.shuffle)

        wireObservers()
    }

    private func wireObservers() {
        // Volume goes straight to the engine; persisting it is debounced because a
        // slider drag produces a value per frame.
        $volume
            .removeDuplicates()
            .sink { [weak self] v in
                MainActor.assumeIsolated { self?.audio.volume = v }
            }
            .store(in: &cancellables)

        $volume
            .removeDuplicates()
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] v in
                MainActor.assumeIsolated { self?.defaults.set(v, forKey: Keys.volume) }
            }
            .store(in: &cancellables)

        $searchQuery
            .removeDuplicates()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] q in
                MainActor.assumeIsolated { self?.runSearch(q) }
            }
            .store(in: &cancellables)

        audio.onTrackFinished = { [weak self] in
            // The contract says this arrives on the main queue, but a hop costs
            // nothing here and keeps us honest if that ever changes.
            Task { @MainActor in self?.handleTrackFinished() }
        }

        audio.onError = { [weak self] error in
            Task { @MainActor in self?.handleEngineError(error) }
        }
    }

    // MARK: - Bootstrap

    public func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        // Opening the database touches the disk and runs migrations: keep it off main.
        let opened: Result<Void, Error> = await onLibraryQueue { [store] in try store.open() }
        if case .failure(let error) = opened {
            report(error, doing: "open your library")
            return
        }

        audio.volume = volume

        system.activate { [weak self] command in
            Task { @MainActor in self?.handle(command) }
        }
        // With the window closed the app keeps playing, so it needs a way back:
        // the status item labels itself from whatever was last pushed to update(_:),
        // and routes its rows through the same remote-command handler.
        system.installStatusItem()

        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.saveSession() }
            }
            .store(in: &cancellables)

        libraryFolders = resolveBookmarkedFolders()

        // Development affordance: NSOpenPanel cannot be driven headlessly, so a colon
        // separated list of folders in KODA_LIBRARY_FOLDER seeds the library at launch.
        // Folders arriving this way are scanned but never bookmarked, so they do not
        // silently become part of a real user's library.
        if let seeded = ProcessInfo.processInfo.environment["KODA_LIBRARY_FOLDER"], !seeded.isEmpty {
            let extra = seeded.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
            libraryFolders.append(contentsOf: extra.filter { !libraryFolders.contains($0) })
        }

        await reloadLibrary()
        restoreSession()
        startWatching()
        startAutosave()

        // Catch up on anything that changed while the app was closed. The scan is
        // incremental, so on an unchanged library this is a stat() per file.
        if !libraryFolders.isEmpty {
            Task { [weak self] in
                guard let self else { return }
                await self.runScan(folders: self.libraryFolders)
            }
        }
    }

    // MARK: - Folders and scanning

    public func chooseFolder() async {
        let panel = NSOpenPanel()
        panel.title = "Add music to Koda"
        panel.message = "Choose the folders that hold your music."
        panel.prompt = "Add to Library"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.resolvesAliases = true

        let response: NSApplication.ModalResponse = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK else { return }

        let picked = panel.urls
        guard !picked.isEmpty else { return }

        var folders = libraryFolders
        for url in picked where !folders.contains(url) {
            folders.append(url)
        }
        libraryFolders = folders
        persistFolders(folders)

        startWatching()
        await runScan(folders: picked)
    }

    public func rescan() async {
        guard !libraryFolders.isEmpty else {
            lastError = "No music folders yet — choose one first."
            return
        }
        await runScan(folders: libraryFolders)
    }

    private func runScan(folders: [URL]) async {
        guard !folders.isEmpty, !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        scanProgress = ScanProgress()
        await scanner.scan(folders: folders) { progress in
            Task { @MainActor [weak self] in self?.scanProgress = progress }
        }

        await reloadLibrary()

        let finished = ScanProgress(filesSeen: scanProgress?.filesSeen ?? 0,
                                    filesImported: scanProgress?.filesImported ?? 0,
                                    currentPath: nil,
                                    finished: true)
        scanProgress = finished

        // Leave the finished figure up for a moment so the UI can show a result.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.scanProgress == finished else { return }
            self.scanProgress = nil
        }
    }

    private func startWatching() {
        scanner.stopWatching()
        guard !libraryFolders.isEmpty else { return }
        scanner.startWatching(folders: libraryFolders) { [weak self] in
            // The watcher already delivers on the main queue.
            MainActor.assumeIsolated { self?.foldersDidChange() }
        }
    }

    /// Coalesce a burst of file-system events into one rescan. A single album copy
    /// produces hundreds of events; scanning per event would be absurd.
    private func foldersDidChange() {
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.runScan(folders: self.libraryFolders)
        }
    }

    // MARK: - Library loading

    private func reloadLibrary() async {
        let snapshot: Result<LibrarySnapshot, Error> = await onLibraryQueue { [store] in
            LibrarySnapshot(albums: try store.albums(),
                            artists: try store.artists(),
                            tracks: try store.allTracks())
        }

        switch snapshot {
        case .failure(let error):
            report(error, doing: "read your library")
        case .success(let s):
            albums = s.albums
            artists = s.artists
            tracks = s.tracks
            tracksByURL = Dictionary(s.tracks.map { ($0.url, $0) }, uniquingKeysWith: { _, last in last })
            tracksByAlbum = Dictionary(grouping: s.tracks, by: \.albumKey)
                .mapValues(Self.sortedForAlbum)
            refreshQueueAgainstLibrary()
        }
    }

    /// A rescan can rewrite tags underneath a queue that is already playing. Swap the
    /// stale copies for the fresh ones without disturbing the play order.
    private func refreshQueueAgainstLibrary() {
        guard !queue.isEmpty else { return }
        queue = queue.map { tracksByURL[$0.url] ?? $0 }
        if let track = trackAtOrderPos { currentTrack = track }
        rebuildUpNext()
    }

    public func tracks(inAlbum albumKey: String) -> [Track] {
        tracksByAlbum[albumKey] ?? []
    }

    private static func sortedForAlbum(_ tracks: [Track]) -> [Track] {
        tracks.sorted { a, b in
            let (da, db) = (a.discNumber ?? 1, b.discNumber ?? 1)
            if da != db { return da < db }
            let (ta, tb) = (a.trackNumber ?? Int.max, b.trackNumber ?? Int.max)
            if ta != tb { return ta < tb }
            return kodaSortKey(a.title) < kodaSortKey(b.title)
        }
    }

    // MARK: - Search

    private func runSearch(_ raw: String) {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGeneration &+= 1
        let generation = searchGeneration

        guard !query.isEmpty else {
            searchResults = []
            return
        }

        let store = self.store
        libraryQueue.async { [weak self] in
            let found = (try? store.search(query, limit: 400)) ?? []
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.searchGeneration == generation else { return }
                    self.searchResults = found
                }
            }
        }
    }

    // MARK: - Playback commands

    public func play(_ track: Track, in context: [Track]) {
        userDidStartTrack &+= 1
        let ctx = context.isEmpty ? [track] : context
        let start = ctx.firstIndex(where: { $0.id == track.id })
            ?? ctx.firstIndex(where: { $0.url == track.url })
            ?? 0
        queue = ctx
        buildOrder(startingAtQueueIndex: start)
        startCurrent()
    }

    public func playAlbum(_ album: Album) {
        let albumTracks = tracks(inAlbum: album.id)
        guard let first = albumTracks.first else {
            lastError = "That album has no playable tracks."
            return
        }
        play(first, in: albumTracks)
    }

    public func togglePlayPause() {
        switch playbackState {
        case .playing:
            audio.pause()
            currentTime = audio.currentTime
            playbackState = .paused
            stopTicker()
            pushNowPlaying()
            saveSession()

        case .paused:
            audio.play()
            playbackState = .playing
            startTicker()
            pushNowPlaying()

        case .stopped:
            if currentTrack != nil {
                startCurrent(at: currentTime)
            } else if let first = tracks.first {
                play(first, in: tracks)
            }
        }
    }

    public func next() {
        guard !order.isEmpty else { return }
        userDidStartTrack &+= 1
        guard let pos = followingOrderPos(honourRepeatOne: false) else {
            stopPlayback()
            return
        }
        orderPos = pos
        startCurrent()
    }

    public func previous() {
        guard !order.isEmpty else { return }
        userDidStartTrack &+= 1

        // Standard transport behaviour: the first press restarts the track, a second
        // one within the first few seconds steps back.
        if audio.currentTime > 3.0 {
            seek(to: 0)
            return
        }
        if orderPos <= 0 {
            if repeatMode != .off && order.count > 1 {
                orderPos = order.count - 1
                startCurrent()
            } else {
                seek(to: 0)
            }
            return
        }
        orderPos -= 1
        startCurrent()
    }

    public func seek(to seconds: Double) {
        guard let track = currentTrack else { return }
        let limit = audio.duration > 0 ? audio.duration : track.duration
        let clamped = max(0, min(seconds, max(0, limit)))
        audio.seek(to: clamped)
        currentTime = clamped
        pushNowPlaying()
        saveSession()
    }

    public func toggleShuffle() {
        shuffleEnabled.toggle()
        defaults.set(shuffleEnabled, forKey: Keys.shuffle)

        let anchor = (orderPos >= 0 && orderPos < order.count) ? order[orderPos] : 0
        if !queue.isEmpty {
            buildOrder(startingAtQueueIndex: anchor)
        }
        rebuildUpNext()
        updateNextUp()
        saveSession()
    }

    public func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        defaults.set(repeatMode.rawValue, forKey: Keys.repeatMode)
        updateNextUp()
        saveSession()
    }

    // MARK: - Queue mechanics

    private var trackAtOrderPos: Track? {
        guard orderPos >= 0, orderPos < order.count else { return nil }
        let index = order[orderPos]
        guard index >= 0, index < queue.count else { return nil }
        return queue[index]
    }

    private func buildOrder(startingAtQueueIndex index: Int) {
        guard !queue.isEmpty else {
            order = []
            orderPos = -1
            return
        }
        let start = max(0, min(index, queue.count - 1))
        if shuffleEnabled {
            var rest = Array(queue.indices)
            rest.remove(at: start)
            rest.shuffle()
            order = [start] + rest
            orderPos = 0
        } else {
            order = Array(queue.indices)
            orderPos = start
        }
    }

    /// The position that plays after the current one, or nil when the queue is done.
    /// `honourRepeatOne` separates the automatic advance (repeat-one replays the same
    /// track) from a deliberate skip (repeat-one still moves on).
    private func followingOrderPos(honourRepeatOne: Bool) -> Int? {
        guard !order.isEmpty, orderPos >= 0 else { return nil }
        if honourRepeatOne && repeatMode == .one { return orderPos }
        let next = orderPos + 1
        if next < order.count { return next }
        return repeatMode == .off ? nil : 0
    }

    private func rebuildUpNext() {
        guard orderPos >= 0, orderPos + 1 < order.count else {
            upNext = []
            return
        }
        upNext = order[(orderPos + 1)...].compactMap { index in
            index >= 0 && index < queue.count ? queue[index] : nil
        }
    }

    /// GAPLESS: hand the engine the next track the instant the current one starts, so
    /// it can pre-schedule the join. Called again on every change that could alter
    /// what comes next.
    private func updateNextUp() {
        guard let pos = followingOrderPos(honourRepeatOne: true),
              pos >= 0, pos < order.count else {
            audio.setNext(url: nil, gainDB: nil)
            return
        }
        let index = order[pos]
        guard index >= 0, index < queue.count else {
            audio.setNext(url: nil, gainDB: nil)
            return
        }
        let track = queue[index]
        audio.setNext(url: track.url, gainDB: track.replayGainTrackGain)
    }

    private func startCurrent(at seconds: Double = 0) {
        guard let track = trackAtOrderPos else {
            stopPlayback()
            return
        }
        currentTrack = track

        do {
            try audio.load(url: track.url, gainDB: track.replayGainTrackGain)
        } catch {
            report(error, doing: "play “\(track.title)”")
            // One bad file must not take the app down, nor stop the album.
            consecutiveLoadFailures += 1
            if consecutiveLoadFailures < max(1, queue.count),
               let pos = followingOrderPos(honourRepeatOne: false), pos != orderPos {
                orderPos = pos
                startCurrent()
            } else {
                consecutiveLoadFailures = 0
                stopPlayback()
            }
            return
        }

        consecutiveLoadFailures = 0
        if seconds > 0 { audio.seek(to: seconds) }
        currentTime = seconds
        audio.play()
        playbackState = .playing

        rebuildUpNext()
        updateNextUp()
        pushNowPlaying()
        startTicker()
        saveSession()
    }

    private func stopPlayback() {
        audio.stop()
        audio.setNext(url: nil, gainDB: nil)
        playbackState = .stopped
        currentTime = 0
        stopTicker()
        rebuildUpNext()
        pushNowPlaying()
        saveSession()
    }

    /// The engine has already moved on to the pre-scheduled track; we only catch our
    /// bookkeeping up. Reloading here would defeat the gapless join.
    private func handleTrackFinished() {
        guard let pos = followingOrderPos(honourRepeatOne: true) else {
            stopPlayback()
            return
        }
        orderPos = pos
        guard let track = trackAtOrderPos else {
            stopPlayback()
            return
        }

        if audio.state == .playing {
            currentTrack = track
            currentTime = audio.currentTime
            playbackState = .playing
            rebuildUpNext()
            updateNextUp()
            pushNowPlaying()
            startTicker()
            saveSession()
        } else {
            // Nothing was pre-scheduled (or the engine gave up). Start it ourselves.
            startCurrent()
        }
    }

    private func handleEngineError(_ error: Error) {
        report(error, doing: "keep playing")
        playbackState = .paused
        stopTicker()
        pushNowPlaying()
    }

    // MARK: - Remote commands

    private func handle(_ command: RemoteCommand) {
        switch command {
        case .play:
            if playbackState != .playing { togglePlayPause() }
        case .pause:
            if playbackState == .playing { togglePlayPause() }
        case .togglePlayPause:
            togglePlayPause()
        case .next:
            next()
        case .previous:
            previous()
        case .seek(let seconds):
            seek(to: seconds)
        }
    }

    // MARK: - Now Playing
    //
    // Pushed on track change, play/pause, seek and stop only. MediaRemote extrapolates
    // position from (elapsed, rate, timestamp) and drops identical updates, so a timer
    // here would be pure waste.

    private func pushNowPlaying() {
        guard let track = currentTrack else {
            system.update(nil)
            return
        }
        let key = track.artworkKey
        let cached = key.flatMap { nowPlayingArtwork[$0] }
        let info = NowPlayingInfo(title: track.title,
                                  artist: track.artist,
                                  album: track.album,
                                  duration: track.duration,
                                  elapsed: currentTime,
                                  isPlaying: playbackState == .playing,
                                  artworkData: cached)
        system.update(info)

        guard cached == nil, let key else { return }
        Task { @MainActor [weak self] in
            guard let self, let data = await self.encodedArtwork(key: key) else { return }
            guard self.currentTrack?.id == track.id else { return }
            var withArt = info
            withArt.elapsed = self.currentTime
            withArt.isPlaying = self.playbackState == .playing
            withArt.artworkData = data
            self.system.update(withArt)
        }
    }

    /// The cache hands back a CGImage; MPNowPlayingInfoCenter wants bytes. Keep the
    /// last few encodings so a play/pause toggle does not re-encode a 1500px cover.
    private func encodedArtwork(key: String) async -> Data? {
        if let hit = nowPlayingArtwork[key] { return hit }
        guard let image = await artwork.full(for: key) else { return nil }
        guard let data = Self.pngData(from: image) else { return nil }
        if nowPlayingArtwork.count >= 4 { nowPlayingArtwork.removeAll() }
        nowPlayingArtwork[key] = data
        return data
    }

    private static func pngData(from image: CGImage) -> Data? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data
    }

    // MARK: - Position ticker
    //
    // Runs only while playing. A ticker that survives a paused app is a battery bug.

    private func startTicker() {
        stopTicker()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // .common so the position keeps moving while a menu is tracking or a list scrolls.
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard playbackState == .playing else {
            stopTicker()
            return
        }
        currentTime = audio.currentTime
    }

    // MARK: - Persistence
    //
    // Autosaved on a timer as well as on the obvious transitions, because
    // applicationWillTerminate does not fire for SIGTERM or SIGKILL.

    private func startAutosave() {
        autosaveTimer?.invalidate()
        let timer = Timer(timeInterval: 8.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }
        RunLoop.main.add(timer, forMode: .common)
        autosaveTimer = timer
    }

    private func saveSession() {
        let session = SessionState(queue: queue.map { $0.url.absoluteString },
                                   order: order,
                                   orderPos: orderPos,
                                   elapsed: currentTime,
                                   shuffle: shuffleEnabled,
                                   repeatMode: repeatMode.rawValue,
                                   volume: volume)
        guard let data = try? JSONEncoder().encode(session) else { return }
        defaults.set(data, forKey: Keys.session)
    }

    private func restoreSession() {
        guard let data = defaults.data(forKey: Keys.session),
              let session = try? JSONDecoder().decode(SessionState.self, from: data)
        else { return }

        let restored = session.queue.compactMap { string -> Track? in
            guard let url = URL(string: string) else { return nil }
            return tracksByURL[url]
        }
        // A partial restore would silently reorder the queue; take it whole or not at all.
        guard restored.count == session.queue.count, !restored.isEmpty else { return }

        queue = restored
        if Self.isPermutation(session.order, count: restored.count),
           session.orderPos >= 0, session.orderPos < session.order.count {
            order = session.order
            orderPos = session.orderPos
        } else {
            buildOrder(startingAtQueueIndex: 0)
        }

        currentTrack = trackAtOrderPos
        currentTime = max(0, session.elapsed)
        playbackState = .stopped
        rebuildUpNext()
        pushNowPlaying()
    }

    private static func isPermutation(_ order: [Int], count: Int) -> Bool {
        order.count == count && Set(order) == Set(0..<count)
    }

    private func persistFolders(_ urls: [URL]) {
        var blobs: [Data] = []
        for url in urls {
            if let data = try? url.bookmarkData(options: [.withSecurityScope],
                                                includingResourceValuesForKeys: nil,
                                                relativeTo: nil) {
                blobs.append(data)
            } else if let data = try? url.bookmarkData() {
                // Not sandboxed, or the scope could not be taken. A plain bookmark
                // still survives the folder being renamed or moved.
                blobs.append(data)
            }
        }
        defaults.set(blobs, forKey: Keys.folderBookmarks)
    }

    private func resolveBookmarkedFolders() -> [URL] {
        guard let blobs = defaults.array(forKey: Keys.folderBookmarks) as? [Data] else { return [] }
        var urls: [URL] = []
        var refreshed = false

        for blob in blobs {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: blob,
                                  options: [.withSecurityScope],
                                  relativeTo: nil,
                                  bookmarkDataIsStale: &stale) {
                // Access is held for the lifetime of the app; there is no sensible
                // point at which to stop it.
                _ = url.startAccessingSecurityScopedResource()
                urls.append(url)
                refreshed = refreshed || stale
            } else if let url = try? URL(resolvingBookmarkData: blob,
                                         options: [],
                                         relativeTo: nil,
                                         bookmarkDataIsStale: &stale) {
                urls.append(url)
                refreshed = refreshed || stale
            }
        }

        if refreshed { persistFolders(urls) }
        return urls
    }

    // MARK: - Errors

    private func report(_ error: Error, doing what: String) {
        lastError = "Could not \(what): \(error.localizedDescription)"
    }

    // MARK: - Off-main helper

    /// Run a throwing body on the library queue and come back on the main actor.
    private func onLibraryQueue<T>(_ body: @escaping () throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { continuation in
            libraryQueue.async {
                continuation.resume(returning: Result { try body() })
            }
        }
    }
}

// MARK: - Small private types

private struct LibrarySnapshot {
    var albums: [Album]
    var artists: [Artist]
    var tracks: [Track]
}

private struct SessionState: Codable {
    var queue: [String]
    var order: [Int]
    var orderPos: Int
    var elapsed: Double
    var shuffle: Bool
    var repeatMode: String
    var volume: Float
}

private enum Keys {
    static let folderBookmarks = "koda.libraryFolderBookmarks"
    static let session = "koda.session"
    static let volume = "koda.volume"
    static let repeatMode = "koda.repeatMode"
    static let shuffle = "koda.shuffle"
}

// MARK: - Wiring
//
// The only place in the app that names the concrete services. If a module's
// initialiser differs from what is assumed here, this struct is the one thing to fix.

struct KodaServices {
    let store: LibraryStoring
    let artwork: ArtworkCaching
    let audio: AudioPlaying
    let system: SystemIntegration
    let scanner: LibraryScanner

    static func live() -> KodaServices {
        // Each service already defaults to its own place under Application Support.
        let store = LibraryStore()
        let artwork = ArtworkCache()
        let scanner = LibraryScanner(store: store,
                                     metadata: MetadataReader(),
                                     artwork: artwork)
        return KodaServices(store: store,
                            artwork: artwork,
                            audio: AudioEngine(),
                            system: SystemIntegration(),
                            scanner: scanner)
    }
}
