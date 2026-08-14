import SwiftUI

/// Back/forward history and the search field. Sits above the content area only —
/// the sidebar runs full height beside it, as in the design.
struct TopBarView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: Navigator
    @FocusState.Binding var searchFocused: Bool

    var body: some View {
        HStack(spacing: Theme.gap) {
            IconButton(symbol: "chevron.left", size: 11,
                       enabled: nav.canGoBack, filled: true, help: "Back") {
                nav.goBack()
            }
            IconButton(symbol: "chevron.right", size: 11,
                       enabled: nav.canGoForward, filled: true, help: "Forward") {
                nav.goForward()
            }

            SearchField(text: $model.searchQuery, focused: $searchFocused)
                .frame(width: 260)

            // The empty right-hand end of the top bar is the other half of the window's
            // drag handle. Everything to its left is a control and must not move the window.
            WindowDragArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(height: Theme.topBarHeight)
    }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState.Binding var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(focused ? Theme.textPrimary : Theme.textTertiary)

            // .plain is required: the automatic style draws an AppKit bezel that
            // cannot be themed down to the canvas colour.
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.kodaBody)
                .foregroundStyle(Theme.textPrimary)
                .focused($focused)
                // NSTextField's built-in cancel clears the text and keeps first responder,
                // which leaves an invisible empty query owning the keyboard.
                .onKeyPress(.escape) {
                    text = ""
                    focused = false
                    return .handled
                }

            if !text.isEmpty {
                Button {
                    text = ""
                    focused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, Theme.gap)
        .frame(height: 28)
        .background(
            Capsule()
                .fill(Theme.control)
                .overlay(
                    Capsule().strokeBorder(
                        focused ? Theme.accent.opacity(0.7) : Color.clear, lineWidth: 1
                    )
                )
        )
        .animation(Theme.hoverFade, value: focused)
    }
}
