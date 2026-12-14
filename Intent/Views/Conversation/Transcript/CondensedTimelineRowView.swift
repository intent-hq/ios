import SwiftUI

struct CondensedTimelineRowView: View {
    let item: CondensedTimelineItem
    let viewModel: ConversationViewModel
    let onNavigateToNote: (String, String, String) -> Void
    let onNavigateToAgent: (String, String, String) -> Void
    let onLayoutChange: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.collapseIntermediateOutput) private var collapseIntermediateOutput
    @Environment(\.transcriptDisclosureState) private var itemDisclosureState

    private var replyDisclosure = TranscriptDisclosure()

    private typealias Design = Constants.Conversation.Design

    private static let millisecondsPerSecond: TimeInterval = 1000

    var body: some View {
        switch item {
        case .request(let request):
            renderedMessage(request.message)
        case .reply(let reply):
            replyView(reply)
        case .updates(let updates):
            CondensedUpdatesRowView(
                item: updates,
                viewModel: viewModel,
                onNavigateToNote: onNavigateToNote,
                onNavigateToAgent: onNavigateToAgent,
                onLayoutChange: onLayoutChange
            )
        case .notice(let notice):
            noticeView(notice)
        }
    }

    @ViewBuilder
    private func replyView(_ reply: CondensedReplyItem) -> some View {
        let replyFold = collapseIntermediateOutput ? TurnFold.deriveCondensedReply(reply) : nil
        let isReplyFoldExpanded = replyDisclosure.binding(for: .turnFold)
        let showOmitted = replyFold == nil || isReplyFoldExpanded.wrappedValue
        let summaryDuration = reply.workSummary?.durationMs.map { TimeInterval($0) / Self.millisecondsPerSecond }
        VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
            if let trigger = reply.surfacedTrigger {
                surfacedTriggerHeader(trigger)
            }
            if let replyFold {
                TurnFoldRow(fold: replyFold, isExpanded: isReplyFoldExpanded, onLayoutChange: onLayoutChange)
            }
            if showOmitted {
                replyOmittedSections(reply)
            }
            ForEach(Array(reply.messages.enumerated()), id: \.element.id) { index, message in
                if showOmitted || replyFold?.hidden.contains(index) == false {
                    renderedMessage(
                        message,
                        fallbackTurnDuration: reply.messages.count == 1 ? summaryDuration : nil
                    )
                    .environment(\.collapseIntermediateOutput, replyFold == nil ? collapseIntermediateOutput : false)
                }
            }
        }
    }

    @ViewBuilder
    private func replyOmittedSections(_ reply: CondensedReplyItem) -> some View {
        if let omittedMessages = reply.omittedMessages {
            omittedRangeSection(
                range: omittedMessages,
                title: omittedMessages.messageCount == 1
                    ? "1 earlier message"
                    : "\(omittedMessages.messageCount) earlier messages",
                identifier: "condensed.omittedMessages.\(reply.id)"
            )
        }
        if let omittedActivity = reply.omittedActivity {
            omittedRangeSection(
                range: omittedActivity,
                title: omittedActivity.messageCount == 1
                    ? "1 earlier activity step"
                    : "\(omittedActivity.messageCount) earlier activity steps",
                identifier: "condensed.omittedActivity.\(reply.id)"
            )
        }
    }

    private func surfacedTriggerHeader(_ trigger: CondensedUpdateHeader) -> some View {
        HStack(spacing: Design.Transcript.toolLabelSpacing) {
            Text(trigger.sender.label)
                .interFont(Constants.Typography.subtextXXS.withFace(.medium))
            if let preview = trigger.preview, !preview.isEmpty {
                Text(preview)
                    .interFont(Constants.Typography.subtextXXS)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
    }

    private func omittedRangeSection(range: CondensedOmittedRange, title: String, identifier: String) -> some View {
        let controller = viewModel.condensedController
        let isExpanded = controller.expandedRangeKeys.contains(range.rangeKey)
        let messagesState = controller.groupMessagesByKey[range.rangeKey]
        return VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
            omittedRangeButton(range: range, title: title, isExpanded: isExpanded, identifier: identifier)
            if isExpanded {
                CondensedRangeMessagesList(
                    startSeq: range.startSeq,
                    endSeq: range.endSeq,
                    state: messagesState,
                    viewModel: viewModel,
                    onNavigateToNote: onNavigateToNote,
                    onNavigateToAgent: onNavigateToAgent,
                    onLayoutChange: onLayoutChange
                )
            }
        }
    }

    private func omittedRangeButton(
        range: CondensedOmittedRange,
        title: String,
        isExpanded: Bool,
        identifier: String
    ) -> some View {
        Button {
            onLayoutChange()
            Task { await viewModel.toggleCondensedRange(startSeq: range.startSeq, endSeq: range.endSeq) }
        } label: {
            HStack(spacing: Design.Transcript.toolLabelSpacing) {
                Image(.fileList)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Design.toolIconSize, height: Design.toolIconSize)
                    .accessibilityHidden(true)
                Text(title)
                    .interFont(Constants.Typography.bodyXS)
                    .frame(maxWidth: .infinity, alignment: .leading)
                WorkspaceTranscriptDisclosure(isExpanded: isExpanded)
            }
            .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func noticeView(_ notice: CondensedNoticeItem) -> some View {
        if notice.noticeKind == "turn-failure" {
            let reason = notice.failureRun?.latestReason ?? notice.message.error ?? notice.message.joinedTextContent
            VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
                TurnFailureNoticeView(
                    summary: TurnFailureSummary(reason: reason),
                    onLayoutChange: onLayoutChange
                )
                if let failureRun = notice.failureRun, failureRun.recordedFailureCount > 1 {
                    Text("\(failureRun.recordedFailureCount) consecutive failures")
                        .interFont(Constants.Typography.subtextXXS)
                        .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
                        .accessibilityIdentifier("condensed.failureRunCount.\(notice.id)")
                }
            }
        } else {
            renderedMessage(notice.message)
        }
    }

    private func renderedMessage(
        _ message: ConversationMessage,
        fallbackTurnDuration: TimeInterval? = nil
    ) -> some View {
        let hydratingBlockIds = viewModel.store.hydratingBlockIds(forMessage: message.id)
        return MessageView(
            message: message,
            workspaceId: viewModel.workspaceId,
            onNavigateToNote: onNavigateToNote,
            onNavigateToAgent: onNavigateToAgent,
            hydratingBlockIds: hydratingBlockIds,
            fallbackTurnDuration: fallbackTurnDuration,
            onLayoutChange: onLayoutChange
        ) { blockId in
            let messageId = message.id
            Task {
                await viewModel.store.hydrateBlock(
                    messageId: messageId,
                    blockId: blockId
                )
            }
        }
        .environment(\.transcriptDisclosureState, itemDisclosureState?.child(for: message.id))
    }
}

struct CondensedUpdatesRowView: View {
    let item: CondensedUpdatesItem
    let viewModel: ConversationViewModel
    let onNavigateToNote: (String, String, String) -> Void
    let onNavigateToAgent: (String, String, String) -> Void
    let onLayoutChange: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.transcriptDisclosureState) private var itemDisclosureState

    private typealias Design = Constants.Conversation.Design

    private static let maxInlineSenders = 2

    private var controller: CondensedTimelineController { viewModel.condensedController }
    private var isExpanded: Bool { controller.expandedGroupKeys.contains(item.rangeKey) }
    private var headersState: CondensedTimelineController.GroupHeadersState? {
        controller.groupHeadersByKey[item.rangeKey]
    }

    private var summaryTitle: String {
        let count = item.visibleUpdateCount
        let base = count == 1 ? "1 update" : "\(count) updates"
        let senderLabels = item.recentSenders.prefix(Self.maxInlineSenders).map(\.label)
        guard !senderLabels.isEmpty else { return base }
        let hiddenSenders = max(0, item.recentSenders.count - senderLabels.count) + item.otherSenderCount
        let suffix = hiddenSenders > 0 ? " +\(hiddenSenders)" : ""
        return "\(base) · \(senderLabels.joined(separator: ", "))\(suffix)"
    }

    @ViewBuilder
    var body: some View {
        if item.visibleUpdateCount > 0 || item.liveSection != nil {
            VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
                if item.visibleUpdateCount > 0 {
                    updatesHeaderButton
                }
                if let liveSection = item.liveSection {
                    liveSectionView(liveSection)
                }
                if isExpanded, item.visibleUpdateCount > 0 {
                    expandedHeadersView
                        .padding(.leading, Design.Transcript.expandedContentIndent)
                }
            }
        }
    }

    private var updatesHeaderButton: some View {
        Button {
            onLayoutChange()
            Task { await viewModel.toggleCondensedGroup(item) }
        } label: {
            HStack(spacing: Design.Transcript.toolLabelSpacing) {
                Image(.fileList)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Design.toolIconSize, height: Design.toolIconSize)
                    .accessibilityHidden(true)
                Text(summaryTitle)
                    .interFont(Constants.Typography.bodyS)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.failureCount > 0 {
                    Text("\(item.failureCount) failed")
                        .interFont(Constants.Typography.subtextXXS.withFace(.medium))
                        .foregroundStyle(.red)
                }
                WorkspaceTranscriptDisclosure(isExpanded: isExpanded)
            }
            .foregroundStyle(isExpanded
                ? Design.Palette.foreground(for: colorScheme)
                : Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityIdentifier("condensed.updates.\(item.id)")
    }

    private func liveSectionView(_ live: CondensedLiveSection) -> some View {
        VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
            Text(live.sender.label)
                .interFont(Constants.Typography.subtextXXS.withFace(.medium))
                .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
            MessageView(
                message: live.message,
                workspaceId: viewModel.workspaceId,
                onNavigateToNote: onNavigateToNote,
                onNavigateToAgent: onNavigateToAgent,
                hydratingBlockIds: viewModel.store.hydratingBlockIds(forMessage: live.message.id),
                onLayoutChange: onLayoutChange
            ) { blockId in
                let messageId = live.message.id
                Task {
                    await viewModel.store.hydrateBlock(messageId: messageId, blockId: blockId)
                }
            }
            .environment(\.transcriptDisclosureState, itemDisclosureState?.child(for: live.message.id))
        }
        .padding(.leading, Design.Transcript.expandedContentIndent)
    }

    @ViewBuilder
    private var expandedHeadersView: some View {
        if let state = headersState {
            VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
                ForEach(state.sections) { header in
                    sectionHeaderRow(header)
                }
                expandedHeadersFooter(state)
            }
        } else {
            ProgressView()
        }
    }

    @ViewBuilder
    private func expandedHeadersFooter(_ state: CondensedTimelineController.GroupHeadersState) -> some View {
        if state.status == .loading {
            ProgressView()
        } else if case .failed(let message) = state.status {
            Button {
                Task { await viewModel.retryCondensedGroupHeaders(item) }
            } label: {
                Text(message)
                    .interFont(Constants.Typography.bodyXS)
                    .foregroundStyle(.red)
                    .copyContextMenuPassthrough()
            }
            .buttonStyle(IntentContentButtonStyle())
        } else if state.nextToken != nil {
            Button {
                Task { await viewModel.loadMoreCondensedGroupHeaders(item) }
            } label: {
                Text("Show more updates")
                    .interFont(Constants.Typography.bodyXS.withFace(.medium))
                    .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
                    .copyContextMenuPassthrough()
            }
            .buttonStyle(IntentContentButtonStyle())
        }
    }

    private func sectionHeaderRow(_ header: CondensedUpdateHeader) -> some View {
        let isSectionExpanded = controller.expandedRangeKeys.contains(header.rangeKey)
        let messagesState = controller.groupMessagesByKey[header.rangeKey]
        return VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
            sectionHeaderButton(header, isExpanded: isSectionExpanded)
            if isSectionExpanded {
                CondensedRangeMessagesList(
                    startSeq: header.startSeq,
                    endSeq: header.endSeq,
                    state: messagesState,
                    viewModel: viewModel,
                    onNavigateToNote: onNavigateToNote,
                    onNavigateToAgent: onNavigateToAgent,
                    onLayoutChange: onLayoutChange
                )
            }
        }
    }

    private func sectionHeaderButton(_ header: CondensedUpdateHeader, isExpanded: Bool) -> some View {
        Button {
            onLayoutChange()
            Task { await viewModel.toggleCondensedRange(startSeq: header.startSeq, endSeq: header.endSeq) }
        } label: {
            HStack(spacing: Design.Transcript.toolLabelSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(header.sender.label)
                        .interFont(Constants.Typography.bodyXS.withFace(.medium))
                        .foregroundStyle(header.hasFailure ? Color.red : Design.Palette.foreground(for: colorScheme))
                    if let preview = header.preview, !preview.isEmpty {
                        Text(preview)
                            .interFont(Constants.Typography.subtextXXS)
                            .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                WorkspaceTranscriptDisclosure(isExpanded: isExpanded)
            }
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityIdentifier("condensed.section.\(header.id)")
    }
}

private struct CondensedRangeMessagesList: View {
    let startSeq: Int
    let endSeq: Int
    let state: CondensedTimelineController.GroupMessagesState?
    let viewModel: ConversationViewModel
    let onNavigateToNote: (String, String, String) -> Void
    let onNavigateToAgent: (String, String, String) -> Void
    let onLayoutChange: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.transcriptDisclosureState) private var itemDisclosureState

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Transcript.toolRowSpacing) {
            if let state {
                ForEach(state.messages) { message in
                    rangeMessageView(message)
                }
                footerView(state)
            } else {
                ProgressView()
            }
        }
        .padding(.leading, Design.Transcript.expandedContentIndent)
    }

    private func rangeMessageView(_ message: ConversationMessage) -> some View {
        MessageView(
            message: message,
            workspaceId: viewModel.workspaceId,
            onNavigateToNote: onNavigateToNote,
            onNavigateToAgent: onNavigateToAgent,
            hydratingBlockIds: viewModel.store.hydratingBlockIds(forMessage: message.id),
            onLayoutChange: onLayoutChange
        ) { blockId in
            let messageId = message.id
            Task {
                await viewModel.store.hydrateBlock(messageId: messageId, blockId: blockId)
            }
        }
        .environment(\.transcriptDisclosureState, itemDisclosureState?.child(for: message.id))
    }

    @ViewBuilder
    private func footerView(_ state: CondensedTimelineController.GroupMessagesState) -> some View {
        if state.status == .loading {
            ProgressView()
        } else if case .failed(let message) = state.status {
            Button {
                Task { await viewModel.retryCondensedRange(startSeq: startSeq, endSeq: endSeq) }
            } label: {
                Text(message)
                    .interFont(Constants.Typography.bodyXS)
                    .foregroundStyle(.red)
                    .copyContextMenuPassthrough()
            }
            .buttonStyle(IntentContentButtonStyle())
        } else if state.nextToken != nil {
            Button {
                Task { await viewModel.loadMoreCondensedRange(startSeq: startSeq, endSeq: endSeq) }
            } label: {
                Text("Load more messages")
                    .interFont(Constants.Typography.bodyXS.withFace(.medium))
                    .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
                    .copyContextMenuPassthrough()
            }
            .buttonStyle(IntentContentButtonStyle())
        }
    }
}
