import SwiftUI
import UIKit
import PhotosUI
import Photos
import UniformTypeIdentifiers

struct ArtworkPickerRoute: Identifiable {
    enum Source { case photos, files }
    let id = UUID()
    let trackID: UUID
    let source: Source
}

enum ArtworkSelection {
    case photo(NSItemProvider)
    case file(EPFileLease)
}

// One sheet, one fresh native controller, one terminal delegate callback.
// No competing SwiftUI importer/picker presentation flags.
struct NativeArtworkPicker: UIViewControllerRepresentable {
    let route: ArtworkPickerRoute
    let onFinish: (ArtworkSelection?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIViewController {
        switch route.source {
        case .photos:
            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.filter = .images
            config.selectionLimit = 1
            config.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = context.coordinator
            return picker
        case .files:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: false)
            picker.allowsMultipleSelection = false
            picker.delegate = context.coordinator
            return picker
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
        let onFinish: (ArtworkSelection?) -> Void
        private var finished = false
        init(onFinish: @escaping (ArtworkSelection?) -> Void) { self.onFinish = onFinish }

        private func complete(_ selection: ArtworkSelection?) {
            guard !finished else { return }
            finished = true
            onFinish(selection)
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            complete(results.first.map { .photo($0.itemProvider) })
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            // Acquire the scoped grant before the provider's picker dismisses.
            complete(urls.first.map { .file(EPFileLease(url: $0)) })
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete(nil) }
    }
}
