import AppKit
import Foundation
import MediaPlayer
import os

import KodaCore

/// macOS system integration for the player: Now Playing, media keys, the Dock menu
/// and the menu bar item.
///
/// Media keys arrive through `MPRemoteCommandCenter` alone. F7/F8/F9 reach a
/// background app with no entitlement and no TCC grant, and the same registration
/// serves Control Centre, Siri, AirPods and CarPlay. A `CGEventTap` is deliberately
/// absent: a modifying tap needs an Accessibility grant that macOS will not prompt
/// for, and an ad-hoc signature loses that grant on every rebuild.
///
/// Every method is safe to call from any thread; AppKit and MediaPlayer work is
/// hopped to the main queue. Command callbacks are always delivered on the main queue.
public final class SystemIntegration: NSObject, SystemIntegrating {

    // MARK: Stored state

    private let lock = NSLock()
    private var handler: (@Sendable (RemoteCommand) -> Void)?

    /// Last pushed state. Also the source of truth for menu and status item labels.
    var lastInfo: NowPlayingInfo?

    /// Built once per distinct set of artwork bytes: wrapping is not free and an
    /// album's tracks all carry the same cover.
    private var artwork: MPMediaItemArtwork?
    private var artworkSource: Data?

    var commandsRegistered = false

    // Menus (see SystemMenus.swift).
    var statusItem: NSStatusItem?
    var statusEntries: [MenuEntry]?
    var statusIncludesQuit = true
    var statusTitleLimit = 28
    var dockEntries: [MenuEntry]?

    public override init() {
        super.init()
    }

    // MARK: - SystemIntegrating

    /// Registers the remote command handlers. Safe to call more than once; the
    /// handler is replaced and the commands are registered only on the first call.
    public func activate(handler: @escaping @Sendable (RemoteCommand) -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()

        onMain { [self] in
            guard !commandsRegistered else { return }
            commandsRegistered = true
            registerRemoteCommands()
        }
    }

    /// Releases the command handlers and clears the Now Playing item. Call on quit
    /// so the system does not keep a dead player as the active one.
    public func deactivate() {
        lock.lock()
        handler = nil
        lock.unlock()

        onMain { [self] in
            let centre = MPRemoteCommandCenter.shared()
            for command in Self.allCommands(of: centre) {
                command.removeTarget(nil)
                command.isEnabled = false
            }
            commandsRegistered = false

            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            lastInfo = nil
            artwork = nil
            artworkSource = nil
            removeStatusItem()
        }
    }

    /// Push a real change: track change, play/pause, seek or rate change. Identical
    /// pushes are dropped here, and MediaRemote extrapolates position on its own, so
    /// there is nothing to gain from a ticker.
    public func update(_ info: NowPlayingInfo?) {
        onMain { [self] in
            guard info != lastInfo else { return }
            lastInfo = info
            applyNowPlaying(info)
            refreshStatusItemTitle()
        }
    }

    // MARK: - Now Playing

    @MainActor
    private func applyNowPlaying(_ info: NowPlayingInfo?) {
        let centre = MPNowPlayingInfoCenter.default()

        guard let info else {
            centre.nowPlayingInfo = nil
            centre.playbackState = .stopped
            artwork = nil
            artworkSource = nil
            return
        }

        if info.artworkData != artworkSource {
            artworkSource = info.artworkData
            artwork = info.artworkData.flatMap(Self.makeArtwork)
        }

        var payload: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.artist,
            MPMediaItemPropertyAlbumTitle: info.album,
            MPMediaItemPropertyPlaybackDuration: info.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: info.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: info.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if let artwork {
            payload[MPMediaItemPropertyArtwork] = artwork
        }

        centre.nowPlayingInfo = payload
        centre.playbackState = info.isPlaying ? .playing : .paused
    }

    /// The request handler is called by MediaRemote when Control Centre or an
    /// accessory asks for a specific size, so the full-size image is kept and
    /// redrawn on demand rather than resampled up front.
    private static func makeArtwork(_ data: Data) -> MPMediaItemArtwork? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        return MPMediaItemArtwork(boundsSize: image.size) { size in
            guard size != image.size else { return image }
            let scaled = NSImage(size: size)
            scaled.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: size))
            scaled.unlockFocus()
            return scaled
        }
    }

    // MARK: - Remote commands

    @MainActor
    private func registerRemoteCommands() {
        let centre = MPRemoteCommandCenter.shared()

        // Enable what we handle...
        centre.playCommand.isEnabled = true
        centre.pauseCommand.isEnabled = true
        centre.togglePlayPauseCommand.isEnabled = true
        centre.nextTrackCommand.isEnabled = true
        centre.previousTrackCommand.isEnabled = true
        centre.changePlaybackPositionCommand.isEnabled = true

        // ...and disable the rest, or Control Centre offers dead buttons.
        centre.stopCommand.isEnabled = false
        centre.seekForwardCommand.isEnabled = false
        centre.seekBackwardCommand.isEnabled = false
        centre.skipForwardCommand.isEnabled = false
        centre.skipBackwardCommand.isEnabled = false
        centre.changeRepeatModeCommand.isEnabled = false
        centre.changeShuffleModeCommand.isEnabled = false
        centre.changePlaybackRateCommand.isEnabled = false
        centre.ratingCommand.isEnabled = false
        centre.likeCommand.isEnabled = false
        centre.dislikeCommand.isEnabled = false
        centre.bookmarkCommand.isEnabled = false

        centre.playCommand.addTarget { [weak self] _ in
            self?.dispatch(.play)
            return .success
        }
        centre.pauseCommand.addTarget { [weak self] _ in
            self?.dispatch(.pause)
            return .success
        }
        // F8 arrives as NX_KEYTYPE_PLAY and is routed here, not to playCommand.
        centre.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.dispatch(.togglePlayPause)
            return .success
        }
        // F9 is NX_KEYTYPE_FAST, F7 is NX_KEYTYPE_REWIND.
        centre.nextTrackCommand.addTarget { [weak self] _ in
            self?.dispatch(.next)
            return .success
        }
        centre.previousTrackCommand.addTarget { [weak self] _ in
            self?.dispatch(.previous)
            return .success
        }
        centre.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self?.dispatch(.seek(event.positionTime))
            return .success
        }
    }

    private static func allCommands(of centre: MPRemoteCommandCenter) -> [MPRemoteCommand] {
        [
            centre.playCommand, centre.pauseCommand, centre.togglePlayPauseCommand,
            centre.stopCommand, centre.nextTrackCommand, centre.previousTrackCommand,
            centre.changePlaybackPositionCommand, centre.seekForwardCommand,
            centre.seekBackwardCommand, centre.skipForwardCommand, centre.skipBackwardCommand,
            centre.changeRepeatModeCommand, centre.changeShuffleModeCommand,
            centre.changePlaybackRateCommand, centre.ratingCommand, centre.likeCommand,
            centre.dislikeCommand, centre.bookmarkCommand,
        ]
    }

    /// Remote command handlers run on a MediaRemote-owned queue; menu items run on
    /// the main queue. The controller sees one queue either way.
    func dispatch(_ command: RemoteCommand) {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        guard let handler else { return }
        onMain { handler(command) }
    }

    // MARK: - Main queue helper

    func onMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
        }
    }
}

let kodaSystemLog = Logger(subsystem: "co.sistercreatives.koda", category: "system")
