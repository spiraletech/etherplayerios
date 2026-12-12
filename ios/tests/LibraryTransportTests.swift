import Foundation

@main
struct LibraryTransportTests {
    @MainActor static func main() throws {
        func check(_ condition: Bool, _ message: String) {
            if !condition { fatalError(message) }
            print("PASS: " + message)
        }
        func tryFileCount(_ directory: URL) -> Int {
            (try? FileManager.default.contentsOfDirectory(atPath: directory.path).count) ?? -1
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = root.appendingPathComponent("incoming")
        let documents = root.appendingPathComponent("documents")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let urls = try ["A.wav", "B.wav", "C.wav", "D.wav"].map { name -> URL in
            let url = incoming.appendingPathComponent(name)
            // Library import copies bytes; decoder playback is a device test.
            try Data(name.utf8).write(to: url)
            return url
        }
        let s = LibraryStore(documentsDirectory: documents)
        check(s.nextID() == nil && s.previousID() == nil, "Empty library")
        s.importAudio(urls: [urls[0]], copyOffline: true)
        let a = s.tracks[0].id
        s.playTrack(a)
        s.importAudio(urls: Array(urls.dropFirst()), copyOffline: true)
        let b = s.tracks[1].id, c = s.tracks[2].id, d = s.tracks[3].id
        check(s.selectedTrackID == a && s.queue == [a,b,c,d], "Import appends without changing selected track")
        check(s.nextID() == b && s.previousID() == d, "Next and previous wrap full library")
        let renamed = incoming.appendingPathComponent("renamed.wav")
        try FileManager.default.copyItem(at: urls[0], to: renamed)
        s.importAudio(urls: [urls[0], renamed, urls[1]], copyOffline: true)
        check(s.tracks.count == 4 && s.queue == [a,b,c,d], "Identical content reimport is a no-op")
        check(tryFileCount(s.mediaDirectory) == 4, "Duplicate files not copied")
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
        restored.importAudio(urls: [renamed], copyOffline: true)
        check(restored.tracks.count == 4 && restored.queue == [c,a,d], "Dedupe survives relaunch")
        let sameNameDir = root.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: sameNameDir, withIntermediateDirectories: true)
        let alternate = sameNameDir.appendingPathComponent("A.wav")
        try Data([9,8,7]).write(to: alternate)
        restored.importAudio(urls: [alternate], copyOffline: true)
        check(restored.tracks.count == 5 && tryFileCount(restored.mediaDirectory) == 5, "Different mix with same name is preserved")
        restored.removeFromLibrary(restored.tracks.last!.id)
        // Simulate original schema lacking queueSchema and missing imported tracks.
        let legacy: [String: Any] = ["tracks": try JSONSerialization.jsonObject(with: JSONEncoder().encode(s.tracks)),
            "queue": [a.uuidString, a.uuidString], "selectedTrackID": c.uuidString]
        try JSONSerialization.data(withJSONObject: legacy).write(to: documents.appendingPathComponent("etherplayer-library.json"))
        let migrated = LibraryStore(documentsDirectory: documents)
        check(Set(migrated.queue) == Set([a,b,c,d]) && migrated.queue.count == 4 && migrated.selectedTrackID == c, "Legacy queue repaired without duplicates")
        migrated.removeFromLibrary(c)
        check(!migrated.queue.contains(c) && migrated.selectedTrackID != c, "Library removal clears deleted identity")

        let linkDocs = root.appendingPathComponent("linkedDocuments")
        let linked = LibraryStore(documentsDirectory: linkDocs)
        linked.importAudio(urls: [urls[0], renamed])
        check(linked.tracks.count == 1 && linked.tracks[0].isLinked && tryFileCount(linked.mediaDirectory) == 0, "Reference import creates no audio copy")
        let linkedID = linked.tracks[0].id
        let reopened = LibraryStore(documentsDirectory: linkDocs)
        check(reopened.tracks.first?.id == linkedID, "Reference identity survives relaunch")
        let lease = try reopened.playbackLease(for: reopened.tracks[0])
        let originalBytes = try lease.coordinatedRead { try Data(contentsOf: $0) }
        check(originalBytes == Data("A.wav".utf8), "Bookmark resolves original bytes")
        reopened.removeFromLibrary(linkedID)
        check(FileManager.default.fileExists(atPath: urls[0].path), "Removing reference preserves original")
        reopened.linkFolder(incoming)
        check(reopened.tracks.count == 4 && tryFileCount(reopened.mediaDirectory) == 0, "Folder links audio without copies")
        let extra = incoming.appendingPathComponent("new.wav")
        try Data("new".utf8).write(to: extra)
        reopened.refreshLinkedFolders()
        check(reopened.tracks.count == 5, "Folder refresh finds new audio")
        let extraID = reopened.tracks.first(where: { $0.localFilename == "new.wav" })!.id
        reopened.removeFromLibrary(extraID)
        reopened.refreshLinkedFolders()
        check(reopened.tracks.count == 4 && FileManager.default.fileExists(atPath: extra.path), "Removed folder link stays excluded without deleting original")
        let folderTrack = reopened.tracks.first!
        let folderLease = try reopened.playbackLease(for: folderTrack)
        let folderBytes = try folderLease.coordinatedRead { try Data(contentsOf: $0) }
        check(!folderBytes.isEmpty, "Folder child resolves for playback")
        let offlineSource = folderLease.url
        reopened.importAudio(urls: [offlineSource], copyOffline: true)
        check(reopened.track(id: folderTrack.id)?.isLinked == false && tryFileCount(reopened.mediaDirectory) == 1, "Explicit offline copy preserves track identity")
        let missing = incoming.appendingPathComponent("missing.wav")
        try Data("missing".utf8).write(to: missing)
        reopened.importAudio(urls: [missing])
        let missingID = reopened.tracks.last!.id
        try FileManager.default.removeItem(at: missing)
        let missingRestored = LibraryStore(documentsDirectory: linkDocs)
        check(missingRestored.track(id: missingID) != nil, "Unavailable linked file keeps library metadata")
        let replacement = incoming.appendingPathComponent("replacement.wav")
        try Data("replacement".utf8).write(to: replacement)
        try missingRestored.relink(missingID, to: replacement)
        let replacementLease = try missingRestored.playbackLease(for: missingRestored.track(id: missingID)!)
        let replacementBytes = try replacementLease.coordinatedRead { try Data(contentsOf: $0) }
        check(replacementBytes == Data("replacement".utf8) && tryFileCount(missingRestored.mediaDirectory) == 1, "Relink restores identity without copying")
        // The store's commit step receives the already-normalized bytes.
        let cover = Data("normalized-cover-fixture".utf8)
        var previousCover: URL?
        var replacementsOK = true
        for _ in 0..<10 {
            try missingRestored.saveArtwork(cover, for: missingID)
            let current = missingRestored.artworkURL(for: missingRestored.track(id: missingID)!)!
            let persisted = try Data(contentsOf: current)
            replacementsOK = replacementsOK && persisted == cover && tryFileCount(missingRestored.artworkDirectory) == 1
            if let previousCover { replacementsOK = replacementsOK && !FileManager.default.fileExists(atPath: previousCover.path) }
            previousCover = current
        }
        check(replacementsOK, "Repeated artwork commits retain exactly one derivative")
        let coverReload = LibraryStore(documentsDirectory: linkDocs)
        check(coverReload.artworkURL(for: coverReload.track(id: missingID)!) == previousCover, "Latest artwork survives relaunch")
        check(coverReload.track(id: missingID)?.isLinked == true && tryFileCount(coverReload.mediaDirectory) == 1, "Artwork replacement leaves audio references unchanged")
    }
}
