import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MessageInputView: View {
    @Bindable var viewModel: ConversationViewModel
    private let store: ConversationStore
    private let usesWorkspaceDesign: Bool
    private let allowsSending: Bool
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.conversationPresentation) private var presentation
    @Environment(\.isIPadPaneVisible) private var isIPadPaneVisible
    @Environment(\.workspaceQuestionPanelPresented) private var questionPanelPresented
    @Environment(\.conversationComposerFocus) private var conversationFocus
    @ScaledMetric(relativeTo: .title2) private var controlIconSide: CGFloat = 22
    @ScaledMetric(relativeTo: .caption) var attachmentIconSide: CGFloat = 12
    @ScaledMetric(relativeTo: .body) var menuIconSide: CGFloat = 17
    @ScaledMetric(relativeTo: .callout) private var suggestedPromptIconSide: CGFloat = 16
    private let sendArrowScale: CGFloat = 0.75

    @AppStorage(SteerByDefaultPreference.key) private var steerByDefault = SteerByDefaultPreference.defaultValue
    @State private var localFocus = false
    @State private var textViewHeight: CGFloat = Constants.Conversation.Composer.minimumTextViewHeight
    @State private var isPhotoPickerPresented: Bool = false
    @State private var isFilePickerPresented: Bool = false
    @State private var skillCompletion = ComposerSkillCompletion()
    @State private var caretOffset: Int?
    @Environment(\.scenePhase) private var scenePhase

    #if os(visionOS)
    @State private var dictation = SpeechDictationController()
    @State private var dictationSession: DictationSession?
    #else
    @AppStorage(ComposerInputMode.key, store: PersistenceManager.shared.defaults) private var inputMode = ComposerInputMode.keyboard
    @State private var voice = VoiceDictationController()
    #endif

    init(
        viewModel: ConversationViewModel,
        store: ConversationStore,
        usesWorkspaceDesign: Bool = false,
        allowsSending: Bool = true
    ) {
        self.viewModel = viewModel
        self.store = store
        self.usesWorkspaceDesign = usesWorkspaceDesign
        self.allowsSending = allowsSending
    }

    private var focusBinding: Binding<Bool> { conversationFocus ?? $localFocus }

    private var isFocused: Bool {
        get { focusBinding.wrappedValue }
        nonmutating set { focusBinding.wrappedValue = newValue }
    }

    var isConnectionReadyForSending: Bool { viewModel.connection.connectionState == .connected }

    var body: some View {
        IPadTypingFocusRow(isFocused: focusBinding) { VStack(spacing: 0) { skillChips; inputContent } }
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $viewModel.selectedPhotoItems,
            maxSelectionCount: viewModel.photoPickerMaxSelectionCount,
            matching: viewModel.photoPickerFilter
        )
        .onChange(of: goalCommandAvailable, initial: true) { _, available in
            skillCompletion.builtInCommands = available ? [.goal] : []
        }
        .onChange(of: viewModel.selectedPhotoItems) { _, _ in
            viewModel.loadSelectedPhotos()
        }
        #if !os(visionOS)
        .onDisappear {
            viewModel.cancelPhotoImport()
            voice.finish()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background { voice.finish() }
        }
        .onChange(of: viewModel.messageText.isEmpty) { _, isEmpty in
            if isEmpty { caretOffset = nil }
        }
        #endif
        .fileImporter(
            isPresented: $isFilePickerPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            do { try viewModel.addFiles(result.get()) } catch { viewModel.reportFileImportFailure(error) }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { isFocused = false }
        }
        .onChange(of: isIPadPaneVisible) { _, visible in
            if presentation == .iPad, !visible { isFocused = false }
        }
        .onChange(of: questionPanelPresented) { _, presented in
            if presented { isFocused = false }
        }
        #if os(visionOS)
        .onDisappear {
            dictation.stop(reason: .viewDisappeared)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                dictation.stop(reason: .sceneInactive)
            }
        }
        #endif
    }
}

private extension MessageInputView {
    var inputContent: some View {
        VStack(spacing: 0) {
            supplementalRows
            if usesWorkspaceDesign {
                workspaceComposer
            } else {
                inputRow
            }
        }
        .background {
            if usesWorkspaceDesign {
                WorkspaceComposerSurface(text: viewModel.messageText, hasAttachments: viewModel.hasPendingAttachments, isStreaming: store.isStreaming)
            } else {
                #if os(visionOS)
                Color.clear
                #else
                Theme.card(for: colorScheme).opacity(viewModel.showsLoadingState ? 0 : 1)
                #endif
            }
        }
    }

    @ViewBuilder private var workspaceComposer: some View {
        #if os(visionOS)
        workspaceRow()
        #else
        if !showsVoiceBar || hasDraft {
            workspaceRow(onDictate: dictateAction)
        }
        if showsVoiceBar {
            VoiceDictationBar(
                voice: voice,
                onTalk: { startDictation() },
                onKeyboard: { showKeyboard() },
                onStopResponse: voiceBarStopAction
            )
        }
        #endif
    }

    private func workspaceRow(onDictate: (() -> Void)? = nil) -> some View {
        WorkspaceComposerRow(
            text: $viewModel.messageText,
            isFocused: focusBinding,
            isStreaming: store.isStreaming,
            hasAttachments: viewModel.hasPendingAttachments,
            canSend: hasSendableContent,
            onSend: { sendCurrentMessage() },
            onStop: { stopResponse() },
            onPhotos: { isPhotoPickerPresented = true },
            onFiles: { isFilePickerPresented = true },
            sendMode: composerSendMode,
            onAlternateSend: alternateSendAction,
            photosEnabled: viewModel.isPhotosPickerEnabled,
            onPasteImages: viewModel.pasteImages,
            onCaretChange: updateCaretOffset,
            onDictate: onDictate,
            skillCompletion: skillCompletion
        )
    }

    private func stopResponse() {
        HapticManager.impact(.light)
        Task { await viewModel.stopStreaming() }
    }

    private var composerSendMode: WorkspaceComposerSendMode {
        guard viewModel.canSteerAgent else { return .send }
        return steerByDefault ? .steer : .queue
    }

    private var alternateSendAction: (() -> Void)? {
        guard viewModel.canSteerAgent else { return nil }
        return {
            let priority = AgentSteerPolicy.alternatePriority(
                canSteer: viewModel.canSteerAgent,
                steerByDefault: steerByDefault
            )
            sendCurrentMessage(priorityOverride: priority)
        }
    }

    private var goalCommandAvailable: Bool {
        viewModel.supportsConversationGoal && viewModel.connection.connectionState == .connected
    }

    @ViewBuilder var skillChips: some View {
        if isFocused, skillCompletion.context != nil { SkillSuggestionsView(completion: skillCompletion, workspaceId: viewModel.workspaceId, agentId: viewModel.agentId, connection: viewModel.connection) }
    }
    @ViewBuilder
    var supplementalRows: some View {
        #if os(visionOS)
        if !viewModel.suggestedPrompts.isEmpty, !store.isStreaming {
            suggestedPromptChipsRow
        }
        if let hint = dictation.unavailabilityHint {
            dictationHintRow(hint)
        }
        #endif
        if viewModel.isLoadingPhotos {
            ProgressView("Loading attachments…")
                .padding(.top, Constants.Conversation.Composer.pendingImagesTopPadding)
        }
        if !viewModel.pendingImages.isEmpty {
            pendingImagesRow
        }
        if !viewModel.pendingFiles.isEmpty {
            pendingFilesRow
        }
    }

    var inputRow: some View {
        HStack(alignment: .center, spacing: Constants.Conversation.Composer.inputRowSpacing) {
            leadingControl
            textEditor
            #if os(visionOS)
            dictationButton
            #endif
            sendButtonStack
        }
        .padding(.horizontal, Constants.Conversation.Composer.inputRowHorizontalPadding)
        .padding(.vertical, Constants.Conversation.Composer.inputRowVerticalPadding)
    }

    @ViewBuilder
    var leadingControl: some View {
        if store.isStreaming {
            stopButton
        } else {
            attachmentMenu
        }
    }

    var stopButton: some View {
        Button {
            HapticManager.impact(.light)
            Task { await viewModel.stopStreaming() }
        } label: {
            Image(.stopFill)
                .resizable()
                .scaledToFit()
                .frame(width: controlIconSide, height: controlIconSide)
                .foregroundStyle(Theme.destructive(for: colorScheme))
                .frame(minWidth: Constants.Conversation.Composer.controlTarget, minHeight: Constants.Conversation.Composer.controlTarget)
                .visionHoverShape(Circle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .requiresLiveConnection()
        .accessibilityLabel("Stop response")
    }

    var attachmentMenu: some View {
        Menu {
            Button { isPhotoPickerPresented = true } label: {
                photosAttachmentLabel
            }
            .disabled(!viewModel.isPhotosPickerEnabled)
            Button { isFilePickerPresented = true } label: {
                filesAttachmentLabel
            }
        } label: {
            Image(.addCircle)
                .resizable()
                .scaledToFit()
                .frame(width: controlIconSide, height: controlIconSide)
                .foregroundStyle(Theme.mutedForeground(for: colorScheme))
                .frame(
                    minWidth: Constants.Conversation.Composer.controlTarget,
                    minHeight: Constants.Conversation.Composer.controlTarget
                )
                .visionHoverShape(Circle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel("Add Attachment")
    }

    var textEditor: some View {
        ZStack(alignment: .leading) {
            SubmittableTextView(
                text: $viewModel.messageText,
                isFocused: focusBinding,
                onSubmit: { sendCurrentMessage() },
                onAlternateSubmit: alternateSendAction,
                onPasteImages: viewModel.pasteImages,
                onHeightChange: updateTextViewHeight,
                onCaretChange: updateCaretOffset,
                skillCompletion: skillCompletion
            )
            .padding(.horizontal, Constants.Conversation.Composer.textEditorHorizontalPadding)
            .padding(.vertical, Constants.Conversation.Composer.fieldVerticalPadding)
            .frame(height: textViewHeight)
            if viewModel.messageText.isEmpty {
                Text("Message")
                    .foregroundStyle(Theme.mutedForeground(for: colorScheme))
                    .interFont(Constants.Typography.bodyS)
                    .padding(.horizontal, Constants.Conversation.Composer.placeholderHorizontalPadding)
                    .padding(.vertical, Constants.Conversation.Composer.placeholderVerticalPadding)
                    .allowsHitTesting(false)
            }
        }
        .background(Theme.muted(for: colorScheme).opacity(Constants.Conversation.Composer.fieldBackgroundOpacity))
        .clipShape(RoundedRectangle(cornerRadius: Constants.Conversation.Composer.fieldCornerRadius))
    }

    var hasSendableContent: Bool {
        (!viewModel.messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.hasPendingAttachments)
            && !viewModel.isUploadingFiles
            && !viewModel.isLoadingPhotos
            && viewModel.pendingGoalCommand == nil
            && isConnectionReadyForSending
            && allowsSending
            && !isDictating
    }

    private var isDictating: Bool {
        #if os(visionOS)
        false
        #else
        voice.isBusy
        #endif
    }

    private func updateTextViewHeight(_ naturalHeight: CGFloat) {
        textViewHeight = min(
            max(
                naturalHeight + Constants.Conversation.Composer.fieldVerticalPadding * 2,
                Constants.Conversation.Composer.minimumTextViewHeight
            ),
            Constants.Conversation.Composer.maximumTextViewHeight
        )
    }

    private func updateCaretOffset(_ offset: Int) {
        caretOffset = offset
    }

    var sendButtonStack: some View {
        VStack(spacing: Constants.Conversation.Composer.sendButtonStackSpacing) {
            if !store.isStreaming || hasSendableContent {
                sendButton
            }
        }
    }

    private var sendButton: some View {
        Button {
            sendCurrentMessage()
        } label: {
            Image(.arrowUp)
                .resizable()
                .scaledToFit()
                .frame(width: controlIconSide * sendArrowScale, height: controlIconSide * sendArrowScale)
                .foregroundStyle(hasSendableContent ? Theme.onAccent : Theme.card(for: colorScheme))
                .frame(width: controlIconSide, height: controlIconSide)
                .background {
                    Circle().fill(
                        hasSendableContent
                            ? Theme.accent
                            : Theme.mutedForeground(for: colorScheme)
                    )
                }
                .frame(
                    minWidth: Constants.Conversation.Composer.controlTarget,
                    minHeight: Constants.Conversation.Composer.controlTarget
                )
                .visionHoverShape(Circle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .disabled(!hasSendableContent)
        .contextMenu {
            if let alternateSendAction {
                Button(composerSendMode.alternateActionTitle, action: alternateSendAction)
            }
        }
        .requiresLiveConnection("Reconnect to send")
        .accessibilityLabel(composerSendMode.accessibilityLabel)
    }
}

private extension MessageInputView {
    #if os(visionOS)

    // MARK: - visionOS dictation & suggested prompts

    private var dictationButton: some View {
        Button {
            toggleDictation()
        } label: {
            Group {
                if dictation.isActive {
                    Image(.stopFill)
                        .resizable()
                        .scaledToFit()
                        .frame(width: controlIconSide, height: controlIconSide)
                } else {
                    Image(.audio)
                        .resizable()
                        .scaledToFit()
                        .frame(width: controlIconSide, height: controlIconSide)
                }
            }
                .foregroundStyle(
                    dictation.isActive
                        ? Theme.destructive(for: colorScheme)
                        : Theme.accentForeground(for: colorScheme)
                )
                .frame(
                    minWidth: Constants.Conversation.Composer.controlTarget,
                    minHeight: Constants.Conversation.Composer.controlTarget
                )
                .visionHoverShape(Circle())
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel(dictation.isActive ? "Stop dictation" : "Dictate")
    }

    private func toggleDictation() {
        HapticManager.impact(.light)
        if dictation.isActive {
            dictation.stop(reason: .userTapped)
            return
        }

        dictationSession = DictationSession(baseText: viewModel.messageText, insertionOffset: caretOffset)
        dictation.onTranscriptChange = { transcription, endsSegment in
            guard var session = dictationSession else { return }
            switch session.apply(transcription: transcription, endsSegment: endsSegment, to: viewModel.messageText) {
            case .merged(let text):
                viewModel.messageText = text
                dictationSession = session
                if endsSegment {
                    caretOffset = session.transcript.insertionOffset
                }
            case .diverged:
                dictationSession = nil
                dictation.stop(reason: .textEdited)
            }
        }
        dictation.onDidStop = { reason in
            if !reason.acceptsFinalResult {
                dictationSession = nil
            }
        }
        Task { await dictation.startRecording() }
    }

    private func dictationHintRow(_ hint: String) -> some View {
        HStack(spacing: Constants.Conversation.Composer.dictationHintSpacing) {
            Image(.audioMute)
                .resizable()
                .scaledToFit()
                .frame(width: attachmentIconSide, height: attachmentIconSide)
                .accessibilityHidden(true)
            Text(hint)
                .interFont(Constants.Typography.subtextXXS)
        }
        .foregroundStyle(Theme.mutedForeground(for: colorScheme))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Constants.Conversation.Composer.dictationHintHorizontalPadding)
        .padding(.top, Constants.Conversation.Composer.dictationHintTopPadding)
    }

    @ViewBuilder
    private var suggestedPromptChipsRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Constants.Conversation.Composer.suggestedPromptChipSpacing) {
                ForEach(viewModel.suggestedPrompts, id: \.self) { prompt in
                    Button {
                        Task { await viewModel.sendSuggestedPrompt(prompt) }
                    } label: {
                        HStack(spacing: Constants.Conversation.Composer.suggestedPromptContentSpacing) {
                            Image(.arrowRight)
                                .resizable()
                                .scaledToFit()
                                .frame(width: suggestedPromptIconSide, height: suggestedPromptIconSide)
                                .foregroundStyle(Theme.mutedForeground(for: colorScheme))
                                .accessibilityHidden(true)
                            Text(SuggestedPromptLinks.displayText(prompt))
                                .interFont(Constants.Typography.bodyS)
                                .lineLimit(Constants.Conversation.Composer.suggestedPromptLineLimit)
                                .foregroundStyle(Theme.foreground(for: colorScheme))
                                .allowsHitTesting(false)
                        }
                        .padding(.horizontal, Constants.Conversation.Composer.suggestedPromptHorizontalPadding)
                        .frame(minHeight: Constants.Conversation.Composer.suggestedPromptChipMinimumHeight)
                        .background(Theme.muted(for: colorScheme).opacity(Constants.Conversation.Composer.suggestedPromptBackgroundOpacity))
                        .clipShape(Capsule())
                        .visionHoverShape(Capsule())
                    }
                    .buttonStyle(IntentContentButtonStyle())
                }
            }
            .padding(.horizontal, Constants.Conversation.Composer.suggestedPromptsHorizontalPadding)
            .padding(.top, Constants.Conversation.Composer.suggestedPromptsTopPadding)
        }
        .scrollIndicators(.hidden)
        .requiresLiveConnection("Reconnect to send")
    }
    #endif
}

#if !os(visionOS)
private extension MessageInputView {
    // MARK: - Voice dictation

    var showsVoiceBar: Bool {
        voice.phase != .idle || (inputMode == .voice && !isFocused)
    }

    var hasDraft: Bool {
        !viewModel.messageText.isEmpty || viewModel.hasPendingAttachments
    }

    var dictateAction: (() -> Void)? {
        guard !showsVoiceBar else { return nil }
        return { beginDictation() }
    }

    var voiceBarStopAction: (() -> Void)? {
        guard store.isStreaming, !hasDraft else { return nil }
        return { stopResponse() }
    }

    func showKeyboard() {
        inputMode = .keyboard
        isFocused = true
    }

    func beginDictation() {
        inputMode = .voice
        isFocused = false
        startDictation()
    }

    func startDictation() {
        HapticManager.impact(.light)
        voice.start(on: viewModel.connection, workspaceId: viewModel.workspaceId) { insertTranscript($0) }
    }

    func insertTranscript(_ transcript: String) {
        let draft = DictationTranscript(baseText: viewModel.messageText, insertionOffset: caretOffset ?? .max)
        let (text, caret) = draft.merging(transcript)
        viewModel.messageText = text
        caretOffset = caret
    }
}
#endif

private extension MessageInputView {
    // MARK: - Actions

    private func sendCurrentMessage(priorityOverride: MessageSendPriority? = nil) {
        guard isConnectionReadyForSending, allowsSending else { return }
        #if os(visionOS)
        dictation.stop(reason: .send)
        #else
        guard !isDictating else { return }
        #endif

        let usesSystemDictation = UITextInputMode.activeInputModes.contains { $0.primaryLanguage == "dictation" }

        if usesSystemDictation {
            isFocused = false
        }

        DispatchQueue.main.async {
            guard !viewModel.isUploadingFiles, !viewModel.isLoadingPhotos,
                  isConnectionReadyForSending, allowsSending else { return }
            let text = viewModel.messageText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || viewModel.hasPendingAttachments else {
                isFocused = true
                return
            }
            HapticManager.impact(.medium)
            if viewModel.routesAsGoalCommand(text) {
                Task { await viewModel.sendGoalCommand(text) }
                return
            }
            let imagesToSend = viewModel.pendingImages
            viewModel.messageText = ""
            viewModel.pendingImages.removeAll()
            isFocused = false
            Task { await viewModel.sendMessage(text, images: imagesToSend, priority: priorityOverride) }
        }
    }
}
