import Observation
import UIKit

@Observable
final class VoiceModelStore {
    enum State: Equatable {
        case failed
        case installed
        case installing(Double)
        case notInstalled
    }

    static let shared = VoiceModelStore(transcriber: defaultTranscriber)

    private static var defaultTranscriber: any VoiceTranscribing {
        #if DEBUG
        if DemoMode.isEnabled { return DemoVoiceTranscriber() }
        #endif
        return NemotronTranscriber.shared
    }

    private(set) var state: State
    let transcriber: any VoiceTranscribing
    @ObservationIgnored private var installation: Task<Void, Never>?
    @ObservationIgnored private var unloadObservers: [any NSObjectProtocol] = []

    init(transcriber: any VoiceTranscribing) {
        self.transcriber = transcriber
        state = transcriber.isInstalled ? .installed : .notInstalled
        let unloadTriggers = [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification]
        unloadObservers = unloadTriggers.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { @Sendable _ in
                Task { await transcriber.unload() }
            }
        }
    }

    func install() {
        guard state == .notInstalled || state == .failed else { return }
        state = .installing(0)
        let previous = installation
        installation = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                try await transcriber.install { @Sendable [weak self] fraction in
                    Task { @MainActor in self?.report(fraction) }
                }
                guard !Task.isCancelled else { return }
                state = .installed
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.userInterface.error("Voice model install failed: \(error)")
                state = .failed
            }
        }
    }

    func cancelInstall() {
        guard case .installing = state else { return }
        installation?.cancel()
        state = .notInstalled
    }

    func uninstall() async {
        guard state == .installed else { return }
        do {
            try await transcriber.uninstall()
            state = .notInstalled
        } catch {
            AppLog.userInterface.error("Voice model removal failed: \(error)")
        }
    }

    private func report(_ fraction: Double) {
        guard case .installing(let current) = state, fraction > current else { return }
        state = .installing(fraction)
    }
}
