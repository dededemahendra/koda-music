import Foundation
import AVFoundation

/// One contiguous run of output-bus frames belonging to a single track.
struct ScheduledSegment {
    let trackID: Int
    /// Where this run starts on the player node's monotonic frame counter.
    let startPlayerFrame: AVAudioFramePosition
    /// Length in OUTPUT-bus frames, not file frames.
    let frameCount: AVAudioFramePosition
    /// Position within the track that the first frame of this run represents.
    let startTrackSeconds: Double
}

/// Maps `AVAudioPlayerNode.playerTime.sampleTime` onto (track, seconds into track).
///
/// The probe established that `sampleTime` is a single monotonic count of frames the
/// node has rendered since `play()`, expressed in the node's OUTPUT bus rate. It does
/// not reset at a track change and it knows nothing about which file it came from, so
/// the only way to derive a per-track position is to keep an explicit table of every
/// item scheduled. `stop()` resets the counter to zero, which invalidates the whole
/// table — hence `resetAfterStop()`.
final class SegmentTimeline {
    private(set) var segments: [ScheduledSegment] = []
    /// Total frames handed to the node so far, i.e. where the next item will start.
    private(set) var scheduledEndFrame: AVAudioFramePosition = 0

    /// The player node's output bus rate. Seconds are rate-invariant, frames are not.
    let rate: Double

    init(rate: Double) { self.rate = rate }

    func append(trackID: Int, frameCount: AVAudioFramePosition, startTrackSeconds: Double) {
        segments.append(ScheduledSegment(trackID: trackID,
                                         startPlayerFrame: scheduledEndFrame,
                                         frameCount: frameCount,
                                         startTrackSeconds: startTrackSeconds))
        scheduledEndFrame += frameCount
    }

    /// `AVAudioPlayerNode.stop()` resets `playerTime` to zero, so the table must reset too.
    func resetAfterStop() {
        segments.removeAll(keepingCapacity: true)
        scheduledEndFrame = 0
    }

    /// Drop segments that finished more than five seconds ago so the table stays small.
    func prune(before frame: AVAudioFramePosition) {
        let cutoff = frame - AVAudioFramePosition(rate * 5)
        guard cutoff > 0 else { return }
        segments.removeAll { $0.startPlayerFrame + $0.frameCount < cutoff }
    }

    func locate(_ playerFrame: AVAudioFramePosition) -> (trackID: Int, seconds: Double)? {
        for segment in segments.reversed() where playerFrame >= segment.startPlayerFrame {
            let into = min(playerFrame - segment.startPlayerFrame, segment.frameCount)
            return (segment.trackID, segment.startTrackSeconds + Double(into) / rate)
        }
        return nil
    }
}
