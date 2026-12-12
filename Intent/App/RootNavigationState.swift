import SwiftUI

struct RootNavigationState {
    enum ConversationPhase: Equatable {
        case hidden
        case pendingAfterWorkspaceDetail
        case presented
        case repushing
    }

    enum CompactNotePhase: Equatable {
        case hidden
        case pendingAfterWorkspaceDetail
        case presented
    }

    enum WorkspaceHost: Equatable {
        case list
        case pullRequest
    }

    var showingWorkspaceDetail = false
    var workspaceHost: WorkspaceHost = .list
    var conversationPhase: ConversationPhase = .hidden
    var conversationTarget: ConversationDestinationView.Target?
    var compactNotePhase: CompactNotePhase = .hidden
    var compactNoteTarget: NoteDestination?
    var handledConversationRequestId = 0
    var noteStack = NavigationPath()

    var isShowingConversation: Bool {
        get { conversationPhase == .presented }
        set {
            if newValue {
                conversationPhase = .presented
            } else if conversationPhase != .repushing {
                conversationPhase = .hidden
            }
        }
    }

    var isShowingCompactNoteDetail: Bool {
        get { compactNotePhase == .presented }
        set { compactNotePhase = newValue ? .presented : .hidden }
    }

    var isRepushingConversation: Bool {
        conversationPhase == .repushing
    }

    mutating func clearNotes() {
        if !noteStack.isEmpty { noteStack = NavigationPath() }
        if compactNotePhase != .hidden { compactNotePhase = .hidden }
    }

    mutating func hideConversation() {
        if conversationPhase != .hidden { conversationPhase = .hidden }
    }

    mutating func reset() {
        if showingWorkspaceDetail { showingWorkspaceDetail = false }
        if workspaceHost != .list { workspaceHost = .list }
        if conversationPhase != .hidden { conversationPhase = .hidden }
        if compactNotePhase != .hidden { compactNotePhase = .hidden }
        if !noteStack.isEmpty { noteStack = NavigationPath() }
    }
}
