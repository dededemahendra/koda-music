import SwiftUI
import KodaCore

/// Slim strip above the transport bar, shown only while a scan is running.
/// A scan has no reliable total until it finishes, so the bar is indeterminate and
/// the counts carry the detail.
struct ScanProgressView: View {
    let progress: ScanProgress

    private var headline: String {
        progress.finished ? "Library up to date" : "Scanning your library"
    }

    private var detail: String {
        kodaJoin([
            kodaCount(progress.filesSeen, "file found", "files found"),
            progress.filesImported > 0
                ? kodaCount(progress.filesImported, "file imported", "files imported")
                : nil
        ])
    }

    /// Shows the folder and file rather than the whole path, which is usually far
    /// too long for the space and least interesting at the front.
    private var currentName: String? {
        guard let path = progress.currentPath, !path.isEmpty else { return nil }
        let parts = path.split(separator: "/").suffix(2)
        return parts.joined(separator: "/")
    }

    var body: some View {
        HStack(spacing: 12) {
            if progress.finished {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 14, height: 14)
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .scaleEffect(0.6)
                    .frame(width: 14, height: 14)
            }

            Text(headline)
                .font(.kodaMedium)
                .foregroundStyle(Theme.textPrimary)

            Text(detail)
                .font(.kodaSmall)
                .foregroundStyle(Theme.textTertiary)
                .monospacedDigit()

            if let currentName {
                Text(currentName)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.gap)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(height: 34)
        .frame(maxWidth: .infinity)
        .background(Theme.elevated)
        .overlay(alignment: .top) { Hairline() }
    }
}

/// Error strip. `lastError` is owned by the model, so this only reports it.
struct ErrorBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: Theme.gap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Theme.warning)
            Text(message)
                .font(.kodaSmall)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(minHeight: 32)
        .frame(maxWidth: .infinity)
        .background(Theme.warning.opacity(0.10))
        .overlay(alignment: .top) { Hairline() }
    }
}
