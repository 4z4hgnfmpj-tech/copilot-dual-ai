import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// 附件（图片 / 文本文件）
struct AttachmentLoader {
    static func imageData(from itemProvider: NSItemProvider) async -> AgentAttachment? {
        let typeIdentifier = UTType.image.identifier
        guard itemProvider.hasItemConformingToTypeIdentifier(typeIdentifier) else { return nil }
        return await withCheckedContinuation { continuation in
            itemProvider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                guard let data else {
                    continuation.resume(returning: nil)
                    return
                }
                let prepared = downscale(data)
                continuation.resume(returning: AgentAttachment(
                    name: "照片.png",
                    mimeType: "image/png",
                    base64: prepared.base64EncodedString(),
                    text: nil
                ))
            }
        }
    }

    /// 压缩到长边 1600 以内，避免请求体过大
    static func downscale(_ data: Data) -> Data {
        guard let image = UIImage(data: data) else { return data }
        let maxSide: CGFloat = 1600
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        if scale >= 1, let raw = image.pngData() { return raw }
        let newSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
        return resized.jpegData(compressionQuality: 0.82) ?? data
    }

    static func textFile(from url: URL) -> AgentAttachment? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard data.count <= 2_000_000 else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return AgentAttachment(name: url.lastPathComponent, mimeType: "text/plain", base64: "", text: text)
    }
}

/// 图片选择器
struct ImagePicker: UIViewControllerRepresentable {
    var onPick: (NSItemProvider) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 4
        configuration.filter = .images
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (NSItemProvider) -> Void
        init(onPick: @escaping (NSItemProvider) -> Void) {
            self.onPick = onPick
        }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            for result in results {
                onPick(result.itemProvider)
            }
        }
    }
}

/// 文本文件选择器
struct FilePicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.plainText, .text, .json, .commaSeparatedText, .sourceCode, .yaml]
        if let markdown = UTType(filenameExtension: "md") {
            types.append(markdown)
        }
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.delegate = context.coordinator
        controller.allowsMultipleSelection = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
