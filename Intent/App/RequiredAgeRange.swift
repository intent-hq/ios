#if os(iOS)
@preconcurrency import DeclaredAgeRange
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
    private enum Threshold {
        static let teen = 13
        static let olderTeen = 16
        static let adult = 18
    }

    @Environment(\.requestAgeRange) private var requestAgeRange
    @Environment(\.scenePhase) private var scenePhase

    @MainActor private static let read = CoalescedRead()
    @MainActor private static var ageRange: AgeRangeService.AgeRange?

    func body(content: Content) -> some View {
        content.task(id: scenePhase) {
            guard scenePhase == .active, Self.ageRange == nil else { return }
            await Self.read.run(
                isCurrent: { Self.ageRange == nil },
                pass: { _ in await requestIfRequired() }
            )
        }
    }

    @concurrent
    private static func isRequired() async throws -> Bool {
        let service = AgeRangeService.shared
        guard try await service.isEligibleForAgeFeatures else { return false }
        return try await service.requiredRegulatoryFeatures.contains(.declaredAgeRangeRequired)
    }

    @MainActor
    private func requestIfRequired() async {
        do {
            guard try await Self.isRequired(), scenePhase == .active else { return }
            let response = try await requestAgeRange(
                ageGates: Threshold.teen, Threshold.olderTeen, Threshold.adult
            )
            if case let .sharing(range) = response {
                Self.ageRange = range
            }
        } catch {
            return
        }
    }
}
#endif
