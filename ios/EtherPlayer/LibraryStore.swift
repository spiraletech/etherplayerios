import Foundation
import Combine
import CryptoKit

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [EPTrack] = []
    @Published private(set) var queue: [UUID] = []
    @Published var selectedTrackID: UUID?
    @Published private(set) var linkedFolders: [EPLinkedFolder] = []
    @Published private(set) var importNotice: String?

    private struct Snapshot: Codable {
        var tracks: [EPTrack]
        var queue: [UUID]
        var selectedTrackID: UUID?
        var queueSchema: Int? = nil
        var linkedFolders: [EPLinkedFolder]? = nil
    }

    private let fileManager = FileManager.default

    private let documentsOverride: URL?

    init(documentsDirectory: URL? = nil) {
        self.documentsOverride = documentsDirectory
        try? fileManager.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        load()
    }

    var documentsDirectory: URL {
        documentsOverride ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    var mediaDirectory: URL { documentsDirectory.appendingPathComponent("EtherPlayerMedia", isDirectory: true) }
    var artworkDirectory: URL { documentsDirectory.appendingPathComponent("EtherPlayerArtwork", isDirectory: true) }
    private var snapshotURL: URL { documentsDirectory.appendingPathComponent("etherplayer-library.json") }

    func mediaURL(for track: EPTrack) -> URL {
        mediaDirectory.appendingPathComponent(track.localFilename)
    }

    func artworkURL(for track: EPTrack) -> URL? {
        guard let name = track.artworkFilename else { return nil }
        return artworkDirectory.appendingPathComponent(name)
    }

    func track(id: UUID?) -> EPTrack? {
        guard let id else { return nil }
        return tracks.first(where: { $0.id == id })
    }

    func index(of id: UUID) -> Int? { tracks.firstIndex(where: { $0.id == id }) }

    func queueTracks() -> [EPTrack] {
        queue.compactMap { id in tracks.first(where: { $0.id == id }) }
    }

    func playbackLease(for track: EPTrack) throws -> EPFileLease {
        if let folderID = track.folderID, let relative = track.relativePath {
            guard let folder = linkedFolders.first(where: { $0.id == folderID }),
                  !relative.hasPrefix("/"), !relative.split(separator: "/").contains("..") else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            let root = try EPFileLease.resolve(folder.bookmark)
            return EPFileLease(url: root.appendingPathComponent(relative), scopeURL: root)
        }
        if let bookmark = track.fileBookmark {
            return EPFileLease(url: try EPFileLease.resolve(bookmark))
        }
        return EPFileLease(url: mediaURL(for: track))
    }

    private func indexDigests() -> [String: UUID] {
        var known: [String: UUID] = [:]
        for i in tracks.indices {
            if tracks[i].contentDigest == nil,
               let lease = try? playbackLease(for: tracks[i]),
               let digest = try? lease.coordinatedRead({ try audioDigest($0) }) {
                tracks[i].contentDigest = digest
            }
            if let digest = tracks[i].contentDigest, known[digest] == nil { known[digest] = tracks[i].id }
        }
        return known
    }

    func importAudio(urls: [URL], copyOffline: Bool = false) {
        var known = indexDigests()
        var added = 0, skipped = 0, failed = 0
        for source in urls {
            let lease = EPFileLease(url: source)
            do {
                if try register(lease: lease, folderID: nil, relative: nil, copyOffline: copyOffline, known: &known) {
                    added += 1
                } else { skipped += 1 }
            } catch {
                failed += 1
                print("EtherPlayer import failed: \(error)")
            }
        }
        save()
        importNotice = "\(added) added or updated • \(skipped) already present • \(failed) unavailable"
    }

    private func register(lease: EPFileLease, folderID: UUID?, relative: String?, copyOffline: Bool,
                          known: inout [String: UUID]) throws -> Bool {
        let source = lease.url
        let digest = try lease.coordinatedRead { try audioDigest($0) }
        if let id = known[digest], let idx = index(of: id) {
            // Explicit offline action may promote a linked item to an owned copy.
            // UUID, metadata and queue position are preserved.
            if copyOffline, tracks[idx].isLinked {
                let name = try copyMedia(lease)
                tracks[idx].localFilename = name
                tracks[idx].fileBookmark = nil
                tracks[idx].folderID = nil
                tracks[idx].relativePath = nil
                return true
            }
            return false
        }
        var item = EPTrack(localFilename: source.lastPathComponent,
                           title: source.deletingPathExtension().lastPathComponent)
        item.contentDigest = digest
        if copyOffline {
            item.localFilename = try copyMedia(lease)
        } else if let folderID, let relative {
            item.folderID = folderID
            item.relativePath = relative
        } else {
            item.fileBookmark = try EPFileLease.bookmark(source)
        }
        tracks.append(item)
        known[digest] = item.id
        queue.append(item.id)
        if selectedTrackID == nil { selectedTrackID = item.id }
        return true
    }

    private func copyMedia(_ lease: EPFileLease) throws -> String {
        let name = uniqueFilename(for: lease.url.lastPathComponent, in: mediaDirectory)
        let destination = mediaDirectory.appendingPathComponent(name)
        try lease.coordinatedRead { try fileManager.copyItem(at: $0, to: destination) }
        return name
    }

    func linkFolder(_ url: URL) {
        let lease = EPFileLease(url: url)
        do {
            let bookmark = try EPFileLease.bookmark(lease.url)
            if let idx = linkedFolders.firstIndex(where: {
                (try? EPFileLease.resolve($0.bookmark).standardizedFileURL) == url.standardizedFileURL
            }) {
                linkedFolders[idx].bookmark = bookmark
            } else {
                linkedFolders.append(EPLinkedFolder(name: url.lastPathComponent, bookmark: bookmark))
            }
            save()
            refreshLinkedFolders()
        } catch { importNotice = "Folder could not be linked: \(error.localizedDescription)" }
    }

    func refreshLinkedFolders() {
        guard !linkedFolders.isEmpty else { return }
        var known = indexDigests()
        var added = 0, failed = 0
        let audioExtensions: Set<String> = ["wav","wave","mp3","m4a","aac","aif","aiff","aifc","caf","flac","alac","mp4"]
        for folder in linkedFolders {
            do {
                let root = try EPFileLease.resolve(folder.bookmark)
                let rootLease = EPFileLease(url: root)
                // Keep the root grant open across traversal and file reads.
                let candidates: [URL] = try rootLease.coordinatedRead { directory in
                    guard let enumerator = fileManager.enumerator(at: directory,
                        includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
                        throw CocoaError(.fileReadNoSuchFile)
                    }
                    return enumerator.compactMap { entry -> URL? in
                        guard let url = entry as? URL,
                              audioExtensions.contains(url.pathExtension.lowercased()),
                              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                        return url
                    }.sorted { $0.path < $1.path }
                }
                let prefix = root.standardizedFileURL.path + "/"
                let existingPaths = Set(tracks.filter { $0.folderID == folder.id }.compactMap(\.relativePath))
                for url in candidates {
                    let path = url.standardizedFileURL.path
                    guard path.hasPrefix(prefix) else { continue }
                    let relative = String(path.dropFirst(prefix.count))
                    guard !existingPaths.contains(relative), !folder.excludedPaths.contains(relative) else { continue }
                    do {
                        let lease = EPFileLease(url: url, scopeURL: rootLease.url)
                        if try register(lease: lease, folderID: folder.id, relative: relative,
                                        copyOffline: false, known: &known) { added += 1 }
                    } catch { failed += 1 }
                }
                withExtendedLifetime(rootLease) {}
            } catch { failed += 1 }
        }
        save()
        if added > 0 || failed > 0 { importNotice = "Folder refresh: \(added) new • \(failed) unavailable" }
    }

    func relink(_ id: UUID, to url: URL) throws {
        guard let idx = index(of: id), tracks[idx].isLinked else { return }
        let lease = EPFileLease(url: url)
        let digest = try lease.coordinatedRead { try audioDigest($0) }
        // Explicit relink is a replacement of the selected reference, not an import.
        if let other = tracks.first(where: { $0.id != id && $0.contentDigest == digest }) {
            throw NSError(domain: "ETHERLINK", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "This file is already linked as " + other.displayTitle])
        }
        let bookmark = try EPFileLease.bookmark(url)
        excludeFolderPath(for: tracks[idx])
        tracks[idx].fileBookmark = bookmark
        tracks[idx].folderID = nil
        tracks[idx].relativePath = nil
        tracks[idx].contentDigest = digest
        tracks[idx].localFilename = url.lastPathComponent
        save()
    }

    private func excludeFolderPath(for track: EPTrack) {
        if let folderID = track.folderID, let relative = track.relativePath,
           let idx = linkedFolders.firstIndex(where: { $0.id == folderID }) {
            linkedFolders[idx].excludedPaths.insert(relative)
        }
    }

    func importArtwork(url: URL, for trackID: UUID) throws {
        let lease = EPFileLease(url: url)
        let normalized = try lease.coordinatedRead { try ArtworkFitter.normalize(url: $0) }
        try saveArtwork(normalized, for: trackID)
    }

    func importArtwork(data: Data, for trackID: UUID) throws {
        try saveArtwork(ArtworkFitter.normalize(data: data), for: trackID)
    }

    // Accept only the normalized derivative from the artwork pipeline.
    func saveArtwork(_ data: Data, for trackID: UUID) throws {
        guard let idx = index(of: trackID) else { throw CocoaError(.fileNoSuchFile) }
        let previous = tracks[idx].artworkFilename
        let name = "\(trackID.uuidString)-\(UUID().uuidString).jpg"
        let destination = artworkDirectory.appendingPathComponent(name)
        try data.write(to: destination, options: .atomic)
        tracks[idx].artworkFilename = name
        guard save() else {
            tracks[idx].artworkFilename = previous
            try? fileManager.removeItem(at: destination)
            throw CocoaError(.fileWriteUnknown)
        }
        // Only remove an old app-owned artwork derivative after the new
        // metadata snapshot has been successfully committed.
        if let previous, previous != name,
           !tracks.contains(where: { $0.artworkFilename == previous }),
           URL(fileURLWithPath: previous).lastPathComponent == previous {
            try? fileManager.removeItem(at: artworkDirectory.appendingPathComponent(previous))
        }
    }

    func playTrack(_ id: UUID, enqueueRest: Bool = true) {
        guard index(of: id) != nil else { return }
        selectedTrackID = id
        if enqueueRest {
            queue = tracks.map(\.id)
        } else if !queue.contains(id) {
            queue.append(id)
        }
        save()
    }

    func playNext(_ id: UUID) {
        guard index(of: id) != nil, id != selectedTrackID else { return }
        queue.removeAll { $0 == id }
        if let current = selectedTrackID {
            if !queue.contains(current) { queue.insert(current, at: 0) }
            let currentIndex = queue.firstIndex(of: current)!
            queue.insert(id, at: currentIndex + 1)
        } else {
            queue.insert(id, at: 0)
        }
        save()
    }

    func nextID() -> UUID? {
        guard !queue.isEmpty else { return nil }
        guard let current = selectedTrackID, let idx = queue.firstIndex(of: current) else { return queue.first }
        return queue[(idx + 1) % queue.count]
    }

    func previousID() -> UUID? {
        guard !queue.isEmpty else { return nil }
        guard let current = selectedTrackID, let idx = queue.firstIndex(of: current) else { return queue.first }
        return queue[(idx - 1 + queue.count) % queue.count]
    }

    func moveQueue(from source: IndexSet, to destination: Int) {
        let indexes = source.sorted().filter { queue.indices.contains($0) }
        let moving = indexes.map { queue[$0] }
        for index in indexes.reversed() { queue.remove(at: index) }
        let removedBefore = indexes.filter { $0 < destination }.count
        let insertion = max(0, min(queue.count, destination - removedBefore))
        queue.insert(contentsOf: moving, at: insertion)
        save()
    }

    func removeQueue(at offsets: IndexSet) {
        // Removing upcoming items must not change the identity of sounding audio.
        // Keep the current item as the transport anchor.
        for index in offsets.sorted(by: >) where queue.indices.contains(index) {
            if queue[index] != selectedTrackID { queue.remove(at: index) }
        }
        save()
    }

    func updateMetadata(_ updated: EPTrack) {
        guard let idx = index(of: updated.id) else { return }
        // Metadata edits must not restore outdated storage pointers from a draft.
        var merged = updated
        merged.localFilename = tracks[idx].localFilename
        merged.fileBookmark = tracks[idx].fileBookmark
        merged.folderID = tracks[idx].folderID
        merged.relativePath = tracks[idx].relativePath
        merged.contentDigest = tracks[idx].contentDigest
        merged.artworkFilename = tracks[idx].artworkFilename
        tracks[idx] = merged
        save()
    }

    func removeFromLibrary(_ id: UUID) {
        guard let idx = index(of: id) else { return }
        let doomed = tracks[idx]
        if doomed.isLinked { excludeFolderPath(for: doomed) }
        else { try? fileManager.removeItem(at: mediaURL(for: doomed)) }
        if let art = artworkURL(for: doomed) { try? fileManager.removeItem(at: art) }
        tracks.remove(at: idx)
        queue.removeAll(where: { $0 == id })
        if selectedTrackID == id { selectedTrackID = queue.first ?? tracks.first?.id }
        save()
    }

    @discardableResult
    func save() -> Bool {
        let snapshot = Snapshot(tracks: tracks, queue: queue, selectedTrackID: selectedTrackID, queueSchema: 1, linkedFolders: linkedFolders)
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: snapshotURL, options: .atomic)
            return true
        } catch {
            print("EtherPlayer library save failed: \(error)")
            return false
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        linkedFolders = snapshot.linkedFolders ?? []
        // Missing linked originals remain in the library for relinking.
        tracks = snapshot.tracks.filter { $0.isLinked || fileManager.fileExists(atPath: mediaURL(for: $0).path) }
        let valid = Set(tracks.map(\.id))
        var seen = Set<UUID>()
        queue = snapshot.queue.filter { valid.contains($0) && seen.insert($0).inserted }
        selectedTrackID = snapshot.selectedTrackID.flatMap { valid.contains($0) ? $0 : nil } ?? queue.first ?? tracks.first?.id
        // One-time repair of legacy truncated queues; preserve explicit edits thereafter.
        if snapshot.queueSchema == nil {
            queue += tracks.map(\.id).filter { seen.insert($0).inserted }
        }
        if let selectedTrackID, !queue.contains(selectedTrackID) { queue.insert(selectedTrackID, at: 0) }
        if snapshot.queueSchema == nil { save() }
    }

    private func audioDigest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func uniqueFilename(for proposed: String, in directory: URL) -> String {
        let source = URL(fileURLWithPath: proposed)
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = proposed
        var serial = 2
        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(serial)" : "\(base) \(serial).\(ext)"
            serial += 1
        }
        return candidate
    }
}
