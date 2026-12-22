import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// PHPicker wrapper (no Photos permission prompt needed to pick). Copies the video into the app's temp folder.
struct MediaPicker: UIViewControllerRepresentable {
    var onPick: (URL?, String?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .videos
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current   // no transcoding
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (URL?, String?) -> Void
        init(onPick: @escaping (URL?, String?) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider else { return }
            let onPick = self.onPick
            provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                guard let url = url else {
                    DispatchQueue.main.async { onPick(nil, error?.localizedDescription ?? "Could not load that video.") }
                    return
                }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("UniqueCopyIn", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if let oldFiles = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for f in oldFiles { try? FileManager.default.removeItem(at: f) }
                }
                let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                let dest = dir.appendingPathComponent("in_\(UUID().uuidString).\(ext)")
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    DispatchQueue.main.async { onPick(dest, nil) }
                } catch {
                    DispatchQueue.main.async { onPick(nil, error.localizedDescription) }
                }
            }
        }
    }
}
