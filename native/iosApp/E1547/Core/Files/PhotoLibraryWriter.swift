import Foundation
import Photos
import UniformTypeIdentifiers

@MainActor protocol PhotoLibraryWriting {
    var authorized: Bool { get }
    func requestAuthorization() async -> Bool
    func save(file: URL, filename: String, fileExtension: String) async throws
}

@MainActor final class SystemPhotoLibraryWriter: PhotoLibraryWriting {
    var authorized: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        return status == .authorized || status == .limited
    }
    func requestAuthorization() async -> Bool {
        if PHPhotoLibrary.authorizationStatus(for: .addOnly) != .notDetermined { return authorized }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { @Sendable status in
                continuation.resume(returning: status == .authorized || status == .limited)
            }
        }
    }
    func save(file: URL, filename: String, fileExtension: String) async throws {
        guard authorized else { throw NativeTaskError.photosDenied }
        guard let type = UTType(filenameExtension: fileExtension), type.conforms(to: .image) || type.conforms(to: .movie) else { throw NativeTaskError.unsupportedMedia }
        let video = type.conforms(to: .movie)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            // PhotoKit invokes these blocks on its own queues. Explicitly
            // Sendable closures must not inherit this writer's MainActor.
            PHPhotoLibrary.shared().performChanges { @Sendable in
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = TaskFileStorage.safeName(filename)
                options.shouldMoveFile = false
                request.addResource(with: video ? .video : .photo, fileURL: file, options: options)
            } completionHandler: { @Sendable success, error in
                if success { continuation.resume() }
                else {
                    let failure: NativeTaskError
                    if let error = error as NSError?, error.domain == PHPhotosErrorDomain {
                        switch PHPhotosError.Code(rawValue: error.code) {
                        case .notEnoughSpace: failure = .diskFull
                        case .accessRestricted, .accessUserDenied: failure = .photosDenied
                        default: failure = .unsupportedMedia
                        }
                    } else { failure = error.map(NativeTaskError.classify) ?? .unsupportedMedia }
                    continuation.resume(throwing: failure)
                }
            }
        }
    }
}
