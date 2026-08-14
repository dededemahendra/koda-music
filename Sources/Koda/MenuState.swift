import Combine
import SwiftUI

import KodaCore
import KodaUI

/// The slice of the model the menu bar cares about.
///
/// `Commands` cannot observe `AppModel` directly: `currentTime` publishes several times a
/// second while a track plays, and every one of those rebuilds the whole main menu. A menu
/// being torn down and rebuilt under AppKit is what makes its key equivalents miss. This
/// republishes only the four values the menu titles actually read, so the menu is rebuilt
/// when the transport changes and at no other time.
@MainActor
final class MenuState: ObservableObject {
    @Published private(set) var playbackState: PlaybackState = .stopped
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var hasLibrary = false

    private var cancellables: Set<AnyCancellable> = []

    /// Idempotent — the view that calls this is rebuilt whenever the scene is.
    func follow(_ model: AppModel) {
        guard cancellables.isEmpty else { return }

        model.$playbackState
            .removeDuplicates()
            .sink { [weak self] in self?.playbackState = $0 }
            .store(in: &cancellables)

        model.$repeatMode
            .removeDuplicates()
            .sink { [weak self] in self?.repeatMode = $0 }
            .store(in: &cancellables)

        model.$shuffleEnabled
            .removeDuplicates()
            .sink { [weak self] in self?.shuffleEnabled = $0 }
            .store(in: &cancellables)

        model.$libraryFolders
            .map { !$0.isEmpty }
            .removeDuplicates()
            .sink { [weak self] in self?.hasLibrary = $0 }
            .store(in: &cancellables)
    }
}
