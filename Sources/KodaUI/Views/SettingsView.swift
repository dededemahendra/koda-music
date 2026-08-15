import SwiftUI
import KodaCore

/// The ⌘, window. Dark like everything else, and plain-spoken about what each option
/// costs, because two of the three have a real trade-off.
public struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionGap) {
                replayGain
                soundQuality
                output
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460, height: 460)
        .background(Theme.canvas)
        .preferredColorScheme(.dark)
    }

    // MARK: ReplayGain

    private var replayGain: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            heading("Volume levelling",
                    "ReplayGain figures written into your files by a tagger. Koda never "
                    + "guesses one that is not there.")

            Picker("", selection: $model.audioSettings.replayGainMode) {
                ForEach(ReplayGainMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(model.audioSettings.replayGainMode == .album
                 ? "Album keeps the loud and quiet tracks of a record in the same "
                   + "relationship they were mastered in. A file with no album figure "
                   + "falls back to its track figure."
                 : model.audioSettings.replayGainMode == .track
                   ? "Track brings every song to the same loudness, which suits a shuffled "
                     + "queue and flattens a record that was mastered with dynamics."
                   : "Files play at the level they were encoded at.")
                .font(.kodaSmall)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if model.audioSettings.replayGainMode != .off {
                HStack(spacing: Theme.gap) {
                    Text("Preamp")
                        .font(.kodaBody)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 66, alignment: .leading)
                    Slider(value: $model.audioSettings.preampDB, in: -12...12, step: 0.5)
                    Text(String(format: "%+.1f dB", model.audioSettings.preampDB))
                        .font(.kodaNumeric)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 62, alignment: .trailing)
                }

                Toggle(isOn: $model.audioSettings.preventClipping) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Prevent clipping").font(.kodaBody)
                        Text("Lowers the gain when the file's stored peak says it would "
                             + "otherwise exceed full scale. It never raises it.")
                            .font(.kodaSmall)
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
            }
        }
    }

    // MARK: Sound quality

    private var soundQuality: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            heading("Sound quality", nil)

            Toggle(isOn: $model.audioSettings.followTrackSampleRate) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow each track's sample rate").font(.kodaBody)
                    Text("Retunes the output device to the file's own rate instead of "
                         + "converting. Changing a device's rate stops the audio engine, "
                         + "so expect a brief gap whenever the rate changes between "
                         + "tracks. Left off, Koda converts at a measured 146.9 dB "
                         + "signal-to-noise, which you will not hear.")
                        .font(.kodaSmall)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
        }
    }

    // MARK: Output

    private var output: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            heading("Output", nil)

            Picker("", selection: Binding(
                get: { model.outputDeviceUID ?? "" },
                set: { model.selectOutputDevice(uid: $0.isEmpty ? nil : $0) }
            )) {
                Text("System output").tag("")
                ForEach(model.outputDevices) { device in
                    Text(device.name).tag(device.uid)
                }
            }
            .labelsHidden()

            Text("Koda does not take exclusive control of an output device. A process "
                 + "that does not already own a device is told its exclusive owner is "
                 + "\u{2212}1 even while another app holds it, so Koda cannot tell you "
                 + "whether exclusive access is really in force and will not pretend to.")
                .font(.kodaSmall)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heading(_ title: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.kodaSubhead)
                .foregroundStyle(Theme.textPrimary)
            if let note {
                Text(note)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
