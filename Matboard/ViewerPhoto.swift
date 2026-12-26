import Photos
import UIKit
import WidgetKit

/// PhotoTrouble says why the full photo is not on screen.
enum PhotoTrouble: Equatable {
    /// Cloud means the full photo has not come from iCloud.
    case cloud
    /// Gone means Matboard has no such photo any more.
    case gone

    /// Text is the sentence shown above the buttons.
    var text: String {
        switch self {
        case .cloud: return "Matboard couldn't get the full photo from iCloud. Check your internet connection."
        case .gone:
            return "Matboard can't open this photo. It may have been deleted, or it isn't shared with Matboard."
        }
    }
}

/// ViewerPhoto is the photo open full screen. Everything on screen belongs to the one photo AssetID names, so
/// a photo that loads late never lands under another photo's buttons.
@MainActor
final class ViewerPhoto: ObservableObject {
    /// Load fetches the full photo, or returns nil when there is none to get.
    typealias Load = @MainActor (String) async -> UIImage?

    /// AssetID is the photo on screen.
    @Published private(set) var assetID: String
    /// Prepared is the picture the widget shows of the photo, on screen until the full one is there.
    @Published private(set) var prepared: UIImage?
    /// Full is the full photo, once loaded.
    @Published private(set) var full: UIImage?
    /// Trouble says why there is no full photo yet.
    @Published private(set) var trouble: PhotoTrouble?
    /// Waiting is true while the full photo may still come.
    @Published private(set) var waiting = false
    /// Favorite mirrors the photo's favorite flag in Photos.
    @Published private(set) var favorite = false
    /// InLibrary is false for a photo Photos does not return, which cannot be a favorite.
    @Published private(set) var inLibrary = false
    /// CanMove is true when Next has another photo to show.
    @Published private(set) var canMove = false

    /// Target is the photo the viewer was opened on.
    private let target: ViewerTarget
    /// Store holds the pool.
    private let store: Store
    /// Now returns the time.
    private let now: () -> Date
    /// Patience is how long a photo may take before the screen says so.
    private let patience: Duration
    /// Load fetches the full photo.
    private let load: Load
    /// Loading is the load of the photo on screen.
    private var loading: Task<Void, Never>?
    /// Round counts the photos shown, so an answer for an earlier one is dropped.
    private var round = 0

    /// Init makes a viewer that has not opened yet.
    init(
        target: ViewerTarget, store: Store, now: @escaping () -> Date = Date.init,
        patience: Duration = PhotoLoader.patience, load: @escaping Load
    ) {
        self.target = target
        self.store = store
        self.now = now
        self.patience = patience
        self.load = load
        assetID = target.assetID
    }

    /// Shown is the best picture there is of the photo.
    var shown: UIImage? { full ?? prepared }

    /// Open shows the photo the viewer was opened on, whether or not its pool still has it. In place of a
    /// photo hidden since, it shows the one the widget moves on to. It returns false when there is none.
    @discardableResult
    func open() -> Bool {
        _ = Library.purgeGone(target.poolKey, store: store)
        guard let id = visible(target.assetID) ?? current().flatMap({ visible($0.assetID) }) else { return false }
        show(id)
        return true
    }

    /// Next moves the widget on and shows the photo it moves to.
    func next() {
        guard canMove else { return }
        // The widget drops photos gone since before it picks one, so count without them here too.
        _ = Library.purgeGone(target.poolKey, store: store)
        try? store.advance(target.poolKey)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.photo)
        guard let id = current().flatMap({ visible($0.assetID) }) else { return }
        show(id)
    }

    /// ToggleFavorite flips the photo's favorite flag in Photos.
    func toggleFavorite() {
        guard let asset = Library.asset(assetID) else { return }
        let id = assetID, wanted = !favorite
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).isFavorite = wanted
        } completionHandler: { success, _ in
            guard success else { return }
            Task { @MainActor in
                if self.assetID == id { self.favorite = wanted }
            }
        }
    }

    /// Visible returns id unless the photo is hidden in Photos.
    private func visible(_ id: String) -> String? { Library.unhidden([id], store: store).first }

    /// Current returns the photo the widget shows now.
    private func current() -> PoolItem? {
        guard let manifest = try? store.manifest(target.poolKey) else { return nil }
        let offset = ((try? store.state(target.poolKey))?.offset ?? 0) + target.start
        return CurrentPhoto.item(manifest, spec: manifest.spec, offset: offset, now: now(), calendar: .current)
    }

    /// Show puts a photo on screen, with the widget's picture of it first, and loads the full one.
    private func show(_ id: String) {
        loading?.cancel()
        round += 1
        let mine = round
        let manifest = try? store.manifest(target.poolKey)
        let asset = Library.asset(id)
        assetID = id
        (full, prepared, trouble) = (nil, nil, nil)
        favorite = asset?.isFavorite ?? false
        inLibrary = asset != nil
        canMove = manifest.map {
            CurrentPhoto.items($0, kind: $0.spec.source.kind, on: now(), calendar: .current)
                .contains { $0.assetID != id }
        } ?? false
        waiting = asset != nil || (try? store.kept())?[id] != nil
        guard waiting else {
            trouble = .gone
            return
        }
        if let item = manifest?.items.first(where: { $0.assetID == id }) {
            prepared = UIImage(
                contentsOfFile: store.poolDirectory(target.poolKey).appendingPathComponent(item.file).path
            )
        }
        loading = Task { [weak self, load, patience] in
            let image = await PhotoLoader.patiently(patience) {
                if self?.round == mine { self?.trouble = .cloud }
            } load: {
                await load(id)
            }
            guard let self, self.round == mine else { return }
            self.full = image
            self.trouble = image == nil ? .cloud : nil
            self.waiting = false
        }
    }
}
