import Foundation

/// Each load owns one publication window. A selection closes it synchronously,
/// even when the user returns to the same path before the old load finishes.
struct DashboardRefreshOrder {
    enum Update {
        case local(String)
        case final(String)
        case failure
    }

    private(set) var generation = UUID()
    private var acceptingUpdates = false
    private var requestedPath: String?
    private var loadingPath: String?

    mutating func select(_ path: String) {
        generation = UUID()
        requestedPath = path
        acceptingUpdates = false
    }

    mutating func begin() -> UUID {
        generation = UUID()
        loadingPath = requestedPath
        acceptingUpdates = true
        return generation
    }

    mutating func accept(_ update: Update, from request: UUID) -> Bool {
        guard request == generation, acceptingUpdates else { return false }
        switch update {
        case .local(let path):
            guard loadingPath == nil || loadingPath == path else { return false }
            loadingPath = path
            return true
        case .final(let path):
            acceptingUpdates = false
            return loadingPath == nil || loadingPath == path
        case .failure:
            acceptingUpdates = false
            return true
        }
    }
}
