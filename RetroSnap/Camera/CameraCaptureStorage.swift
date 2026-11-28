import OSLog
import Photos
import UIKit

struct CameraCaptureRequest {
    let camera: CameraSpec
    let date: Date
    let orientation: CameraOrientation
}

final class CameraCaptureStorage {
    static let shared = CameraCaptureStorage()

    private let queue = DispatchQueue(label: "com.entaku.RetroSnap.CaptureStorage", qos: .userInitiated)
    private let directory: URL?
    private let repository: PhotoRepository?
    private let copyToPhotos: Bool
    private let logger = Logger(subsystem: "com.entaku.RetroSnap", category: "CaptureStorage")

    init(directory: URL? = nil, repository: PhotoRepository? = nil, copyToPhotos: Bool = true) {
        self.directory = directory
        self.repository = repository
        self.copyToPhotos = copyToPhotos
    }

    func save(_ image: UIImage, request: CameraCaptureRequest, completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            let result = Result { try self.saveLocally(image, request: request) }
            DispatchQueue.main.async {
                completion(result)
                if case .success(let fileURL) = result {
                    self.importIntoPhotoLibrary(fileURL, capturedAt: request.date)
                }
            }
        }
    }

    private func saveLocally(_ image: UIImage, request: CameraCaptureRequest) throws -> URL {
        let directory = try directory ?? FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let fileURL = directory.appendingPathComponent(UUID().uuidString, isDirectory: false)
            .appendingPathExtension("png")
        try autoreleasepool {
            guard let data = image.pngData() else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
            try data.write(to: fileURL, options: .atomic)
        }
        do {
            try (repository ?? .shared).insertCapture(path: fileURL, cameraID: request.camera.id, capturedAt: request.date)
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            throw error
        }
        return fileURL
    }

    private func importIntoPhotoLibrary(_ fileURL: URL, capturedAt: Date) {
        guard copyToPhotos else { return }
        #if DEBUG && targetEnvironment(simulator)
        guard !ProcessInfo.processInfo.arguments.contains("-ui-testing-skip-photo-library") else { return }
        #endif

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }

            PHPhotoLibrary.shared().performChanges {
                let asset = PHAssetCreationRequest.forAsset()
                asset.creationDate = capturedAt
                asset.addResource(with: .photo, fileURL: fileURL, options: nil)
            } completionHandler: { _, error in
                if let error {
                    self.logger.error("Photos import failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
