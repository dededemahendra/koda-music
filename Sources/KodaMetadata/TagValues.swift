import Foundation

/// Parsers for the handful of tag values that are not plain strings. Every one of them
/// has to cope with whatever a tagger felt like writing, so they are deliberately lenient.
enum TagValues {

    /// "3/11" or "3" into (3, 11). Also copes with "03/11" and stray whitespace.
    static func trackPair(_ s: String?) -> (number: Int?, total: Int?) {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return (nil, nil) }
        let parts = s.split(separator: "/", maxSplits: 1)
        let number = parts.first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let total = parts.count > 1
            ? Int(parts[1].trimmingCharacters(in: .whitespaces))
            : nil
        return (number, total.flatMap { $0 > 0 ? $0 : nil })
    }

    /// The year out of anything a date tag might hold: "2019", "2018-05-01",
    /// "2018-05-01T00:00:00Z", "05/2018". The first run of four digits wins.
    static func year(_ s: String?) -> Int? {
        guard let s else { return nil }
        var run = 0
        var value = 0
        for ch in s.utf8 {
            if ch >= UInt8(ascii: "0"), ch <= UInt8(ascii: "9") {
                value = value * 10 + Int(ch - UInt8(ascii: "0"))
                run += 1
                if run == 4 { return value }
            } else {
                run = 0
                value = 0
            }
        }
        return nil
    }

    /// ReplayGain gain, "-6.42 dB" into -6.42. Also accepts "+3.20 dB", "-6.42dB" and a
    /// bare number. Peak values ("0.988") come through the same routine.
    static func gain(_ s: String?) -> Double? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        if let r = t.range(of: "db", options: [.caseInsensitive, .backwards]) {
            t = String(t[t.startIndex..<r.lowerBound])
        }
        t = t.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("+") { t.removeFirst() }
        guard let value = Double(t), value.isFinite else { return nil }
        return value
    }

    /// True when `name` is the ReplayGain track gain tag under any of the spellings taggers
    /// use: a Vorbis comment key, an ID3 TXXX description, or an iTunes freeform atom name
    /// such as "com.apple.iTunes/replaygain_track_gain".
    static func isTrackGain(_ name: String) -> Bool { matches(name, "replaygain_track_gain") }
    static func isTrackPeak(_ name: String) -> Bool { matches(name, "replaygain_track_peak") }
    static func isAlbumGain(_ name: String) -> Bool { matches(name, "replaygain_album_gain") }
    static func isAlbumPeak(_ name: String) -> Bool { matches(name, "replaygain_album_peak") }

    private static func matches(_ name: String, _ tag: String) -> Bool {
        let lower = name.lowercased()
        if lower == tag { return true }
        // Freeform tags carry a reverse-DNS namespace in front of the name. AVFoundation
        // joins the two with a dot ("com.apple.iTunes.replaygain_track_gain"); other writers
        // use a slash or a colon.
        return lower.hasSuffix("." + tag) || lower.hasSuffix("/" + tag) || lower.hasSuffix(":" + tag)
    }
}
