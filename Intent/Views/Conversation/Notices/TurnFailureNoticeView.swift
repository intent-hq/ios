import SwiftUI
import Textual

struct TurnFailureNoticeView: View {
    let summary: TurnFailureSummary
    var onLayoutChange: (() -> Void)?
    var disclosure = TranscriptDisclosure()
    @State private var copyConfirmation = CopyConfirmation()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.workspaceTranscriptDesign) private var workspaceDesign
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 15
    @ScaledMetric(relativeTo: .caption) private var actionIconSize: CGFloat = 12

    private typealias Card = Constants.Conversation.NoticeCard
    private typealias Design = Constants.Conversation.Design

    private var isExpanded: Bool {
        get { disclosure.binding(for: .attentionNotice, default: false).wrappedValue }
        nonmutating set { disclosure.binding(for: .attentionNotice, default: false).wrappedValue = newValue }
    }

    private var tint: Color {
        summary.category == .usageLimit ? .orange : .red
    }

    private var bodyStyle: Constants.Typography.Style {
        workspaceDesign ? Constants.Typography.bodyS : Constants.Typography.bodyXS
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Card.turnFailureSectionSpacing) {
            summaryRow
            VStack(alignment: .leading, spacing: Card.turnFailureSectionSpacing) {
                if let url = summary.linkURL, !hasInlineLink {
                    linkButton(url)
                }
                if !summary.rawDetails.isEmpty {
                    detailsButton
                    if isExpanded {
                        details
                    }
                }
            }
            .padding(.leading, iconSize + Card.contentSpacing)
        }
        .padding(.horizontal, Card.horizontalPadding)
        .padding(.vertical, Card.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(
            contrast == .increased
                ? Card.backgroundOpacity * Card.increasedContrastBackgroundMultiplier
                : Card.backgroundOpacity
        ))
        .clipShape(RoundedRectangle(cornerRadius: Card.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Card.cornerRadius)
                .strokeBorder(
                    tint.opacity(contrast == .increased ? 1 : Card.borderOpacity),
                    lineWidth: contrast == .increased
                        ? Card.borderWidth * Card.increasedContrastBorderWidthMultiplier
                        : Card.borderWidth
                )
        )
    }

    // MARK: - Summary

    private var summaryRow: some View {
        HStack(alignment: .top, spacing: Card.contentSpacing) {
            Image(.closeCircle)
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
                .padding(.top, Card.iconTopPadding)

            VStack(alignment: .leading, spacing: Card.attentionTextSpacing) {
                Text(summary.title)
                    .interFont(bodyStyle.withFace(.semibold))
                    .foregroundStyle(Theme.foreground(for: colorScheme))
                    .accessibilityAddTraits(.isHeader)

                if let message = summary.message {
                    InlineText(message, parser: TurnFailureMessageParser(linkURL: summary.linkURL))
                        .interFont(bodyStyle)
                        .foregroundStyle(Theme.foreground(for: colorScheme))
                        .textual.inlineStyle(InlineStyle().link(.foregroundColor(Theme.foreground(for: colorScheme))))
                        .textual.textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("turnFailure.message")
                }

                if let retryHint = visibleRetryHint {
                    Text(Self.sentenceCased(retryHint))
                        .interFont(bodyStyle.withFace(.medium))
                        .foregroundStyle(secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("turnFailure.retryHint")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("turnFailure.summary")
    }

    private var hasInlineLink: Bool {
        guard let message = summary.message, let url = summary.linkURL else { return false }
        return TurnFailureMessageParser.linkRange(of: url, in: AttributedString(message)) != nil
    }

    private var visibleRetryHint: String? {
        guard let hint = summary.retryHint else { return nil }
        if let message = summary.message, message.localizedCaseInsensitiveContains(hint) { return nil }
        return hint
    }

    private var secondaryForeground: Color {
        Theme.foreground(for: colorScheme).opacity(contrast == .increased ? 1 : Card.turnFailureSecondaryOpacity)
    }

    // MARK: - Link

    private func linkButton(_ url: URL) -> some View {
        let host = url.host(percentEncoded: false) ?? url.absoluteString
        return Button {
            openURL(url)
        } label: {
            HStack(spacing: Card.turnFailureActionSpacing) {
                Text(host)
                    .interFont(bodyStyle.withFace(.medium))
                    .underline()
                Image(.external)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: actionIconSize, height: actionIconSize)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.foreground(for: colorScheme))
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel("Open \(host)")
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityIdentifier("turnFailure.link")
    }

    // MARK: - Details

    private var detailsButton: some View {
        Button {
            onLayoutChange?()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: Constants.Conversation.ToolCall.expansionAnimationDuration)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: Design.Transcript.toolLabelSpacing) {
                Text("Details")
                    .interFont(bodyStyle)
                    .tracking(Design.Typography.bodyTracking)
                WorkspaceTranscriptDisclosure(isExpanded: isExpanded)
                Spacer(minLength: 0)
            }
            .foregroundStyle(secondaryForeground)
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel("Details")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityHint(isExpanded ? "Hides the original error" : "Shows the original error")
        .accessibilityIdentifier("turnFailure.details")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Card.turnFailureActionSpacing) {
            Text(summary.rawDetails)
                .font(.caption.monospaced())
                .typesettingLanguage(Locale.Language(identifier: "zxx"))
                .foregroundStyle(Theme.foreground(for: colorScheme))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("turnFailure.rawDetails")
            copyButton
        }
        .padding(Card.turnFailureDetailsPadding)
        .background(
            Theme.foreground(for: colorScheme).opacity(contrast == .increased
                ? Card.turnFailureDetailsIncreasedOpacity
                : Card.turnFailureDetailsBackgroundOpacity),
            in: RoundedRectangle(cornerRadius: Card.turnFailureDetailsCornerRadius)
        )
    }

    private var copyButton: some View {
        Button {
            copyDetails()
        } label: {
            HStack(spacing: Card.turnFailureActionSpacing) {
                Image(copyConfirmation.isShown ? .check : .copy)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: actionIconSize, height: actionIconSize)
                    .accessibilityHidden(true)
                Text(copyConfirmation.isShown ? "Copied" : "Copy")
                    .interFont(Constants.Typography.subtextXXS)
            }
            .foregroundStyle(secondaryForeground)
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel(copyConfirmation.isShown ? "Copied" : "Copy details")
        .accessibilityIdentifier("turnFailure.copy")
        .hidesCopyConfirmation($copyConfirmation)
    }

    private func copyDetails() {
        HapticManager.impact(.light)
        UIPasteboard.general.string = summary.rawDetails
        copyConfirmation.show()
    }

    private static func sentenceCased(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

private struct TurnFailureMessageParser: MarkupParser {
    let linkURL: URL?

    func attributedString(for input: String) -> AttributedString {
        var text = AttributedString(input)
        if let linkURL, let range = Self.linkRange(of: linkURL, in: text) {
            text[range].link = linkURL
            text[range].underlineStyle = .single
        }
        return text
    }

    nonisolated static func linkRange(of url: URL, in text: AttributedString) -> Range<AttributedString.Index>? {
        text.range(of: url.absoluteString, options: .caseInsensitive)
    }
}
