import Foundation

public enum ReplayGainMode: String, CaseIterable, Codable, Sendable {
    case off, track, album

    public var displayName: String {
        switch self {
        case .off:   return "Off"
        case .track: return "Track"
        case .album: return "Album"
        }
    }
}

/// Everything on the settings window that changes how audio is produced.
///
/// Persisted as JSON so a new field defaults rather than breaking an old file.
public struct AudioSettings: Codable, Equatable, Sendable {
    public var replayGainMode: ReplayGainMode = .off
    /// Added on top of whatever the tag says, in dB.
    public var preampDB: Double = 0
    /// Pull the gain down far enough that the stored peak cannot exceed full scale.
    public var preventClipping: Bool = true
    /// Retune the output device to each track's own rate. Costs a brief gap per track;
    /// see the copy in SettingsView.
    public var followTrackSampleRate: Bool = false

    public init() {}
}

/// The gain to hand the engine for one track, in dB, or nil for unity.
///
/// Rules, in order:
/// - Mode off: unity. The preamp is a ReplayGain control and does not apply without it.
/// - No tag for the chosen mode: unity. A missing tag is not a gain of zero, and adding
///   a preamp to an untagged file would make it louder than every tagged one.
/// - Album mode with no album tag falls back to the track tag, which is what every other
///   player does and is honest: it is still the figure the tagger measured.
/// - Clipping prevention caps the result at the headroom the stored peak leaves. It only
///   ever lowers the gain, never raises it.
public func kodaPlaybackGainDB(settings: AudioSettings,
                               trackGain: Double?, trackPeak: Double?,
                               albumGain: Double?, albumPeak: Double?) -> Double? {
    guard settings.replayGainMode != .off else { return nil }

    let base: Double?
    let peak: Double?
    switch settings.replayGainMode {
    case .off:
        return nil
    case .track:
        base = trackGain
        peak = trackPeak
    case .album:
        base = albumGain ?? trackGain
        peak = albumGain != nil ? (albumPeak ?? trackPeak) : trackPeak
    }

    guard let base, base.isFinite else { return nil }
    var gain = base + settings.preampDB

    if settings.preventClipping, let peak, peak > 0, peak.isFinite {
        let headroomDB = -20 * log10(peak)
        gain = min(gain, headroomDB)
    }
    return gain
}
