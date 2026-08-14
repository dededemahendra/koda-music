import SwiftUI

/// Page heading: title, a quiet count beside it, and optional trailing controls.
struct ContentHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.gap) {
            Text(title)
                .font(.kodaHeading)
                .foregroundStyle(Theme.textPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.kodaSmall)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: Theme.gap)
            trailing()
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 12)
    }
}

extension ContentHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}

extension ContentHeader {
    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }
}

/// Smaller heading used inside a page to separate sections.
struct SectionHeader: View {
    let title: String
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.gap) {
            Text(title)
                .font(.kodaSubhead)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: Theme.gap)
            if let actionLabel, let action {
                TextButton(actionLabel, action: action)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 12)
    }
}

/// Quiet text button that brightens on hover. No border, no background.
struct TextButton: View {
    let label: String
    let action: () -> Void
    @State private var hover = false

    init(_ label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.kodaMedium)
                .foregroundStyle(hover ? Theme.textPrimary : Theme.textSecondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.hoverFade, value: hover)
    }
}

/// Pill button. `prominent` is the white primary used for Play; the plain variant
/// is the translucent secondary used for Shuffle and Choose Folder.
struct PillButton: View {
    let title: String
    var symbol: String?
    var prominent: Bool = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.gapTight) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                }
                Text(title).font(.kodaMedium)
            }
            .foregroundStyle(prominent ? Color.black : (hover ? Theme.textPrimary : Theme.textSecondary))
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(
                Capsule().fill(
                    prominent
                        ? Color.white.opacity(hover ? 0.88 : 1)
                        : (hover ? Theme.controlHover : Theme.control)
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.hoverFade, value: hover)
    }
}

/// Round icon button used in the top bar, transport bar and panel headers.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 12
    var active: Bool = false
    var enabled: Bool = true
    var filled: Bool = false
    var help: String?
    let action: () -> Void
    @State private var hover = false

    private var tint: Color {
        if !enabled { return Theme.textTertiary.opacity(0.45) }
        if active { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background {
                    if filled {
                        Circle().fill(hover && enabled ? Theme.controlHover : Theme.control)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hover = $0 }
        .animation(Theme.hoverFade, value: hover)
        .help(help ?? "")
    }
}

/// Centred message with an optional call to action. Used for empty searches, empty
/// albums and anything else with nothing to show.
struct EmptyStateView: View {
    let symbol: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text(title)
                .font(.kodaTitle)
                .foregroundStyle(Theme.textPrimary)
            if let message {
                Text(message)
                    .font(.kodaBody)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
            if let actionTitle, let action {
                PillButton(title: actionTitle, action: action)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 40)
    }
}

/// A hairline rule. Named so no view has to remember the 0.5pt convention.
struct Hairline: View {
    var vertical: Bool = false
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
    }
}
