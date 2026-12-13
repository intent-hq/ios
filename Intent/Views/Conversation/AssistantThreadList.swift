import SwiftUI

struct AssistantThreadList: View {
    let store: AssistantStore
    let onSelect: (String) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isRemoteReadOnly) private var isRemoteReadOnly
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var titleTracking: CGFloat = -0.36
    @State private var pendingDeletion: AgentSession?

    var body: some View {
        let rows = store.threads.map { thread in (id: thread.id, content: row(thread)) }
        LazyVStack(spacing: 0) {
            ForEach(rows, id: \.id) { @Sendable row in row.content }
        }
        .alert("Delete Conversation?", isPresented: deletionPresented, presenting: pendingDeletion) { thread in
            Button("Delete", role: .destructive) { delete(thread.id) }
                .disabledWhileReadOnly()
            Button("Cancel", role: .cancel) {}
        } message: { thread in
            Text("This will permanently delete “\(thread.name)” and its conversation history.")
        }
    }

    private var deletionPresented: Binding<Bool> {
        Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
    }

    private func row(_ thread: AgentSession) -> some View {
        let timestamp = ISO8601DateFormatter.lenientDate(from: thread.bestTimestamp)?.relativeFormatted ?? ""
        return Button { onSelect(thread.id) } label: {
            VStack(alignment: .leading, spacing: Constants.WorkspaceRow.spaciousTitleSpacing) {
                Text(thread.name)
                    .interFont(Constants.Typography.bodyM.withFace(.semibold))
                    .tracking(titleTracking)
                    .lineLimit(WorkspaceRowView.titleLineLimit(for: dynamicTypeSize))
                    .foregroundStyle(Theme.foreground(for: colorScheme))
                if !timestamp.isEmpty {
                    Text(timestamp)
                        .interFont(Constants.Typography.subtextXXS)
                        .foregroundStyle(Constants.WorkspaceList.secondaryText(for: colorScheme, contrast: contrast))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Constants.WorkspaceRow.spaciousPadding)
            .padding(.horizontal, Constants.WorkspaceList.pageInset)
            .contentShape(.rect)
        }
        .buttonStyle(IntentContentButtonStyle())
        .disabled(store.deletingThreadIDs.contains(thread.id))
        .overlay(alignment: .bottom) {
            Divider().padding(.horizontal, Constants.WorkspaceList.pageInset)
        }
        .contextMenu {
            Button(role: .destructive) { pendingDeletion = thread } label: {
                Label { Text("Delete") } icon: { Image(.delete) }
            }
            .disabled(isRemoteReadOnly)
        }
        .accessibilityLabel(thread.name)
        .accessibilityValue(timestamp)
        .accessibilityIdentifier("assistant.list.thread.\(thread.id)")
        .accessibilityAction(named: "Delete conversation") {
            if !isRemoteReadOnly { pendingDeletion = thread }
        }
    }

    private func delete(_ id: String) {
        HapticManager.notification(.warning)
        Task { _ = await store.deleteThread(id) }
    }
}
