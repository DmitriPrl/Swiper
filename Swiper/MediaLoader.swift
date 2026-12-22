import AVFoundation
import Photos
import UIKit

/// All direct talk with the Photos framework lives here.
/// Photos calls its callbacks on background threads, so this type is
/// deliberately not tied to the main thread.
nonisolated enum MediaLoader {
    static let manager = PHCachingImageManager()

    /// Streams an image for the asset: first a quick low-quality version, then the sharp one.
    static func images(for asset: PHAsset, size: CGSize, mode: PHImageContentMode = .aspectFit) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true // download from iCloud when needed

            let request = manager.requestImage(for: asset, targetSize: size, contentMode: mode, options: options) { image, info in
                if let image { continuation.yield(image) }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                if !degraded || cancelled || info?[PHImageErrorKey] != nil {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in manager.cancelImageRequest(request) }
        }
    }

    /// Starts loading upcoming cards in the background so swiping feels instant.
    static func preheat(_ assets: [PHAsset], size: CGSize) {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        manager.startCachingImages(for: assets, targetSize: size, contentMode: .aspectFit, options: options)
    }

    @concurrent
    static func playerItem(for asset: PHAsset) async -> AVPlayerItem? {
        await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .automatic
            manager.requestPlayerItem(forVideo: asset, options: options) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }

    struct Library: @unchecked Sendable {
        var queue: [PHAsset] = []
        var trash: [PHAsset] = []
    }

    /// Reads every photo and video, newest first, splitting them into
    /// "still to swipe" and "already marked for deletion".
    @concurrent
    static func fetchLibrary(kept: Set<String>, trashed: Set<String>) async -> Library {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        var library = Library()
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            if trashed.contains(id) {
                library.trash.append(asset)
            } else if !kept.contains(id) {
                library.queue.append(asset)
            }
        }
        return library
    }

    /// Copies the original photo or video file into a temporary folder so it can be shared.
    /// Uses the edited version when there is one, and downloads from iCloud when needed.
    @concurrent
    static func exportForSharing(_ asset: PHAsset) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video
            ? [.fullSizeVideo, .video]
            : [.fullSizePhoto, .photo]
        guard let resource = preferred.lazy.compactMap({ type in resources.first { $0.type == type } }).first
                ?? resources.first else {
            throw CocoaError(.fileNoSuchFile)
        }

        // Keep the original name (e.g. IMG_1234) but the extension of the file we actually share.
        let original = resources.first { $0.type == .photo || $0.type == .video } ?? resource
        let baseName = (original.originalFilename as NSString).deletingPathExtension
        let ext = (resource.originalFilename as NSString).pathExtension
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Share", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(ext.isEmpty ? baseName : "\(baseName).\(ext)")

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        return url
    }

    /// Deletes the assets. iOS always shows its own confirmation alert for this.
    @concurrent
    static func delete(ids: [String]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard assets.count > 0 else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }
}
