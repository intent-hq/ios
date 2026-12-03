import SwiftUI

struct CopyConfirmation: Equatable {
    static let duration: Duration = .seconds(2)

    private(set) var isShown = false
    private(set) var copyCount = 0

    mutating func show() {
        isShown = true
        copyCount += 1
    }

    mutating func hide() {
        isShown = false
    }
}

extension View {
    func hidesCopyConfirmation(_ confirmation: Binding<CopyConfirmation>) -> some View {
        task(id: confirmation.wrappedValue.copyCount) {
            guard confirmation.wrappedValue.isShown else { return }
            do { try await Task.sleep(for: CopyConfirmation.duration) } catch { return }
            confirmation.wrappedValue.hide()
        }
    }
}
