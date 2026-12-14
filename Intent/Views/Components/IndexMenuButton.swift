import SwiftUI

struct IndexMenuButton: View {
    let isOpen: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Layout {
        static let cornerRadius: CGFloat = 20
        static let iconSize: CGFloat = 24
        static let ellipsisRotation = 90.0
        static let swapRotation = 90.0
        static let hiddenScale = 0.6
        static let shadowRadius: CGFloat = 20
        static let shadowOffset: CGFloat = 10
        static let shadowOpacity = 0.08
    }

    private let layout = AssistantLauncherLayout.current
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Layout.cornerRadius, style: .circular) }

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(.more)
                    .resizable()
                    .scaledToFit()
                    .rotationEffect(.degrees(Layout.ellipsisRotation + (isOpen && !reduceMotion ? Layout.swapRotation : 0)))
                    .scaleEffect(isOpen && !reduceMotion ? Layout.hiddenScale : 1)
                    .opacity(isOpen ? 0 : 1)
                    .foregroundStyle(Theme.foreground(for: colorScheme))
                Image(.close)
                    .resizable()
                    .scaledToFit()
                    .rotationEffect(.degrees(isOpen || reduceMotion ? 0 : -Layout.swapRotation))
                    .scaleEffect(isOpen || reduceMotion ? 1 : Layout.hiddenScale)
                    .opacity(isOpen ? 1 : 0)
                    .foregroundStyle(.black)
            }
            .frame(width: Layout.iconSize, height: Layout.iconSize)
            .accessibilityHidden(true)
            .frame(width: layout.closeSize, height: layout.closeSize)
            .background(surface, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(IntentContentButtonStyle())
        .shadow(color: .black.opacity(isOpen ? 0 : Layout.shadowOpacity), radius: Layout.shadowRadius, y: Layout.shadowOffset)
        .accessibilityLabel(isOpen ? "Close Intent menu" : "Intent menu")
        .accessibilityIdentifier(isOpen ? "intent.menu.close" : "intent.menu.open")
        .keepsReadOnlyPillAbove()
        .padding(.horizontal, layout.horizontalInset)
    }

    private var surface: Color {
        if isOpen { return Color(.assistantAccent) }
        return colorScheme == .dark
            ? Constants.Conversation.Design.Palette.raisedSurface(for: colorScheme)
            : Constants.WorkspaceList.controlSurface(for: colorScheme)
    }
}
