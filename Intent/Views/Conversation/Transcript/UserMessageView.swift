import CoreText
import SwiftUI

struct UserMessageView: View {
    private typealias Layout = Constants.Conversation.UserMessage
    private typealias Design = Constants.Conversation.Design

    let message: ConversationMessage
    let workspaceId: String
    var onNavigateToNote: ((_ noteId: String, _ workspaceId: String, _ noteTitle: String) -> Void)?
    var onNavigateToAgent: ((_ agentId: String, _ workspaceId: String, _ agentName: String) -> Void)?
    var onLayoutChange: (() -> Void)?
    var disclosure = TranscriptDisclosure()
    private var isAgentMessageExpanded: Bool {
        get { disclosure.binding(for: .agentMessage, default: false).wrappedValue }
        nonmutating set { disclosure.binding(for: .agentMessage, default: false).wrappedValue = newValue }
    }
    private var isAutomatedWakeExpanded: Bool {
        get { disclosure.binding(for: .automatedWake, default: false).wrappedValue }
        nonmutating set { disclosure.binding(for: .automatedWake, default: false).wrappedValue = newValue }
    }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?
    @Environment(BackendSession.self) private var session
    @Environment(\.openURL) private var inheritedOpenURL
    @Environment(\.conversationComposerFocus) private var composerFocus
    @Environment(\.workspaceTranscriptDesign) private var workspaceDesign
    @State private var unopenableLink: UnopenableLink?
    @Environment(\.conversationPresentation) private var presentation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.legibilityWeight) private var legibilityWeight
    @ScaledMetric(relativeTo: .body) private var workspaceFontSize = Constants.Typography.bodyS.size
    @ScaledMetric(relativeTo: .body) private var iPadBubbleWidth = Design.IPad.userBubbleMaximumWidth
    @ScaledMetric(relativeTo: .caption) private var fileIconSide: CGFloat = 12

    private let scriptWake: ScriptMonitorWakeAttribution?
    private let hookWake: HookWakeAttribution?
    private let prWake: PrMonitorWakeAttribution?
    private let agentMessage: AgentMessageAttribution?
    private let partitioned: UserBlockPartition
    private let agentMessagePreview: String
    private let copyText: String

    init(
        message: ConversationMessage,
        workspaceId: String,
        onNavigateToNote: ((_ noteId: String, _ workspaceId: String, _ noteTitle: String) -> Void)? = nil,
        onNavigateToAgent: ((_ agentId: String, _ workspaceId: String, _ agentName: String) -> Void)? = nil,
        onLayoutChange: (() -> Void)? = nil
    ) {
        self.message = message
        self.workspaceId = workspaceId
        self.onNavigateToNote = onNavigateToNote
        self.onNavigateToAgent = onNavigateToAgent
        self.onLayoutChange = onLayoutChange
        let blocks = message.contentBlocks
        let scriptWake = message.scriptMonitorWakeAttribution
        let hookWake = scriptWake == nil ? message.hookWakeAttribution : nil
        let prWake = scriptWake == nil && hookWake == nil ? message.prMonitorWakeAttribution : nil
        let agentMessage = scriptWake == nil && hookWake == nil && prWake == nil
            ? message.agentMessageAttribution : nil
        self.scriptWake = scriptWake
        self.hookWake = hookWake
        self.prWake = prWake
        self.agentMessage = agentMessage
        self.partitioned = MessageBlockPartitioning.partitionUserBlocks(blocks)
        self.agentMessagePreview = MessageBlockPartitioning.agentMessagePreview(
            from: blocks,
            agentMessage: agentMessage
        )
        self.copyText = MessageBlockPartitioning.userCopyText(
            from: blocks,
            hookWake: hookWake,
            prWake: prWake,
            agentMessage: agentMessage
        )
    }

    var body: some View {
        Group {
            if agentMessage != nil {
                VStack(alignment: .leading, spacing: Layout.contentSpacing) {
                    attributionHeader
                    if isAgentMessageExpanded {
                        messageContents
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(MessageCopyContextMenu(text: copyText, userStyled: true, isStreaming: false))
            } else if workspaceDesign {
                WorkspaceUserBubbleLayout(
                    usesFullWidth: dynamicTypeSize.isAccessibilitySize || isWatcherWake,
                    layoutDirection: layoutDirection,
                    maximumWidth: presentation == .iPad && usesTrimmedMessageText ? iPadBubbleWidth : nil
                ) {
                    bubble
                }
            } else {
                bubble
            }
        }
        .unopenableLinkAlert($unopenableLink)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: isWatcherWake
            ? Design.Watcher.sectionSpacing : Layout.contentSpacing) {
            attributionHeader
            if showsMessageContents {
                messageContents
            }
        }
        .padding(workspaceDesign ? Design.Transcript.bubblePadding : Layout.containerPadding)
        .frame(maxWidth: workspaceDesign ? nil : .infinity, alignment: .leading)
        .background(workspaceDesign
            ? Design.Palette.surface(for: colorScheme)
            : Theme.muted(for: colorScheme).opacity(Layout.backgroundOpacity))
        .clipShape(RoundedRectangle(cornerRadius: workspaceDesign ? Design.cornerRadius : Layout.cornerRadius))
        .modifier(MessageCopyContextMenu(
            text: copyText,
            userStyled: true,
            isStreaming: false
        ))
    }

    private var showsMessageContents: Bool {
        (agentMessage == nil || isAgentMessageExpanded) && (!isWatcherWake || isAutomatedWakeExpanded)
    }

    private var isWatcherWake: Bool {
        scriptWake != nil || hookWake != nil || prWake != nil
    }

    @ViewBuilder
    private var attributionHeader: some View {
        if let scriptWake {
            WakeCardDisclosureHeader(isExpanded: automatedWakeExpansion) {
                ScriptMonitorWakeAttributionView(attribution: scriptWake)
            }
        } else if let hookWake {
            WakeCardDisclosureHeader(isExpanded: automatedWakeExpansion) {
                HookWakeAttributionView(attribution: hookWake)
            }
        } else if let prWake {
            WakeCardDisclosureHeader(isExpanded: automatedWakeExpansion, headerHasControls: true) {
                PrMonitorWakeAttributionView(attribution: prWake, workspaceRepo: workspaceRepo)
            }
        } else if let agentMessage {
            AgentMessageAttributionView(
                attribution: agentMessage,
                preview: agentMessagePreview,
                isExpanded: agentMessageExpansion,
                onOpenAgent: agentMessage.kind == .chief ? nil : onNavigateToAgent.map { navigate in
                    { navigate(agentMessage.fromAgentId, workspaceId, agentMessage.rawName) }
                }
            )
        } else if !workspaceDesign {
            Text("You")
                .interFont(Constants.Typography.subtextXXS.withFace(.semibold))
                .foregroundStyle(Theme.mutedForeground(for: colorScheme))
        }
    }

    @ViewBuilder
    private var messageContents: some View {
        ForEach(Array(partitioned.text.enumerated()), id: \.element.id) { index, block in
            if let text = block.resolvedText {
                userTextBlock(index == 0 ? displayedFirstText(text) : text, hookWake: hookWake, prWake: prWake)
            }
        }
        if !partitioned.images.isEmpty {
            imageAttachments(partitioned.images)
        }
        if !partitioned.videos.isEmpty {
            videoAttachments(partitioned.videos)
        }
        if !partitioned.files.isEmpty {
            fileAttachments(partitioned.files)
        }
    }

    private func displayedFirstText(_ text: String) -> String {
        guard let agentMessage else { return text }
        return AgentMessageAttribution.stripSenderHeader(text, attribution: agentMessage)
    }

    private func imageAttachments(_ images: [ContentBlock]) -> some View {
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(
                        minimum: ImageAttachmentThumbnail.side,
                        maximum: ImageAttachmentThumbnail.side
                    ),
                    spacing: Layout.attachmentGridSpacing
                )
            ],
            alignment: .leading,
            spacing: Layout.attachmentGridSpacing
        ) {
            ForEach(images) { block in
                ImageAttachmentThumbnail(block: block, workspaceId: workspaceId)
            }
        }
        .padding(.top, Layout.attachmentSectionTopPadding)
    }

    private func videoAttachments(_ videos: [ContentBlock]) -> some View {
        VStack(alignment: .leading, spacing: Layout.attachmentGridSpacing) {
            ForEach(videos) { block in
                AttachmentReferenceVideoView(
                    workspaceId: workspaceId,
                    attachmentId: block.attachmentId,
                    name: block.fileName ?? "Attachment",
                    mimeType: block.mimeType,
                    fallback: fileAttachmentChip(block)
                )
            }
        }
        .padding(.top, Layout.attachmentSectionTopPadding)
    }

    private func fileAttachments(_ files: [ContentBlock]) -> some View {
        VStack(alignment: .leading, spacing: Layout.fileAttachmentListSpacing) {
            ForEach(files) { block in
                fileAttachmentChip(block)
            }
        }
        .padding(.top, Layout.attachmentSectionTopPadding)
    }

    @ViewBuilder
    private func userTextBlock(
        _ text: String,
        hookWake: HookWakeAttribution?,
        prWake: PrMonitorWakeAttribution?
    ) -> some View {
        let display: String = {
            if let hookWake {
                return MessageBlockPartitioning.stripSupervisorTags(
                    HookWakeAttribution.displayText(text, attribution: hookWake)
                )
            }
            if prWake != nil {
                return MessageBlockPartitioning.stripSupervisorTags(
                    PrMonitorWakeAttribution.displayText(text)
                )
            }
            return MessageBlockPartitioning.stripSupervisorTags(text)
        }()
        if isWatcherWake {
            if !display.isEmpty {
                WatcherMessageBodyView(text: display, onLayoutChange: onLayoutChange)
            }
        } else {
            let rows = MessageView.userTextRows(display)
            if rows.contains(where: { row in
                if case .chips = row { return true }
                return false
            }) {
                VStack(alignment: .leading, spacing: Layout.textRowSpacing) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        switch row {
                        case .text(let run):
                            userText(run)
                        case .chips(let mentions):
                            ChipFlowLayout(spacing: Layout.mentionChipSpacing) {
                                ForEach(Array(mentions.enumerated()), id: \.offset) { _, mention in
                                    ContextMentionChipView(mention: mention)
                                }
                            }
                        }
                    }
                }
            } else {
                userText(display, trimsBounds: usesTrimmedMessageText)
            }
        }
    }

    private var usesTrimmedMessageText: Bool {
        workspaceDesign && !isWatcherWake && agentMessage == nil
            && partitioned.text.count == 1 && partitioned.images.isEmpty
            && partitioned.videos.isEmpty && partitioned.files.isEmpty
    }

    private var workspaceTextCapHeight: CGFloat {
        let style = Constants.Typography.bodyS
        let face = legibilityWeight == .bold ? style.face.legibleFace : style.face
        let font = CTFontCreateWithName(face.rawValue as CFString, workspaceFontSize, nil)
        return CTFontGetCapHeight(font)
    }

    @ViewBuilder
    private func userText(_ text: String, trimsBounds: Bool = false) -> some View {
        if trimsBounds, !text.isEmpty {
            WorkspaceTextTrimLayout(capHeight: workspaceTextCapHeight) {
                userTextContent(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            userTextContent(text)
        }
    }

    private func userTextContent(_ text: String) -> some View {
        let foreground = workspaceDesign
            ? Design.Palette.foreground(for: colorScheme)
            : Theme.foreground(for: colorScheme).opacity(Layout.textOpacity)
        return Text(MessageView.userDisplayText(text))
            .interFont(workspaceDesign ? Constants.Typography.bodyS : Constants.Typography.bodyXS)
            .tracking(workspaceDesign ? Design.Typography.bodyTracking : 0)
            .foregroundStyle(foreground)
            .tint(foreground)
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction(handler: openUserLink))
    }
}

extension UserMessageView {
    private var automatedWakeExpansion: Binding<Bool> {
        Binding(
            get: { isAutomatedWakeExpanded },
            set: { expanded in
                onLayoutChange?()
                isAutomatedWakeExpanded = expanded
            }
        )
    }

    private var agentMessageExpansion: Binding<Bool> {
        Binding(
            get: { isAgentMessageExpanded },
            set: { expanded in
                onLayoutChange?()
                isAgentMessageExpanded = expanded
            }
        )
    }

    private func fileAttachmentChip(_ block: ContentBlock) -> some View {
        HStack(spacing: Layout.fileChipSpacing) {
            Image(.file)
                .resizable()
                .scaledToFit()
                .frame(width: fileIconSide, height: fileIconSide)
                .foregroundStyle(Theme.mutedForeground(for: colorScheme))
                .accessibilityHidden(true)
            Text(block.fileName ?? "Attachment")
                .interFont(Constants.Typography.subtextXXS)
                .lineLimit(1)
            if let size = block.size {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .interFont(Constants.Typography.subtextXXS)
                    .foregroundStyle(Theme.mutedForeground(for: colorScheme))
            }
        }
        .padding(.horizontal, Layout.fileChipHorizontalPadding)
        .padding(.vertical, Layout.fileChipVerticalPadding)
        .background(Theme.muted(for: colorScheme).opacity(Layout.fileChipBackgroundOpacity))
        .clipShape(RoundedRectangle(cornerRadius: Layout.fileChipCornerRadius))
    }

    private var workspaceRepo: String? {
        guard let workspace = session.workspaceStore.workspaces.first(
                where: { $0.id == workspaceId }
        ),
              let owner = workspace.repositoryOwner,
              let name = workspace.repositoryName else { return nil }
        return "\(owner)/\(name)"
    }

    private func openUserLink(_ url: URL) -> OpenURLAction.Result {
        if let link = IntentAppLink.parse(url), let coordinator {
            composerFocus?.wrappedValue = false
            if !coordinator.openAppLink(link, fallbackWorkspaceId: workspaceId) {
                unopenableLink = UnopenableLink(url: url, reason: .unsupportedIntentLink)
            }
            return .handled
        }
        if let link = NoteDetailView.parseIntentNoteLink(url) {
            let targetWorkspaceId = link.workspaceId ?? workspaceId
            if let onNavigateToNote {
                composerFocus?.wrappedValue = false
                onNavigateToNote(link.id, targetWorkspaceId, "Note")
                return .handled
            }
            if let coordinator {
                composerFocus?.wrappedValue = false
                coordinator.onSelectNote(link.id, workspaceId: targetWorkspaceId, noteTitle: "Note")
                return .handled
            }
        }
        if let reason = UnopenableLink.reason(for: url) {
            unopenableLink = UnopenableLink(url: url, reason: reason)
            return .handled
        }
        inheritedOpenURL(url)
        return .handled
    }
}

extension MessageView {
    enum UserTextRow: Equatable {
        case text(String)
        case chips([ContextMention])
    }

    static func userDisplayText(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var rendered = try? AttributedString(markdown: text, options: options) else {
            return AttributedString(text)
        }
        for run in rendered.runs where run.link != nil {
            rendered[run.range].underlineStyle = .single
        }
        return rendered
    }

    static func userTextRows(_ text: String) -> [UserTextRow] {
        var rows: [UserTextRow] = []
        for segment in ContextMention.segments(from: text) {
            switch segment {
            case .text(let run):
                let trimmed = run.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { rows.append(.text(trimmed)) }
            case .mention(let mention):
                if case .chips(let chips)? = rows.last {
                    rows[rows.count - 1] = .chips(chips + [mention])
                } else {
                    rows.append(.chips([mention]))
                }
            }
        }
        return rows
    }
}
