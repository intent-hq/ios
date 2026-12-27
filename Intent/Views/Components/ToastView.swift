import SwiftUI

struct ToastView: View {
    let toast: ToastInfo
    var onTap: () -> Void
    var onDismiss: () -> Void

    @State private var dragOffset: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Constants.Toast.contentSpacing) {
                completionIcon
                    .frame(width: WorkspaceDetailStyle.iconSize, height: WorkspaceDetailStyle.iconSize)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Constants.Toast.textSpacing) {
                    Text(toast.workspaceName)
                        .interFont(Constants.Typography.bodyXS.withFace(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

                    Text(toast.agentName)
                        .interFont(Constants.Typography.subtextXXS)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Constants.Toast.horizontalPadding)
            .padding(.vertical, Constants.Toast.verticalPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ToastButtonStyle(dimsOnPress: colorScheme == .dark))
        .toastBackground()
        .frame(maxWidth: Constants.Toast.maximumWidth)
        .padding(.horizontal, Constants.Toast.outerHorizontalPadding)
        .offset(y: min(dragOffset, 0))
        .highPriorityGesture(
            DragGesture()
                .onChanged { value in
                    dragOffset = value.translation.height
                }
                .onEnded { value in
                    if value.translation.height < Constants.Toast.dismissalDragThreshold {
                        onDismiss()
                    } else {
                        withAnimation(.spring(
                            response: Constants.Toast.resetSpringResponse,
                            dampingFraction: Constants.Toast.resetSpringDamping
                        )) {
                            dragOffset = 0
                        }
                    }
                }
        )
        .accessibilityLabel("\(toast.workspaceName): \(toast.agentName) \(toast.kind.accessibilityActionDescription)")
        .accessibilityHint("Opens the agent conversation")
        .accessibilityAction(named: "Dismiss") {
            onDismiss()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder private var completionIcon: some View {
        switch toast.kind {
        case .blocker:
            Image(.attentionCircleFill)
                .resizable()
                .scaledToFit()
                .foregroundStyle(AgentAttentionKind.blocker.color)
                .accessibilityHidden(true)
        case .discussion, .needsAttention:
            Image(.message)
                .resizable()
                .scaledToFit()
                .foregroundStyle(AgentAttentionKind.discussion.color)
                .accessibilityHidden(true)
        case .question:
            Image(.questionCircle)
                .resizable()
                .scaledToFit()
                .foregroundStyle(AgentAttentionKind.discussion.color)
                .accessibilityHidden(true)
        case .completed:
            if colorScheme == .light {
                Circle()
                    .fill(WorkspaceDetailStyle.accent)
                    .overlay {
                        Image(.check)
                            .resizable()
                            .scaledToFit()
                            .frame(width: WorkspaceDetailStyle.checkmarkSize, height: WorkspaceDetailStyle.checkmarkSize)
                            .foregroundStyle(WorkspaceDetailStyle.onAccent)
                            .accessibilityHidden(true)
                    }
            } else {
                Image(.checkCircle)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Constants.Pairing.accent)
                    .accessibilityHidden(true)
            }
        }
    }
}
