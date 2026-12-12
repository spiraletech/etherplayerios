import Foundation
import MediaPlayer
import UIKit
import UniformTypeIdentifiers

@MainActor
final class PlayerModel: ObservableObject {
    let store = LibraryStore()
    let audio = AudioEngine()
    private var loadedTrackID: UUID?
    private var playbackLease: EPFileLease?
    @Published var playbackError: String?
    @Published private(set) var artworkPending: Set<UUID> = []
    @Published private(set) var artworkMessages: [UUID: String] = [:]
    private var artworkGate = ArtworkRequestGate()
    private let artworkWorker = DispatchQueue(label: "com.ethertech.etherplayer.artwork", qos: .userInitiated)

    @Published var screen: EPScreen = .hero
    @Published var browseMode: EPBrowseMode = .music
    @Published var editingTrackID: UUID?

    init() {
        audio.onFinished = { [weak self] in
            Task { @MainActor in self?.next() }
        }
        configureRemoteCommands()
    }

    var currentTrack: EPTrack? { store.track(id: store.selectedTrackID) }
    var editingTrack: EPTrack? { store.track(id: editingTrackID ?? store.selectedTrackID) }

    func play(_ track: EPTrack, enqueueRest: Bool = true) {
        do {
            let lease = try store.playbackLease(for: track)
            try lease.coordinatedRead { try audio.load(url: $0, autoplay: true) }
            playbackLease = lease
            loadedTrackID = track.id
            store.playTrack(track.id, enqueueRest: enqueueRest)
            updateNowPlaying()
        } catch {
            playbackError = "Unable to play \(track.displayTitle). Check that the original file is available, or use Relink File. \(error.localizedDescription)"
        }
    }

    func playID(_ id: UUID, enqueueRest: Bool = false) {
        guard let track = store.track(id: id) else { return }
        play(track, enqueueRest: enqueueRest)
    }

    func importAudio(urls: [URL], copyOffline: Bool = false) {
        store.importAudio(urls: urls, copyOffline: copyOffline)
        if loadedTrackID == nil { updateNowPlaying() }
    }

    func removeFromLibrary(_ id: UUID) {
        cancelArtwork(for: id)
        artworkMessages.removeValue(forKey: id)
        if loadedTrackID == id {
            audio.unload()
            playbackLease = nil
            loadedTrackID = nil
        }
        store.removeFromLibrary(id)
        updateNowPlaying()
    }

    func relink(_ id: UUID, to url: URL) {
        do {
            try store.relink(id, to: url)
            if loadedTrackID == id {
                audio.unload()
                playbackLease = nil
                loadedTrackID = nil
            }
            updateNowPlaying()
        } catch { playbackError = error.localizedDescription }
    }

    func togglePlayback() {
        if audio.isPlaying {
            audio.pause()
        } else {
            resumePlayback()
            return
        }
        updateNowPlaying()
    }

    func resumePlayback() {
        if let track = currentTrack, loadedTrackID != track.id {
            play(track, enqueueRest: false)
        } else {
            audio.play()
            updateNowPlaying()
        }
    }

    func next() {
        guard let id = store.nextID() else { return }
        playID(id)
    }

    func previous() {
        if loadedTrackID == store.selectedTrackID, audio.position > 3 {
            audio.seek(to: 0)
            updateNowPlaying()
            return
        }
        guard let id = store.previousID() else { return }
        playID(id)
    }

    func seek(to seconds: Double) {
        guard loadedTrackID != nil, loadedTrackID == store.selectedTrackID else { return }
        audio.seek(to: seconds)
        updateNowPlaying()
    }

    func playNext(_ track: EPTrack) { store.playNext(track.id) }

    func openSettings(for track: EPTrack? = nil) {
        editingTrackID = track?.id ?? store.selectedTrackID
        screen = .settings
    }

    func saveMetadata(_ track: EPTrack) {
        store.updateMetadata(track)
        editingTrackID = track.id
        if store.selectedTrackID == track.id { updateNowPlaying() }
    }

    func cancelArtwork(for id: UUID) {
        artworkGate.cancel(for: id)
        artworkPending.remove(id)
        artworkMessages.removeValue(forKey: id)
    }

    func importArtwork(_ selection: ArtworkSelection, for id: UUID) {
        guard store.track(id: id) != nil else { return }
        let token = artworkGate.begin(for: id)
        artworkPending.insert(id)
        artworkMessages.removeValue(forKey: id)
        let worker = artworkWorker
        let complete: (Result<Data, Error>) -> Void = { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                self?.finishArtwork(result, for: id, token: token)
            }
        }
        switch selection {
        case .file(let lease):
            worker.async {
                complete(autoreleasepool {
                    Result { try lease.coordinatedRead { try ArtworkFitter.normalize(url: $0) } }
                })
            }
        case .photo(let provider):
            guard let type = provider.registeredTypeIdentifiers.first(where: {
                UTType($0)?.conforms(to: .image) == true
            }) else {
                complete(.failure(CocoaError(.fileReadCorruptFile)))
                return
            }
            provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
                guard let data else {
                    complete(.failure(error ?? CocoaError(.fileReadUnknown)))
                    return
                }
                worker.async {
                    complete(autoreleasepool { Result { try ArtworkFitter.normalize(data: data) } })
                }
            }
        }
        // Even if the system provider never responds, no permanent busy state.
        // A subsequent selection can supersede this request immediately.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, self.artworkGate.finish(for: id, token: token) else { return }
            self.artworkPending.remove(id)
            self.artworkMessages[id] = "Photo or file took too long. Choose it again."
        }
    }

    private func finishArtwork(_ result: Result<Data, Error>, for id: UUID, token: UUID) {
        guard artworkGate.finish(for: id, token: token) else { return }
        artworkPending.remove(id)
        do {
            try store.saveArtwork(result.get(), for: id)
            if store.selectedTrackID == id { updateNowPlaying() }
        } catch {
            artworkMessages[id] = "Artwork unavailable. " + error.localizedDescription
        }
    }

    func updateNowPlaying() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.displayTitle,
            MPMediaItemPropertyArtist: track.displayArtist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: audio.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: audio.position,
            MPNowPlayingInfoPropertyPlaybackRate: audio.isPlaying ? 1.0 : 0.0
        ]
        if let url = store.artworkURL(for: track), let image = UIImage(contentsOfFile: url.path) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resumePlayback() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.audio.pause(); self?.updateNowPlaying() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }
}
