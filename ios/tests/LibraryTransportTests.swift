import Foundation

@main
struct LibraryTransportTests {
    @MainActor static func main() throws {
        func check(_ condition: Bool, _ message: String) {
            if !condition { fatalError(message) }
            print("PASS: " + message)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = root.appendingPathComponent("incoming")
        let documents = root.appendingPathComponent("documents")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let urls = try ["A.wav", "B.wav", "C.wav", "D.wav"].map { name -> URL in
            let url = incoming.appendingPathComponent(name)
            // Library import copies bytes; decoder playback is a device test.
            try Data([1,2,3]).write(to: url)
            return url
        }
        let s = LibraryStore(documentsDirectory: documents)
        check(s.nextID() == nil && s.previousID() == nil, "Empty library")
        s.importAudio(urls: [urls[0]])
        let a = s.tracks[0].id
        s.playTrack(a)
        s.importAudio(urls: Array(urls.dropFirst()))
        let b = s.tracks[1].id, c = s.tracks[2].id, d = s.tracks[3].id
        check(s.selectedTrackID == a && s.queue == [a,b,c,d], "Import appends without changing selected track")
        check(s.nextID() == b && s.previousID() == d, "Next and previous wrap full library")
        s.playTrack(d)
        check(s.nextID() == a && s.previousID() == c, "Play last still includes earlier tracks")
        s.playTrack(c)
        s.playNext(a)
        check(s.queue == [b,c,a,d] && s.nextID() == a, "Play Next recalculates current index")
        s.playNext(c)
        check(s.queue == [b,c,a,d], "Play Next current is no-op")
        s.removeQueue(at: IndexSet([0,1]))
        check(s.selectedTrackID == c && s.queue == [c,a,d], "Queue removal preserves current track")
        let restored = LibraryStore(documentsDirectory: documents)
        check(restored.queue == [c,a,d] && restored.selectedTrackID == c, "Intentional queue edits persist")
        // Simulate original schema lacking queueSchema and missing imported tracks.
        let legacy: [String: Any] = ["tracks": try JSONSerialization.jsonObject(with: JSONEncoder().encode(s.tracks)),
            "queue": [a.uuidString, a.uuidString], "selectedTrackID": c.uuidString]
        try JSONSerialization.data(withJSONObject: legacy).write(to: documents.appendingPathComponent("etherplayer-library.json"))
        let migrated = LibraryStore(documentsDirectory: documents)
        check(Set(migrated.queue) == Set([a,b,c,d]) && migrated.queue.count == 4 && migrated.selectedTrackID == c, "Legacy queue repaired without duplicates")
        migrated.removeFromLibrary(c)
        check(!migrated.queue.contains(c) && migrated.selectedTrackID != c, "Library removal clears deleted identity")
    }
}
