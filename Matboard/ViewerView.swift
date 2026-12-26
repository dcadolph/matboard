import Photos
import SwiftUI
import UIKit
import WidgetKit

/// ViewerView shows a widget's photo full screen, with Next, Favorite, and Share.
struct ViewerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Target is the photo the viewer opened on.
    var target: ViewerTarget
    /// Photos are the identifiers of the pool's photos in display order, without hidden ones.
    @State private var photos: [String] = []
    /// Position is the photo on screen.
    @State private var position = 0
    /// Image is the loaded photo.
    @State private var image: UIImage?
    /// Favorite mirrors the photo's favorite flag in Photos.
    @State private var favorite = false
    /// InLibrary is false for a photo only Matboard still has, which cannot be a favorite.
    @State private var inLibrary = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .ignoresSafeArea()
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topLeading) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.35), in: Circle())
            }
            .accessibilityLabel("Close")
            .padding()
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 28) {
                if inLibrary {
                    Button {
                        toggleFavorite()
                    } label: {
                        Image(systemName: favorite ? "heart.fill" : "heart")
                    }
                    .accessibilityLabel(favorite ? "Remove from Favorites" : "Add to Favorites")
                }
                if let image {
                    let picture = Image(uiImage: image)
                    ShareLink(item: picture, preview: SharePreview("Photo", image: picture)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                Button {
                    next()
                } label: {
                    Image(systemName: "forward.fill")
                }
                .accessibilityLabel("Next photo")
                .disabled(photos.count < 2)
            }
            .font(.title2)
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .background(.black.opacity(0.35), in: Capsule())
            .padding(.bottom, 24)
        }
        .task {
            let pool = (try? model.store.manifest(target.poolKey))?.items.map(\.assetID) ?? []
            photos = Library.unhidden(pool.isEmpty ? [target.assetID] : pool, store: model.store)
            guard !photos.isEmpty else { return dismiss() }
            position = photos.firstIndex(of: target.assetID) ?? 0
            await show(assetID: photos[position])
        }
    }

    /// Show loads one photo and its favorite flag.
    private func show(assetID: String) async {
        image = nil
        let asset = Library.asset(assetID)
        favorite = asset?.isFavorite ?? false
        inLibrary = asset != nil
        let screen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
        let side = max(screen?.bounds.width ?? 430, screen?.bounds.height ?? 932) * (screen?.scale ?? 3)
        image = await PhotoLoader.image(assetID: assetID, side: side)
    }

    /// Next shows the pool's next photo and moves the widget on with it.
    private func next() {
        guard photos.count > 1 else { return }
        position = (position + 1) % photos.count
        try? model.store.advance(target.poolKey)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.photo)
        let assetID = photos[position]
        Task { await show(assetID: assetID) }
    }

    /// ToggleFavorite flips the photo's favorite flag in Photos.
    private func toggleFavorite() {
        guard photos.indices.contains(position), let asset = Library.asset(photos[position]) else { return }
        let wanted = !favorite
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).isFavorite = wanted
        } completionHandler: { success, _ in
            if success {
                Task { @MainActor in favorite = wanted }
            }
        }
    }
}
