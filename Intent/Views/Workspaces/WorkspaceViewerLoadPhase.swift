import Foundation

enum WorkspaceViewerLoadPhase: Equatable {
    case awaitingConnection
    case failed(String)
    case loaded
    case loading

    static func failure(_ error: any Error) -> Self {
        DiagnosticErrorOwnership.alertMessage(for: error).map(Self.failed) ?? .awaitingConnection
    }

    var showsLoading: Bool {
        switch self {
        case .loading, .awaitingConnection: true
        case .failed, .loaded: false
        }
    }

    var retriesOnReconnect: Bool {
        switch self {
        case .awaitingConnection, .failed: true
        case .loading, .loaded: false
        }
    }
}
