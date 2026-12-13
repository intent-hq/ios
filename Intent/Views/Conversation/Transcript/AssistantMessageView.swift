import SwiftUI

struct AssistantMessageView: View {
    private typealias Layout = Constants.Conversation.AssistantMessage

    @Environment(\.workspaceTranscriptDesign) private var workspaceDesign
    @Environment(\.conversationPresentation) private var presentation

    let message: ConversationMessage
    let workspaceId: String
    var onNavigateToNote: ((_ noteId: String, _ workspaceId: String, _ noteTitle: String) -> Void)?
    var hydratingBlockIds: Set<String>
    var onLayoutChange: (() -> Void)?
    var onHydrateBlock: ((_ blockId: String) -> Void)?

    private let renderBlocks: [RenderBlock]
    private let turnFold: TurnFold?
    private var disclosure = TranscriptDisclosure()
    private let toolResults: [String: ContentBlock]
    private let copyText: String
    private let hasStrippedPrompts: Bool
    private let proposalWorkspaceIDs: Set<String>

    init(
        message: ConversationMessage,
        workspaceId: String,
        onNavigateToNote: ((_ noteId: String, _ workspaceId: String, _ noteTitle: String) -> Void)?,
        hydratingBlockIds: Set<String>,
        collapseToolActivity: Bool = true,
        collapseIntermediateOutput: Bool = false,
        onLayoutChange: (() -> Void)? = nil,
        onHydrateBlock: ((_ blockId: String) -> Void)?
    ) {
        self.message = message
        self.workspaceId = workspaceId
        self.onNavigateToNote = onNavigateToNote
        self.hydratingBlockIds = hydratingBlockIds
        self.onLayoutChange = onLayoutChange
        self.onHydrateBlock = onHydrateBlock
        let blocks = message.contentBlocks
        self.proposalWorkspaceIDs = Set(blocks.compactMap(ActionProposal.parse).filter { $0.method != nil }.flatMap(\.workspaceIDs))
        let strippedBlocks = SuggestedPrompts.parse(contentBlocks: blocks).contentBlocks
        self.hasStrippedPrompts = strippedBlocks != blocks
        self.renderBlocks = MessageBlockPartitioning.groupContentBlocks(
            workspaceId == Workspace.chiefWorkspaceId ? WorkspaceLinks.coalescingTextBlocks(strippedBlocks) : strippedBlocks,
            isStreaming: message.isStreaming,
            collapseToolActivity: collapseToolActivity
        )
        self.turnFold = collapseIntermediateOutput
            ? TurnFold.derive(renderBlocks, isStreaming: message.isStreaming, metadata: message.metadata)
            : nil
        self.toolResults = MessageBlockPartitioning.pairToolResults(blocks)
        self.copyText = MessageBlockPartitioning.assistantCopyText(from: blocks)
    }

    private func isHydrating(_ block: ContentBlock) -> Bool {
        hydratingBlockIds.contains(block.id)
            || (toolResults[block.id].map { hydratingBlockIds.contains($0.id) } ?? false)
    }

    private func groupInputs(_ group: ResponseGroup) -> (toolResults: [String: ContentBlock], hydrating: Set<String>) {
        var scopedResults: [String: ContentBlock] = [:]
        var hydrating: Set<String> = []
        for child in group.children {
            if let result = toolResults[child.id] {
                scopedResults[child.id] = result
                if hydratingBlockIds.contains(result.id) { hydrating.insert(result.id) }
            }
            if hydratingBlockIds.contains(child.id) { hydrating.insert(child.id) }
        }
        return (scopedResults, hydrating)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let turnFold {
                TurnFoldRow(fold: turnFold, isExpanded: isFoldExpanded, onLayoutChange: onLayoutChange)
            }
            ForEach(visibleRows, id: \.block.id) { row in
                let index = row.index
                let renderBlock = row.block
                Group {
                    switch renderBlock {
                    case .contentBlock(let block):
                        ContentBlockView(
                            block: block,
                            toolResult: toolResults[block.id],
                            workspaceId: workspaceId,
                            onNavigateToNote: onNavigateToNote,
                            isHydrating: isHydrating(block),
                            onLayoutChange: onLayoutChange,
                            onHydrateBlock: onHydrateBlock
                        )
                    case .group(let group):
                        let inputs = groupInputs(group)
                        ResponseGroupView(
                            group: group,
                            isLast: group.activity == nil && isTrailing(at: index),
                            workspaceId: workspaceId,
                            onNavigateToNote: onNavigateToNote,
                            toolResults: inputs.toolResults,
                            hydratingBlockIds: inputs.hydrating,
                            onLayoutChange: onLayoutChange,
                            onHydrateBlock: onHydrateBlock
                        )
                    }
                }
                .padding(.top, row.spacing)
            }
            .id(hasStrippedPrompts)
        }
        .padding(.vertical, workspaceDesign ? 0 : Layout.verticalPadding)
        .frame(maxWidth: presentation == .iPad ? .infinity : nil, alignment: .leading)
        .environment(\.assistantMessageStreaming, message.isStreaming)
        .environment(\.proposalMessageId, message.id)
        .environment(\.proposalWorkspaceIDs, proposalWorkspaceIDs)
        .modifier(MessageCopyContextMenu(
            text: copyText,
            userStyled: false,
            isStreaming: message.isStreaming
        ))
    }

    private var isFoldExpanded: Binding<Bool> {
        disclosure.binding(for: .turnFold)
    }

    private struct VisibleRow {
        let index: Int
        let block: RenderBlock
        let spacing: CGFloat
    }

    private var visibleRows: [VisibleRow] {
        let hidden = isFoldExpanded.wrappedValue ? [] : turnFold?.hidden ?? []
        var previous: RenderBlock?
        var rows: [VisibleRow] = []
        for (index, block) in renderBlocks.enumerated() where !hidden.contains(index) {
            let leadsAfterFold = previous == nil && turnFold != nil
            rows.append(VisibleRow(index: index, block: block, spacing: spacing(after: previous, before: block, leadsAfterFold: leadsAfterFold)))
            previous = block
        }
        return rows
    }

    private func spacing(after previous: RenderBlock?, before block: RenderBlock, leadsAfterFold: Bool) -> CGFloat {
        let regular = workspaceDesign ? Constants.Conversation.Design.Transcript.toolRowSpacing : Layout.contentSpacing
        guard let previous else { return leadsAfterFold ? regular : 0 }
        if workspaceDesign, previous.isToolActivity, block.isToolActivity { return 0 }
        return regular
    }

    private func isTrailing(at index: Int) -> Bool {
        renderBlocks.suffix(from: index + 1).allSatisfy(\.isToolActivity)
    }
}
