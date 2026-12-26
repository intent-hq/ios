import SwiftUI
import UIKit

private enum WorkspaceComposerMetrics {
    static let lineFragmentPadding: CGFloat = 5
    static let disabledOpacity: Double = 0.4
    static let layoutAnimationDuration: Double = 0.2
    static let singleLineHeightTolerance: CGFloat = 1.5
}

enum WorkspaceComposerLayoutPolicy {
    static func isStacked(text: String, font: UIFont, compactTextWidth: CGFloat) -> Bool {
        guard compactTextWidth > 0, !text.isEmpty else { return false }
        if text.contains(where: \.isNewline) { return true }
        let bounds = text.boundingRect(
            with: CGSize(width: compactTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return bounds.height > font.lineHeight * WorkspaceComposerMetrics.singleLineHeightTolerance
    }
}

enum WorkspaceComposerSendMode: Equatable {
    case queue
    case send
    case steer

    var accessibilityLabel: LocalizedStringKey {
        switch self {
        case .queue, .send: "Send Message"
        case .steer: "Steer"
        }
    }

    var alternateActionTitle: LocalizedStringKey {
        switch self {
        case .steer: "Queue message"
        case .queue, .send: "Steer"
        }
    }
}

struct WorkspaceComposerRow: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let isStreaming: Bool
    let hasAttachments: Bool
    let canSend: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onPhotos: () -> Void
    let onFiles: () -> Void
    var sendMode: WorkspaceComposerSendMode = .send
    var onAlternateSend: (() -> Void)?
    var photosEnabled = true
    var onPasteImages: (() -> Void)?
    var onCaretChange: ((Int) -> Void)?
    var onDictate: (() -> Void)?
    var skillCompletion: ComposerSkillCompletion?

    @State private var compactTextWidth: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    private typealias Design = Constants.Conversation.Design
    private typealias Layout = Design.Composer

    private var hasDraft: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasAttachments
    }

    var body: some View {
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: controlSpacing))
        layout {
            WorkspaceComposerEditor(
                text: $text,
                isFocused: $isFocused,
                onSend: onSend,
                onAlternateSend: onAlternateSend,
                onPasteImages: onPasteImages,
                onCaretChange: onCaretChange,
                skillCompletion: skillCompletion
            )
                .padding(.trailing, isStacked ? stackedEditorTrailingPadding : 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    if !isStacked { compactTextWidth = width - editorInset * 2 }
                }
            HStack(spacing: controlSpacing) {
                WorkspaceAttachmentMenu(onPhotos: onPhotos, onFiles: onFiles, photosEnabled: photosEnabled)
                if let onDictate, !(hasDraft && isStreaming) {
                    WorkspaceDictateButton(action: onDictate)
                }
                if hasDraft {
                    WorkspaceComposerAction(
                        isStop: false,
                        sendMode: sendMode,
                        onAlternateSend: onAlternateSend,
                        action: onSend
                    )
                        .disabled(!canSend)
                        .requiresLiveConnection("Reconnect to send")
                }
                if isStreaming {
                    WorkspaceComposerAction(isStop: true, action: onStop)
                        .requiresLiveConnection()
                }
            }
        }
        .padding(.leading, Layout.leadingPadding - editorInset)
        .padding(.trailing, trailingPadding)
        .padding(.vertical, (Layout.minimumHeight - Design.minimumTapTarget) / 2)
        .frame(minHeight: Layout.minimumHeight)
        .background(WorkspaceComposerSurface(text: text, hasAttachments: hasAttachments, isStreaming: isStreaming))
        .animation(.smooth(duration: WorkspaceComposerMetrics.layoutAnimationDuration), value: isStacked)
    }

    private var isStacked: Bool {
        WorkspaceComposerLayoutPolicy.isStacked(text: text, font: font, compactTextWidth: compactTextWidth)
    }

    private var font: UIFont {
        Constants.Typography.bodyS.uiFont(compatibleWith: UITraitCollection { traits in
            traits[UITraitPreferredContentSizeCategory.self] = UIContentSizeCategory(dynamicTypeSize)
            traits[UITraitLegibilityWeight.self] = legibilityWeight == .bold ? .bold : .regular
        })
    }

    private var trailingPadding: CGFloat {
        hasDraft || isStreaming ? Layout.activeTrailingPadding : Layout.trailingPadding - controlInset
    }

    private var stackedEditorTrailingPadding: CGFloat {
        Layout.leadingPadding - editorInset - trailingPadding
    }

    private var controlSpacing: CGFloat { Layout.controlSpacing - controlInset }

    private var editorInset: CGFloat {
        Constants.Conversation.Composer.textContainerInset + WorkspaceComposerMetrics.lineFragmentPadding
    }
    private var controlInset: CGFloat { (Design.minimumTapTarget - Design.iconSize) / 2 }
}

struct WorkspaceComposerSurface: View {
    let text: String
    let hasAttachments: Bool
    let isStreaming: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.conversationComposerBackgroundColor) private var backgroundColor

    private typealias Design = Constants.Conversation.Design

    private var isActive: Bool {
        isStreaming || hasAttachments || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        RoundedRectangle(cornerRadius: isActive ? Design.Composer.activeCornerRadius : Design.cornerRadius)
            .fill(backgroundColor ?? Design.Palette.surface(for: colorScheme))
    }
}

private struct WorkspaceComposerEditor: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let onSend: () -> Void
    let onAlternateSend: (() -> Void)?
    let onPasteImages: (() -> Void)?
    let onCaretChange: ((Int) -> Void)?
    let skillCompletion: ComposerSkillCompletion?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var height = Constants.Conversation.Composer.minimumTextViewHeight

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        ZStack(alignment: .leading) {
            SubmittableTextView(
                text: $text,
                isFocused: $isFocused,
                onSubmit: onSend,
                onAlternateSubmit: onAlternateSend,
                onPasteImages: onPasteImages,
                onHeightChange: { naturalHeight in
                    height = min(
                        max(naturalHeight, Constants.Conversation.Composer.minimumTextViewHeight),
                        Constants.Conversation.Composer.maximumTextViewHeight
                    )
                },
                onCaretChange: onCaretChange,
                accessibilityLabel: String(localized: "Message"),
                textColor: UIColor(Design.Palette.foreground(for: colorScheme)),
                skillCompletion: skillCompletion
            )
            .frame(minHeight: Constants.Conversation.Composer.minimumTextViewHeight, idealHeight: height, maxHeight: height)
            if text.isEmpty {
                Text("Message")
                    .interFont(Constants.Typography.bodyS)
                    .tracking(Design.Typography.compactBodyTracking)
                    .foregroundStyle(Design.Palette.placeholderForeground(for: colorScheme, contrast: contrast))
                    .padding(.horizontal, Constants.Conversation.Composer.textContainerInset + WorkspaceComposerMetrics.lineFragmentPadding)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct WorkspaceAttachmentMenu: View {
    let onPhotos: () -> Void
    let onFiles: () -> Void
    var photosEnabled = true
    var glyphAlignment: Alignment = .center
    @ScaledMetric(relativeTo: .body) private var menuIconSide: CGFloat = 17
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        Menu {
            Button(action: onPhotos) {
                Label {
                    Text("Photos")
                } icon: {
                    Image(.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: menuIconSide, height: menuIconSide)
                }
            }
            .disabled(!photosEnabled)
            Button(action: onFiles) { Label("Files", image: "Folder") }
        } label: {
            Image(.paperclip)
                .resizable()
                .scaledToFit()
                .frame(width: Design.iconSize, height: Design.iconSize)
                .accessibilityHidden(true)
                .foregroundStyle(Design.Palette.placeholderForeground(for: colorScheme, contrast: contrast))
                .opacity(isEnabled ? 1 : WorkspaceComposerMetrics.disabledOpacity)
                .frame(minWidth: Design.minimumTapTarget, minHeight: Design.minimumTapTarget, alignment: glyphAlignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel("Add Attachment")
        .accessibilityIdentifier("composer.attachment")
    }
}

private struct WorkspaceDictateButton: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        Button(action: action) {
            Image(.audio)
                .resizable()
                .scaledToFit()
                .frame(width: Design.iconSize, height: Design.iconSize)
                .accessibilityHidden(true)
                .foregroundStyle(Design.Palette.placeholderForeground(for: colorScheme, contrast: contrast))
                .frame(minWidth: Design.minimumTapTarget, minHeight: Design.minimumTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel("Dictate")
        .accessibilityIdentifier("composer.dictate")
    }
}

private struct WorkspaceComposerAction: View {
    let isStop: Bool
    var sendMode: WorkspaceComposerSendMode = .send
    var onAlternateSend: (() -> Void)?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    private typealias Design = Constants.Conversation.Design
    private typealias Layout = Design.Composer

    var body: some View {
        Button(action: action) {
            Group {
                if isStop {
                    RoundedRectangle(cornerRadius: Layout.stopCornerRadius)
                        .frame(width: Layout.stopSide, height: Layout.stopSide)
                } else {
                    Image(.arrowRight)
                        .resizable()
                        .scaledToFit()
                        .frame(width: Design.iconSize, height: Design.iconSize)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Design.Palette.onAccent)
            .frame(width: Layout.actionWidth, height: Layout.actionHeight)
            .background(Design.Palette.accent, in: RoundedRectangle(cornerRadius: Design.innerCornerRadius))
            .opacity(isEnabled ? 1 : WorkspaceComposerMetrics.disabledOpacity)
            .frame(minWidth: Design.minimumTapTarget, minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .contextMenu {
            if !isStop, let onAlternateSend {
                Button(sendMode.alternateActionTitle, action: onAlternateSend)
            }
        }
        .accessibilityLabel(isStop ? "Stop response" : sendMode.accessibilityLabel)
        .accessibilityIdentifier(isStop ? "composer.stop" : "composer.send")
    }
}
