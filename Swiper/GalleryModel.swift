import Foundation
import Observation
import Photos

enum SortMode: String, CaseIterable, Identifiable {
    case random, date
    var id: Self { self }
    var title: String { self == .random ? "Random" : "By date" }
}

@Observable
final class GalleryModel {
    enum Access { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    private(set) var isLoading = false
    /// Photos and videos still waiting to be swiped. The first one is on top.
    private(set) var queue: [PHAsset] = []
    /// Swiped left: waiting to be deleted in one batch.
    private(set) var trash: [PHAsset] = []
    private(set) var history: [(asset: PHAsset, kept: Bool)] = []
    private(set) var deletedCount = 0

    var sortMode: SortMode = SortMode(rawValue: UserDefaults.standard.string(forKey: Keys.sortMode) ?? "") ?? .random {
        didSet {
            guard sortMode != oldValue else { return }
            UserDefaults.standard.set(sortMode.rawValue, forKey: Keys.sortMode)
            applyOrder()
        }
    }

    private var keptIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.kept) ?? [])
    private var saveTask: Task<Void, Never>?

    static let cardImageSize = CGSize(width: 1600, height: 1600)

    private enum Keys {
        static let kept = "keptIDs"
        static let trash = "trashIDs"
        static let sortMode = "sortMode"
    }

    // MARK: - Loading

    func start() async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited else {
            access = .denied
            return
        }
        access = .granted
        await reload()
    }

    func reload() async {
        isLoading = true
        let trashed = Set(UserDefaults.standard.stringArray(forKey: Keys.trash) ?? [])
        let library = await MediaLoader.fetchLibrary(kept: keptIDs, trashed: trashed)
        queue = library.queue
        trash = library.trash
        history = []
        applyOrder()
        isLoading = false
    }

    private func applyOrder() {
        switch sortMode {
        case .random:
            queue.shuffle()
        case .date:
            queue.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        }
        preheat()
    }

    private func preheat() {
        MediaLoader.preheat(Array(queue.prefix(5)), size: Self.cardImageSize)
    }

    // MARK: - Swiping

    func decide(keep: Bool) {
        guard !queue.isEmpty else { return }
        let asset = queue.removeFirst()
        if keep {
            keptIDs.insert(asset.localIdentifier)
        } else {
            trash.append(asset)
        }
        history.append((asset, keep))
        if history.count > 100 { history.removeFirst() }
        preheat()
        scheduleSave()
    }

    func undo() {
        guard let last = history.popLast() else { return }
        if last.kept {
            keptIDs.remove(last.asset.localIdentifier)
        } else {
            trash.removeAll { $0 == last.asset }
        }
        queue.insert(last.asset, at: 0)
        scheduleSave()
    }

    // MARK: - Delete pile

    /// Takes a photo out of the delete pile and keeps it.
    func rescue(_ asset: PHAsset) {
        trash.removeAll { $0 == asset }
        history.removeAll { $0.asset == asset }
        keptIDs.insert(asset.localIdentifier)
        scheduleSave()
    }

    /// Returns true when the photos were deleted, false if the user tapped "Don't Allow".
    func deleteTrash() async -> Bool {
        let ids = trash.map(\.localIdentifier)
        guard !ids.isEmpty else { return true }
        do {
            try await MediaLoader.delete(ids: ids)
        } catch {
            return false
        }
        let deleted = Set(ids)
        trash.removeAll { deleted.contains($0.localIdentifier) }
        history.removeAll { deleted.contains($0.asset.localIdentifier) }
        deletedCount += ids.count
        saveNow()
        return true
    }

    /// Forgets which photos were kept, so the whole library comes back.
    func resetKept() async {
        keptIDs = []
        saveNow()
        await reload()
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        UserDefaults.standard.set(Array(keptIDs), forKey: Keys.kept)
        UserDefaults.standard.set(trash.map(\.localIdentifier), forKey: Keys.trash)
    }
}
