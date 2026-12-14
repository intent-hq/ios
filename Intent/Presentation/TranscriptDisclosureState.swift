import SwiftUI

@MainActor
final class TranscriptDisclosureStore {
    private var rows: [String: TranscriptDisclosureState] = [:]

    func state(for messageID: String) -> TranscriptDisclosureState {
        if let state = rows[messageID] { return state }
        let state = TranscriptDisclosureState()
        rows[messageID] = state
        return state
    }

    func retainMessages(withIDs messageIDs: Set<String>) {
        rows = rows.filter { messageIDs.contains($0.key) }
    }
}

@MainActor @Observable
final class TranscriptDisclosureState {
    enum DisclosureKey: Hashable {
        case agentMessage
        case automatedWake
        case attentionNotice
        case tool(String)
        case toolInput(String)
        case thinking(String)
        case group(String)
        case turnFold
    }

    var values: [DisclosureKey: Bool] = [:]
    @ObservationIgnored private var children: [String: TranscriptDisclosureState] = [:]

    func child(for messageID: String) -> TranscriptDisclosureState {
        if let state = children[messageID] { return state }
        let state = TranscriptDisclosureState()
        children[messageID] = state
        return state
    }
}

extension EnvironmentValues {
    @Entry var transcriptDisclosureState: TranscriptDisclosureState?
}

struct TranscriptDisclosure: DynamicProperty {
    @Environment(\.transcriptDisclosureState) private var retained
    @State private var local: [TranscriptDisclosureState.DisclosureKey: Bool] = [:]

    func binding(for key: TranscriptDisclosureState.DisclosureKey, default defaultValue: Bool = false) -> Binding<Bool> {
        Binding(
            get: { retained?.values[key] ?? local[key] ?? defaultValue },
            set: { value in
                if let retained { retained.values[key] = value } else { local[key] = value }
            }
        )
    }
}
