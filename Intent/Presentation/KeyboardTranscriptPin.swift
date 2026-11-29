import SwiftUI

enum KeyboardTranscriptPin {
    static let storageKey = "conversation.keepsChatInPlaceWhileTyping"
}

struct KeepsTranscriptInPlace: ViewModifier {
    let isAvailable: Bool
    let keyboardVisible: Bool
    @AppStorage(KeyboardTranscriptPin.storageKey) private var isEnabled = false
    @State private var restingHeight: CGFloat?

    func body(content: Content) -> some View {
        content
            .frame(height: pinnedHeight, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(BottomEdgeClip())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if !keyboardVisible { restingHeight = height }
            }
    }

    private var pinnedHeight: CGFloat? {
        guard isEnabled, isAvailable, keyboardVisible else { return nil }
        return restingHeight
    }
}

private struct BottomEdgeClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(
            x: rect.minX - rect.width,
            y: rect.minY - rect.height,
            width: rect.width * 3,
            height: rect.height * 2
        ))
    }
}
