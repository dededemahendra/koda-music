import SwiftUI
import KodaCore

/// Where the sound goes. A Menu rather than a Picker: the stock picker draws an AppKit
/// bezel that cannot be brought down to this canvas.
///
/// There is no exclusive or hog mode here on purpose. A process that does not own a
/// device reads its hog-mode owner as -1 even while another application holds it, so
/// Koda cannot tell the truth about whether exclusive access is available and will not
/// offer a switch that might quietly do nothing.
struct OutputDeviceMenu: View {
    @EnvironmentObject private var model: AppModel
    @State private var hover = false

    var body: some View {
        Menu {
            // A tick drawn into the title, not a Label with an empty systemImage:
            // an empty symbol name renders as a blank gap in an AppKit menu.
            Button("\(model.outputDeviceUID == nil ? "\u{2713} " : "")System output") {
                model.selectOutputDevice(uid: nil)
            }
            if !model.outputDevices.isEmpty { Divider() }
            ForEach(model.outputDevices) { device in
                Button("\(model.outputDeviceUID == device.uid ? "\u{2713} " : "")\(device.name)") {
                    model.selectOutputDevice(uid: device.uid)
                }
            }
        } label: {
            Image(systemName: "hifispeaker")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.outputDeviceUID == nil
                                 ? (hover ? Theme.textPrimary : Theme.textSecondary)
                                 : Theme.accent)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 26, height: 26)
        .onHover { hover = $0 }
        .help("Output: \(model.currentOutputDeviceName)")
    }
}
