import Foundation

// Each track owns a latest-wins request. A late provider callback cannot
// clear the current request or replace a more recently selected cover.
struct ArtworkRequestGate {
    private var active: [UUID: UUID] = [:]
    mutating func begin(for track: UUID) -> UUID {
        let token = UUID()
        active[track] = token
        return token
    }
    func isPending(for track: UUID) -> Bool { active[track] != nil }
    mutating func finish(for track: UUID, token: UUID) -> Bool {
        guard active[track] == token else { return false }
        active.removeValue(forKey: track)
        return true
    }
    mutating func cancel(for track: UUID) { active.removeValue(forKey: track) }
}
