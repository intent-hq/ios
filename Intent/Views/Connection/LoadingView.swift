import SwiftUI

struct LoadingView: View {
    @Environment(AppCoordinator.self) var coordinator

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .task {
                do {
                    try await LaunchPhaseTimeline.delay(for: Constants.Loading.phaseDuration)
                } catch {
                    return
                }
                coordinator.onLoadComplete()
            }
    }
}

// MARK: - Intent Logo Shape

nonisolated struct IntentLogo: Shape {
    private typealias Metrics = Constants.IntentLogo

    private static let artwork = Path(svgPathData: """
    M12 15.82L12 23.76\
    M4.44 21L8.35 16.35C10.16 14.95 8.51 12.12 6.4 12.99L0.42 14.04\
    M1.82 6.12L7.08 9.16C8.77 10.73 11.31 8.6 10.06 6.66L7.98 0.95\
    M16.02 0.95L13.94 6.66C12.69 8.6 15.23 10.73 16.92 9.16L22.18 6.12\
    M23.58 14.04L17.6 12.99C15.49 12.12 13.84 14.95 15.65 16.35L19.56 21
    """)

    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / Metrics.viewBoxSize
        let scaleY = rect.height / Metrics.viewBoxSize
        return Self.artwork
            .strokedPath(StrokeStyle(lineWidth: Metrics.strokeWidth, lineCap: .butt, lineJoin: .round))
            .applying(CGAffineTransform(scaleX: scaleX, y: scaleY))
    }
}

#Preview("Loading") {
    ZStack {
        SplashArtView()
        LoadingView()
    }
    .environment(BackendSessionRegistry.shared.makePairingSession().makeCoordinator())
}

#Preview("Loading - Dark") {
    ZStack {
        SplashArtView()
        LoadingView()
    }
    .environment(BackendSessionRegistry.shared.makePairingSession().makeCoordinator())
    .preferredColorScheme(.dark)
}
