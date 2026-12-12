import Foundation

// An access lease outlives AVAudioFile scheduling and is released only
// after switching/unloading audio. False scope acquisition is normal for
// app-owned URLs; actual read/open errors are still checked.
final class EPFileLease {
    let url: URL
    private let scopeURL: URL
    private let scoped: Bool

    init(url: URL, scopeURL: URL? = nil) {
        self.url = url
        self.scopeURL = scopeURL ?? url
        self.scoped = self.scopeURL.startAccessingSecurityScopedResource()
    }

    deinit { if scoped { scopeURL.stopAccessingSecurityScopedResource() } }

    static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolve(_ data: Data) throws -> URL {
        var stale = false
        return try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    func coordinatedRead<T>(_ work: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            result = Result { try work(readable) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
