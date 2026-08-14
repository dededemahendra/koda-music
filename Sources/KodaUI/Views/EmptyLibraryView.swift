import SwiftUI

/// First run: no folders configured yet. One thing to read, one thing to do.
struct EmptyLibraryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var choosing = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            VStack(spacing: 18) {
                Image(systemName: "waveform")
                    .font(.system(size: 40, weight: .ultraLight))
                    .foregroundStyle(Theme.accent)

                VStack(spacing: 10) {
                    Text("Koda Music")
                        .font(.kodaDisplay)
                        .foregroundStyle(Theme.textPrimary)

                    Text("A local music player for your own files. Point Koda at a folder and it reads the tags, artwork and format of everything inside, then plays it back gaplessly at the original quality.")
                        .font(.kodaBody)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 460)
                }

                PillButton(title: "Choose Folder…", symbol: "folder", prominent: true) {
                    guard !choosing else { return }
                    choosing = true
                    Task {
                        await model.chooseFolder()
                        choosing = false
                    }
                }
                .padding(.top, 4)

                Text("FLAC · ALAC · MP3 · AAC · WAV · AIFF")
                    .font(.kodaLabel)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 2)

                if let error = model.lastError {
                    Text(error)
                        .font(.kodaSmall)
                        .foregroundStyle(Theme.warning)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                        .padding(.top, 6)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
        .background(Theme.canvas)
    }
}
