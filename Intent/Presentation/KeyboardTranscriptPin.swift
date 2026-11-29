import SwiftUI

enum KeyboardTranscriptPin {
    static let storageKey = "conversation.keepsChatInPlaceWhileTyping"
}

struct KeepsTranscriptInPlace: ViewModifier {
    let isAvailable: Bool
    let keyboardOverlap: CGFloat
    @AppStorage(KeyboardTranscriptPin.storageKey) private var isEnabled = false
    @State private var slotHeight: CGFloat = 0
    @State private var restingHeight: CGFloat?

    private struct Probe: Equatable {
        let slotHeight: CGFloat
        let keyboardOverlap: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .frame(height: pinnedHeight, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(BottomEdgeClip())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { slotHeight = $0 }
            .onChange(of: Probe(slotHeight: slotHeight, keyboardOverlap: keyboardOverlap), initial: true) { _, probe in
                if probe.keyboardOverlap < 1 { restingHeight = probe.slotHeight }
            }
    }

    private var pinnedHeight: CGFloat? {
        guard isEnabled, isAvailable, keyboardOverlap >= 1 else { return nil }
        return restingHeight
    }
}

private struct BottomEdgeClip: Shape {
    func path(in rect: CGRect) -> Path {
        let outer = rect.insetBy(dx: -rect.width, dy: -rect.height)
        return Path(CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: rect.maxY - outer.minY))
    }
}
