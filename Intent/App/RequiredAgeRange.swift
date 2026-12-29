#if os(iOS)
import DeclaredAgeRange
import SwiftUI

extension View {
    @ViewBuilder
    func requestRequiredAgeRange() -> some View {
        if #available(iOS 26.4, *) {
            modifier(RequiredAgeRange())
        } else {
            self
        }
    }
}

@available(iOS 26.4, *)
private struct RequiredAgeRange: ViewModifier {
    @Environment(\.requestAgeRange) private var requestAgeRange
    @Environment(\.scenePhase) private var scenePhase

    @MainActor private static let read = CoalescedRead()
    @MainActor private static var ageRange: AgeRangeService.AgeRange?

    func body(content: Content) -> some View {
        content.task(id: scenePhase) {
            guard scenePhase == .active, Self.ageRange == nil else { return }
            await Self.read.run(isCurrent: { Self.ageRange == nil }) { _ in
                await requestIfRequired()
            }
        }
    }

    @MainActor
    private func requestIfRequired() async {
        do {
            let service = AgeRangeService.shared
            guard try await service.isEligibleForAgeFeatures,
                  try await service.requiredRegulatoryFeatures.contains(.declaredAgeRangeRequired),
                  scenePhase == .active else { return }
            if case let .sharing(range) = try await requestAgeRange(ageGates: 13, 16, 18) {
                Self.ageRange = range
            }
        } catch {
            return
        }
    }
}
#endif
