import SwiftUI
import UIKit

enum KeyboardTranscriptPin {
    static let storageKey = "conversation.keepsChatInPlaceWhileTyping"
    static let layoutLeadTime: TimeInterval = 0.5
}

struct KeepsTranscriptInPlace: ViewModifier {
    let isAvailable: Bool
    @AppStorage(KeyboardTranscriptPin.storageKey) private var isEnabled = false
    @State private var keyboard = KeyboardState.hidden(RestingHeight())

    private struct RestingHeight: Equatable {
        var height: CGFloat?
        var previous: CGFloat?
        var changedAt: TimeInterval = 0
    }

    private enum KeyboardState: Equatable {
        case hidden(RestingHeight)
        case shown(pinnedHeight: CGFloat?)
    }

    func body(content: Content) -> some View {
        content
            .frame(height: pinnedHeight, alignment: .top)
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
            .clipShape(BottomEdgeClip())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { old, new in
                guard case .hidden = keyboard else { return }
                keyboard = .hidden(RestingHeight(height: new, previous: old, changedAt: ProcessInfo.processInfo.systemUptime))
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                guard case .hidden(let resting) = keyboard else { return }
                keyboard = .shown(pinnedHeight: heightBeforeKeyboard(resting))
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboard = .hidden(RestingHeight())
            }
    }

    private func heightBeforeKeyboard(_ resting: RestingHeight) -> CGFloat? {
        let elapsed = ProcessInfo.processInfo.systemUptime - resting.changedAt
        if elapsed < KeyboardTranscriptPin.layoutLeadTime,
           let previous = resting.previous, let height = resting.height, previous > height {
            return previous
        }
        return resting.height
    }

    private var pinnedHeight: CGFloat? {
        guard isEnabled, isAvailable, case .shown(let height) = keyboard else { return nil }
        return height
    }
}

private struct BottomEdgeClip: Shape {
    func path(in rect: CGRect) -> Path {
        let outer = rect.insetBy(dx: -rect.width, dy: -rect.height)
        return Path(CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: rect.maxY - outer.minY))
    }
}
