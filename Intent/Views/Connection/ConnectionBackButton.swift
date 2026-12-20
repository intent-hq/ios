import SwiftUI

struct ConnectionBackButton: View {
    let action: () -> Void

    static func topPadding(for topSafeArea: CGFloat) -> CGFloat {
        max(0, Constants.ConnectionSheet.inset - max(0, topSafeArea))
    }

    var body: some View {
        IntentIconButton(icon: .arrowLeft, label: "Back to Home", action: action)
            .accessibilityHint("Return to your saved machines without removing this connection.")
    }
}

extension View {
    func connectionBackButtonInset(
        isVisible: Bool,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        modifier(ConnectionBackButtonInsetModifier(
            isVisible: isVisible,
            accessibilityIdentifier: accessibilityIdentifier,
            action: action
        ))
    }
}

private struct ConnectionBackButtonInsetModifier: ViewModifier {
    let isVisible: Bool
    let accessibilityIdentifier: String
    let action: () -> Void
    @State private var topSafeArea: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
                if isVisible {
                    ConnectionBackButton(action: action)
                        .accessibilityIdentifier(accessibilityIdentifier)
                        .padding(.horizontal, Constants.ConnectionSheet.inset)
                        .padding(.top, ConnectionBackButton.topPadding(for: topSafeArea))
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topSafeArea = $0 }
    }
}
