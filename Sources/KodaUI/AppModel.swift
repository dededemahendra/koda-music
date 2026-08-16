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
    @Published public private(set) var playlists: [Playlist] = []
    /// Membership, cached per playlist so a detail view can render synchronously.
    /// Filled on demand and invalidated wholesale whenever a playlist is edited.
    @Published public private(set) var playlistTracks: [Int64: [Track]] = [:]

    @Published public var searchQuery: String = ""
    @Published public private(set) var searchResults: [Track] = []

    /// Which rows are selected, and in what order they are shown. Lives here rather
    /// than in a view because the drop handler that has to expand a drag is in the
    /// sidebar, nowhere near the list the drag started in.
    @Published public private(set) var selection = TrackSelection()

    public enum SelectionModifier: Sendable { case replace, toggle, extend }

    public func selectTrack(_ id: Int64, in context: [Int64], modifier: SelectionModifier) {
        switch modifier {
        case .replace: selection.replace(with: id, in: context)
        case .toggle:  selection.toggle(id, in: context)
        case .extend:  selection.extend(to: id, in: context)
        }
    }

    public func clearSelection() { selection.clear() }

    /// What a row command should act on: the whole selection when the row is part of it,
    /// otherwise just that row. The same rule as a drag, so a right-click on a selected
    /// row and a drag of a selected row do the same thing.
    public func tracksForCommand(startingAt track: Track, shownIn shown: [Track]) -> [Track] {
        let ids = selection.expanded(dragged: track.id)
        guard ids.count > 1 else { return [track] }
        let wanted = Set(ids)
        return shown.filter { wanted.contains($0.id) }
    }

    // MARK: - Published playback state

    @Published public private(set) var currentTrack: Track?
    @Published public private(set) var playbackState: PlaybackState = .stopped
    @Published public private(set) var currentTime: Double = 0
    @Published public var volume: Float = 1.0
    @Published public private(set) var repeatMode: RepeatMode = .off
    @Published public private(set) var shuffleEnabled: Bool = false
    @Published public var audioSettings = AudioSettings()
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
    private let routing: AudioOutputRouting
    private let system: SystemIntegration
    private let scanner: LibraryScanner

    // MARK: - Queue internals
    //
    // The mechanics live in KodaCore.PlayQueue so they can be tested without a window,
    // a database or an audio device. This class keeps only the published mirrors.

    private var q = PlayQueue()
    private var consecutiveLoadFailures = 0

    /// Republish everything the views read off the queue. Called after every edit.
    private func publishQueue() {
        queue = q.orderedTracks
        upNext = q.upNext
        currentTrack = q.current
    }

    /// Index into `queue` of what is playing, or -1 when nothing is.
    public var currentQueueIndex: Int { q.position }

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
        self.routing = services.routing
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
        self.outputDeviceUID = defaults.string(forKey: Keys.outputDevice)
        if let data = defaults.data(forKey: Keys.audioSettings),
           let restored = try? JSONDecoder().decode(AudioSettings.self, from: data) {
            self.audioSettings = restored
        }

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

        // Debounced for the same reason as the volume: the preamp is a slider, and a
        // drag would otherwise re-cut the playing track on every frame.
        $audioSettings
            .removeDuplicates()
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] settings in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let data = try? JSONEncoder().encode(settings) {
                        self.defaults.set(data, forKey: Keys.audioSettings)
                    }
                    self.applyAudioSettings()
                }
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

        routing.onOutputDevicesChanged = { [weak self] in
            MainActor.assumeIsolated { self?.refreshOutputDevices() }
        }
        refreshOutputDevices()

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

        // Development affordance, for the same reason as the two above: a Finder drag
        // cannot be driven headlessly either. KODA_DROP takes a colon separated list of
        // files and folders and puts them through the real drop path, so everything from
        // resolution to bookmarking to scanning can be verified without a pointer. Only
        // the SwiftUI gesture in RootView is left uncovered by it.
        if let dropped = ProcessInfo.processInfo.environment["KODA_DROP"], !dropped.isEmpty {
            let urls = dropped.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
            await addDroppedItems(urls)
        }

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

        guard !panel.urls.isEmpty else { return }
        await addFolders(panel.urls.map(kodaNormalisedFolder))
    }

    /// Take what the Finder dropped on the window and add whatever library folders it
    /// stands for. A folder adds itself; a track adds the folder it sits in.
    public func addDroppedItems(_ urls: [URL]) async {
        let items = urls.map { url -> (url: URL, isDirectory: Bool) in
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            return (url, isDirectory.boolValue)
        }
        let candidates = kodaFoldersForDrop(items)
        guard !candidates.isEmpty else {
            lastError = "There is nothing there Koda can play."
            return
        }
        await addFolders(candidates)
    }

    /// The one way a folder enters the library, whether it was chosen or dropped.
    ///
    /// Only the folders that are actually new are scanned. A folder already covered by
    /// one in the library is skipped rather than added again, which would scan the same
    /// files twice and file the same album under two roots.
    private func addFolders(_ candidates: [URL]) async {
        var folders = libraryFolders
        var added: [URL] = []
        for url in candidates where !kodaFolderIsCovered(url, by: folders) {
            folders.append(url)
            added.append(url)
        }
        guard !added.isEmpty else {
            lastError = candidates.count == 1
                ? "That folder is already in your library."
                : "Those folders are already in your library."
            return
        }

        libraryFolders = folders
        persistFolders(folders)
        startWatching()
        await runScan(folders: added)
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
                            tracks: try store.allTracks(),
                            playlists: try store.playlists())
        }

        switch snapshot {
        case .failure(let error):
            report(error, doing: "read your library")
        case .success(let s):
            albums = s.albums
            artists = s.artists
            tracks = s.tracks
            playlists = s.playlists
            playlistTracks = [:]
            tracksByURL = Dictionary(s.tracks.map { ($0.url, $0) }, uniquingKeysWith: { _, last in last })
            tracksByAlbum = Dictionary(grouping: s.tracks, by: \.albumKey)
                .mapValues(Self.sortedForAlbum)
            refreshQueueAgainstLibrary()
        }
    }

    /// A rescan can rewrite tags underneath a queue that is already playing. Swap the
    /// stale copies for the fresh ones without disturbing the play order.
    private func refreshQueueAgainstLibrary() {
        guard !q.isEmpty else { return }
        q.refresh(from: tracksByURL)
        publishQueue()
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

    // MARK: - Playlists
    //
    // Every one of these writes on the library queue and then reloads the playlist
    // summaries, because the count and duration the sidebar shows are computed in SQL.

    public func tracks(inPlaylist id: Int64) -> [Track] {
        playlistTracks[id] ?? []
    }

    /// Fills `playlistTracks[id]`. Safe to call repeatedly; a detail view calls it in .task.
    public func loadPlaylistTracks(id: Int64) async {
        let result: Result<[Track], Error> = await onLibraryQueue { [store] in
            try store.playlistTracks(id: id)
        }
        switch result {
        case .failure(let error): report(error, doing: "read that playlist")
        case .success(let found): playlistTracks[id] = found
        }
    }

    @discardableResult
    public func createPlaylist(named name: String) async -> Int64? {
        let result: Result<Playlist, Error> = await onLibraryQueue { [store] in
            try store.createPlaylist(name: name)
        }
        switch result {
        case .failure(let error):
            report(error, doing: "make that playlist")
            return nil
        case .success(let made):
            await refreshPlaylists()
            return made.id
        }
    }

    public func renamePlaylist(id: Int64, to name: String) async {
        let result: Result<Void, Error> = await onLibraryQueue { [store] in
            try store.renamePlaylist(id: id, to: name)
        }
        if case .failure(let error) = result { report(error, doing: "rename that playlist") }
        await refreshPlaylists()
    }

    public func deletePlaylist(id: Int64) async {
        let result: Result<Void, Error> = await onLibraryQueue { [store] in
            try store.deletePlaylist(id: id)
        }
        if case .failure(let error) = result { report(error, doing: "delete that playlist") }
        playlistTracks[id] = nil
        await refreshPlaylists()
    }

    public func reorderPlaylists(_ ids: [Int64]) async {
        let result: Result<Void, Error> = await onLibraryQueue { [store] in
            try store.setPlaylistOrder(ids)
        }
        if case .failure(let error) = result { report(error, doing: "reorder your playlists") }
        await refreshPlaylists()
    }

    public func addTracks(_ ids: [Int64], toPlaylist playlistID: Int64) async {
        guard !ids.isEmpty else { return }
        let result: Result<Void, Error> = await onLibraryQueue { [store] in
            try store.appendToPlaylist(id: playlistID, trackIDs: ids)
        }
        if case .failure(let error) = result { report(error, doing: "add to that playlist") }
        await loadPlaylistTracks(id: playlistID)
        await refreshPlaylists()
    }

    /// The whole ordered membership. Reorder and remove both go through here.
    public func setPlaylistTracks(_ ids: [Int64], playlist playlistID: Int64) async {
        let result: Result<Void, Error> = await onLibraryQueue { [store] in
            try store.setPlaylistItems(id: playlistID, trackIDs: ids)
        }
        if case .failure(let error) = result { report(error, doing: "change that playlist") }
        await loadPlaylistTracks(id: playlistID)
        await refreshPlaylists()
    }

    private func refreshPlaylists() async {
        let result: Result<[Playlist], Error> = await onLibraryQueue { [store] in
            try store.playlists()
        }
        if case .success(let found) = result { playlists = found }
    }

    // MARK: - Output device

    @Published public private(set) var outputDevices: [AudioOutputDevice] = []
    /// nil means "follow the system default".
    @Published public private(set) var outputDeviceUID: String?

    public var currentOutputDeviceName: String {
        guard let outputDeviceUID,
              let device = outputDevices.first(where: { $0.uid == outputDeviceUID })
        else { return "System output" }
        return device.name
    }

    /// Called once from bootstrap, and again whenever CoreAudio says the device list moved.
    private func refreshOutputDevices() {
        outputDevices = routing.outputDevices

        let resolved = kodaResolveOutputDevice(preferredUID: outputDeviceUID,
                                               available: outputDevices)
        if resolved.lostPreferred {
            // Say it rather than silently rerouting: the user chose that interface.
            lastError = "\u{201C}\(rememberedDeviceName)\u{201D} is no longer available, "
                      + "so Koda is using the system output."
            outputDeviceUID = nil
            defaults.removeObject(forKey: Keys.outputDevice)
        }
        applyOutputDevice(resolved.uid, announcing: false)
    }

    /// The name last seen for the remembered device, so the message above can use it.
    private var rememberedDeviceName: String {
        defaults.string(forKey: Keys.outputDeviceName) ?? "That output device"
    }

    public func selectOutputDevice(uid: String?) {
        outputDeviceUID = uid
        if let uid {
            defaults.set(uid, forKey: Keys.outputDevice)
            if let name = outputDevices.first(where: { $0.uid == uid })?.name {
                defaults.set(name, forKey: Keys.outputDeviceName)
            }
        } else {
            defaults.removeObject(forKey: Keys.outputDevice)
            defaults.removeObject(forKey: Keys.outputDeviceName)
        }
        applyOutputDevice(uid, announcing: true)
    }

    private func applyOutputDevice(_ uid: String?, announcing: Bool) {
        do {
            try routing.selectOutputDevice(uid: uid)
        } catch {
            // -10875 arrives here as AudioEngineError.engineStartFailed and already carries
            // the sentence about another app holding the device.
            if announcing || outputDeviceUID != nil {
                report(error, doing: "use that audio output")
            }
            if uid != nil {
                outputDeviceUID = nil
                defaults.removeObject(forKey: Keys.outputDevice)
                try? routing.selectOutputDevice(uid: nil)
            }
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
        q.load(ctx, startingAt: start, shuffled: shuffleEnabled)
        publishQueue()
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
        guard !q.isEmpty else { return }
        userDidStartTrack &+= 1
        guard let pos = q.followingPosition(repeatMode: repeatMode, honourRepeatOne: false) else {
            stopPlayback()
            return
        }
        q.seekPosition(to: pos)
        publishQueue()
        startCurrent()
    }

    public func previous() {
        guard !q.isEmpty else { return }
        userDidStartTrack &+= 1

        // Standard transport behaviour: the first press restarts the track, a second
        // one within the first few seconds steps back.
        if audio.currentTime > 3.0 {
            seek(to: 0)
            return
        }
        if q.position <= 0 {
            if repeatMode != .off && q.order.count > 1 {
                q.seekPosition(to: q.order.count - 1)
                publishQueue()
                startCurrent()
            } else {
                seek(to: 0)
            }
            return
        }
        q.seekPosition(to: q.position - 1)
        publishQueue()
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
        q.reshuffle(shuffleEnabled)
        publishQueue()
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

    /// GAPLESS: hand the engine the next track the instant the current one starts, so
    /// it can pre-schedule the join. Called again on every change that could alter
    /// what comes next.
    private func updateNextUp() {
        guard let pos = q.followingPosition(repeatMode: repeatMode, honourRepeatOne: true),
              pos >= 0, pos < q.order.count else {
            audio.setNext(url: nil, gainDB: nil)
            return
        }
        let track = q.orderedTracks[pos]
        audio.setNext(url: track.url, gainDB: playbackGainDB(for: track))
    }

    /// The gain handed to the engine for a track. Task 24 replaces this with the
    /// ReplayGain settings calculation.
    /// The gain handed to the engine for a track, under the current settings.
    private func playbackGainDB(for track: Track) -> Double? {
        kodaPlaybackGainDB(settings: audioSettings,
                           trackGain: track.replayGainTrackGain,
                           trackPeak: track.replayGainTrackPeak,
                           albumGain: track.replayGainAlbumGain,
                           albumPeak: track.replayGainAlbumPeak)
    }

    /// Take a settings change into the audio that is already playing.
    ///
    /// ReplayGain is multiplied into the PCM as it is converted, not applied with the
    /// node's volume, so a change only reaches audio that has not been read yet. The
    /// current track is re-cut at its position and the next one is re-handed to the
    /// engine, otherwise the new gain would not arrive until two tracks later.
    public func applyAudioSettings() {
        routing.followTrackSampleRate = audioSettings.followTrackSampleRate
        guard currentTrack != nil, playbackState != .stopped else {
            updateNextUp()
            return
        }
        // Re-cutting always starts the audio, so a paused player is paused again
        // rather than being resumed by a settings change.
        let wasPaused = playbackState == .paused
        startCurrent(at: currentTime)
        if wasPaused { togglePlayPause() }
    }

    private func startCurrent(at seconds: Double = 0) {
        guard let track = q.current else {
            stopPlayback()
            return
        }
        currentTrack = track

        do {
            try audio.load(url: track.url, gainDB: playbackGainDB(for: track))
        } catch {
            report(error, doing: "play “\(track.title)”")
            // One bad file must not take the app down, nor stop the album.
            consecutiveLoadFailures += 1
            if consecutiveLoadFailures < max(1, q.order.count),
               let pos = q.followingPosition(repeatMode: repeatMode, honourRepeatOne: false),
               pos != q.position {
                q.seekPosition(to: pos)
                publishQueue()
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

        publishQueue()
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
        publishQueue()
        pushNowPlaying()
        saveSession()
    }

    /// The engine has already moved on to the pre-scheduled track; we only catch our
    /// bookkeeping up. Reloading here would defeat the gapless join.
    private func handleTrackFinished() {
        guard let pos = q.followingPosition(repeatMode: repeatMode, honourRepeatOne: true) else {
            stopPlayback()
            return
        }
        q.seekPosition(to: pos)
        guard let track = q.current else {
            stopPlayback()
            return
        }

        if audio.state == .playing {
            currentTrack = track
            currentTime = audio.currentTime
            playbackState = .playing
            publishQueue()
            updateNextUp()
            pushNowPlaying()
            startTicker()
            saveSession()
        } else {
            // Nothing was pre-scheduled (or the engine gave up). Start it ourselves.
            startCurrent()
        }
    }

    // MARK: - Queue editing
    //
    // Every one of these can change what plays next, so every one of them calls
    // updateNextUp(): that is the call that keeps the gapless join pre-scheduled.

    /// Queue these to play straight after the current track.
    public func playNext(_ newTracks: [Track]) {
        guard !newTracks.isEmpty else { return }
        if q.isEmpty {
            play(newTracks[0], in: newTracks)
            return
        }
        q.insertNext(newTracks)
        publishQueue()
        updateNextUp()
        saveSession()
    }

    /// Queue these at the end.
    public func addToQueue(_ newTracks: [Track]) {
        guard !newTracks.isEmpty else { return }
        if q.isEmpty {
            play(newTracks[0], in: newTracks)
            return
        }
        q.append(newTracks)
        publishQueue()
        updateNextUp()
        saveSession()
    }

    /// Remove entries by their index in `queue`, which is play order.
    public func removeFromQueue(orderedIndices: IndexSet) {
        guard !orderedIndices.isEmpty, !q.isEmpty else { return }
        let lostCurrent = q.remove(orderedIndices: orderedIndices)
        publishQueue()
        if q.isEmpty {
            stopPlayback()
            return
        }
        if lostCurrent {
            // What was playing is gone; the playhead has landed on its replacement.
            startCurrent()
        } else {
            updateNextUp()
            saveSession()
        }
    }

    /// Reorder by index in `queue`. The playhead follows its track, not its index.
    public func moveInQueue(orderedIndices: IndexSet, to destination: Int) {
        guard !orderedIndices.isEmpty, !q.isEmpty else { return }
        q.move(orderedIndices: orderedIndices, to: destination)
        publishQueue()
        updateNextUp()
        saveSession()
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
        let session = SessionState(queue: q.tracks.map { $0.url.absoluteString },
                                   order: q.order,
                                   orderPos: q.position,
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

        if !q.restore(tracks: restored, order: session.order, position: session.orderPos) {
            q.load(restored, startingAt: 0, shuffled: shuffleEnabled)
        }

        currentTime = max(0, session.elapsed)
        playbackState = .stopped
        publishQueue()
        pushNowPlaying()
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
    var playlists: [Playlist]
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
    static let audioSettings = "koda.audioSettings"
    static let outputDevice = "koda.outputDeviceUID"
    static let outputDeviceName = "koda.outputDeviceName"
}

// MARK: - Wiring
//
// The only place in the app that names the concrete services. If a module's
// initialiser differs from what is assumed here, this struct is the one thing to fix.

struct KodaServices {
    let store: LibraryStoring
    let artwork: ArtworkCaching
    let audio: AudioPlaying
    let routing: AudioOutputRouting
    let system: SystemIntegration
    let scanner: LibraryScanner

    static func live() -> KodaServices {
        // Each service already defaults to its own place under Application Support.
        let store = LibraryStore()
        let artwork = ArtworkCache()
        let scanner = LibraryScanner(store: store,
                                     metadata: MetadataReader(),
                                     artwork: artwork)
        // One engine, held through two protocols: transport and routing are separate
        // concerns and no view should ever see the whole engine.
        let engine = AudioEngine()
        return KodaServices(store: store,
                            artwork: artwork,
                            audio: engine,
                            routing: engine,
                            system: SystemIntegration(),
                            scanner: scanner)
    }
}
