import SwiftUI

extension ConversationTranscriptView {
    @ViewBuilder
    func olderMessagesRow(proxy: ScrollViewProxy) -> some View {
        if viewModel.olderMessagesError != nil {
            Button("Couldn’t load earlier messages — Retry") {
                requestOlderMessages(proxy: proxy)
            }
            .buttonStyle(IntentContentButtonStyle())
            .font(.footnote)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("transcript.historyRetry")
        } else if !viewModel.hasOlderMessages, !viewModel.isLoading, viewModel.hasTranscriptContent {
            Text("Beginning of conversation")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("transcript.historyBeginning")
        }
    }

    func loadOlderMessagesIfNeeded(proxy: ScrollViewProxy) {
        guard lifecycle.isVisible else { return }
        guard ConversationTranscriptScrollPolicy.shouldLoadOlderMessages(
            isNearTop: scrollState.historyPaging.isNearTop,
            hasInitiallyScrolled: hasInitiallyScrolled,
            hasUserScrolled: scrollState.historyPaging.hasUserScrolled,
            isFollowing: isFollowing,
            canRequestPage: viewModel.hasOlderMessages && !viewModel.isLoadingOlderMessages && viewModel.olderMessagesError == nil
        ) else { return }
        requestOlderMessages(proxy: proxy)
    }

    private static let maxRestorationWaitIterations = 20

    private func requestOlderMessages(proxy: ScrollViewProxy) {
        guard scrollState.historyPaging.request == nil, viewModel.hasOlderMessages else { return }
        scrollState.historyPaging.request = Task { @MainActor in
            await viewModel.loadOlderMessages {
                preserveHistoryPosition()
            }
            guard !Task.isCancelled else { return }
            if scrollState.hasPendingViewportRestoration {
                restoreRetainedViewport(proxy: proxy)
            }
            var remainingChecks = Self.maxRestorationWaitIterations
            while scrollState.hasPendingViewportRestoration, remainingChecks > 0 {
                try? await Task.sleep(for: .seconds(Layout.initialScrollDelay))
                guard !Task.isCancelled else { return }
                remainingChecks -= 1
            }
            if scrollState.hasPendingViewportRestoration {
                scrollState.retireViewportRestoration()
            }
            scrollState.historyPaging.request = nil
            guard let geometry = scrollMomentumProxy.restingGeometry else { return }
            scrollState.historyPaging.isNearTop = ConversationTranscriptScrollPolicy.isNearHistoryTop(
                contentOffsetY: geometry.contentOffsetY,
                topInset: geometry.topInset,
                viewportHeight: geometry.containerHeight
            )
            loadOlderMessagesIfNeeded(proxy: proxy)
        }
    }

    private func preserveHistoryPosition() {
        guard lifecycle.isVisible, hasInitiallyScrolled, !isFollowing else { return }
        if let scrollView = scrollMomentumProxy.scrollView {
            guard !scrollView.isTracking, !scrollView.isDragging else { return }
            if scrollView.isDecelerating {
                scrollMomentumProxy.stopMomentum()
                scrollState.isUserScrollPhase = false
                scrollState.observeViewportGesture(isInteracting: false)
            }
        } else if isUserInteracting {
            return
        }
        scrollState.suspendViewport()
    }
}
