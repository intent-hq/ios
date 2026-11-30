import SwiftUI

extension ConversationTranscriptView {
    var transcriptDemoReport: String {
        var follow = ConversationTranscriptScrollPolicy.forcedFollowLandingSummary(
            outcome: scrollState.lastForcedFollowOutcome,
            corrections: scrollState.lastForcedFollowCorrections,
            endRecovery: unrealizedEndRecoveryDemoReport.summary
        )
        if scrollState.lastForcedFollowOutcome == nil { follow += " " + unrealizedEndRecoveryDemoReport.summary }
        let entry = scrollState.entryViewportPreserved ? "preserved" : (hasInitiallyScrolled ? "positioned" : "pending")
        return follow + " entry=\(entry) metadataReady=\(viewModel.isEntryScrollReady)"
            + " forcedRequested=\(scrollState.hasRequestedForcedFollow) followActive=\(isFollowing)"
            + " forcedRequests=\(scrollState.forcedFollowRequestCount)"
            + " phase=\(isUserInteracting ? "gesture" : "idle")"
            + " workspace=\(viewModel.store.workspaceId ?? "pending")"
            + " historyCount=\(viewModel.filteredMessages.count) historyLoading=\(viewModel.isLoadingOlderMessages) olderAvailable=\(viewModel.hasOlderMessages)"
    }

    var unrealizedEndRecoveryDemoReport: ConversationTranscriptScrollPolicy.UnrealizedEndRecoveryReport {
        scrollState.lastUnrealizedEndRecoveryReport
            ?? ConversationTranscriptScrollPolicy.unrealizedEndRecoveryReport(
                outcome: nil,
                corrections: scrollState.unrealizedEndRecoveryCorrections,
                episodes: scrollState.unrealizedEndRecoveryEpisodes,
                endRealized: lifecycle.isEndRealized,
                cancelled: false
            )
    }
}

extension View {
    @ViewBuilder
    func demoStartupGestureProbe(scrollState: ConversationTranscriptScrollState) -> some View {
        #if DEBUG
        if DemoMode.isEnabled, DemoFixtures.usesStartupTranscript || DemoFixtures.usesHistoryPages {
            overlay(alignment: .topLeading) {
                TranscriptGestureProbe(scrollState: scrollState)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func demoAccessibilityValue(_ value: @autoclosure () -> String) -> some View {
        #if DEBUG
        if DemoMode.isEnabled {
            accessibilityValue(value())
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct TranscriptGestureProbe: UIViewRepresentable {
    let scrollState: ConversationTranscriptScrollState

    func makeUIView(context _: Context) -> TranscriptGestureAccessibilityView {
        let view = TranscriptGestureAccessibilityView()
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "transcript.gestureState"
        view.accessibilityLabel = "Transcript gesture state"
        view.isUserInteractionEnabled = false
        view.scrollState = scrollState
        return view
    }

    func updateUIView(_ view: TranscriptGestureAccessibilityView, context _: Context) {
        view.scrollState = scrollState
    }

    static func dismantleUIView(_ view: TranscriptGestureAccessibilityView, coordinator _: Void) {
        view.scrollState = nil
    }
}
