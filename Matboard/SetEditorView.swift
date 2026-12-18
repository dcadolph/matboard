import Photos
import SwiftUI
import UIKit

/// SetEditorView edits a hand-picked set: its name, its photos, and each photo's focus point.
struct SetEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Set is the set being edited.
    @State var set: PhotoSet
    /// Picking shows the library picker.
    @State private var picking = false
    /// Focusing is the item whose focus point is being set.
    @State private var focusing: SetItem?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Family, Trips, Favorites", text: $set.name)
                }
                Section {
                    if !set.items.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 4)], spacing: 4) {
                            ForEach(set.items, id: \.assetID) { item in
                                Thumbnail(assetID: item.assetID, side: 80)
                                    .overlay(alignment: .topTrailing) {
                                        if item.focus != nil {
                                            Image(systemName: "scope")
                                                .font(.caption2)
                                                .padding(3)
                                                .background(.ultraThinMaterial, in: Circle())
                                                .padding(3)
                                        }
                                    }
                                    .onTapGesture { focusing = item }
                                    .contextMenu {
                                        Button("Set focus point") { focusing = item }
                                        Button("Remove", role: .destructive) {
                                            set.items.removeAll { $0.assetID == item.assetID }
                                        }
                                    }
                            }
                        }
                    }
                    Button {
                        picking = true
                    } label: {
                        Label("Add photos", systemImage: "plus")
                    }
                } header: {
                    Text(set.items.count == 1 ? "1 photo" : "\(set.items.count) photos")
                } footer: {
                    Text("Tap a photo to choose the point its crop keeps in view. Touch and hold to remove it.")
                }
            }
            .navigationTitle(set.name.isEmpty ? "New set" : set.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if set.name.trimmingCharacters(in: .whitespaces).isEmpty {
                            set.name = "My photos"
                        }
                        model.saveSet(set)
                        dismiss()
                    }
                    .disabled(set.items.isEmpty)
                }
            }
            .sheet(isPresented: $picking) {
                LibraryPicker(selected: Set(set.items.map(\.assetID))) { chosen in
                    let kept = set.items.filter { chosen.contains($0.assetID) }
                    let known = Set(kept.map(\.assetID))
                    set.items = kept + chosen.filter { !known.contains($0) }.map { SetItem(assetID: $0, focus: nil) }
                }
                .environmentObject(model)
            }
            .sheet(item: Binding(
                get: { focusing.map { FocusTarget(item: $0) } },
                set: { focusing = $0?.item }
            )) { target in
                FocusEditor(item: target.item) { focus in
                    if let index = set.items.firstIndex(where: { $0.assetID == target.item.assetID }) {
                        set.items[index].focus = focus
                    }
                }
            }
        }
    }
}

/// FocusTarget wraps a set item so it can drive a sheet.
struct FocusTarget: Identifiable {
    /// Item is the item being focused.
    var item: SetItem

    var id: String { item.assetID }
}

/// LibraryPicker shows every photo Matboard can see and lets the owner pick several.
struct LibraryPicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Selected holds the chosen local identifiers.
    @State var selected: Set<String>
    /// Done receives the chosen identifiers, newest first.
    var done: ([String]) -> Void
    /// Assets is the visible library, newest first.
    @State private var assets: PHFetchResult<PHAsset>?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let assets {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 2)], spacing: 2) {
                        ForEach(0..<assets.count, id: \.self) { position in
                            let id = assets.object(at: position).localIdentifier
                            Thumbnail(assetID: id, side: 90)
                                .overlay(alignment: .bottomTrailing) {
                                    if selected.contains(id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Color.accentColor)
                                            .font(.title3)
                                            .padding(4)
                                    }
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Photo \(position + 1)")
                                .accessibilityAddTraits(selected.contains(id) ? [.isButton, .isSelected] : .isButton)
                                .onTapGesture {
                                    if selected.contains(id) {
                                        selected.remove(id)
                                    } else {
                                        selected.insert(id)
                                    }
                                }
                        }
                    }
                }
            }
            .navigationTitle("\(selected.count) selected")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var ordered: [String] = []
                        assets?.enumerateObjects { asset, _, _ in
                            if selected.contains(asset.localIdentifier) {
                                ordered.append(asset.localIdentifier)
                            }
                        }
                        done(ordered)
                        dismiss()
                    }
                }
            }
            .task {
                let options = PHFetchOptions()
                options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                assets = PHAsset.fetchAssets(with: options)
            }
        }
    }
}

/// FocusEditor shows one photo and lets the owner tap the point to keep in view.
struct FocusEditor: View {
    @Environment(\.dismiss) private var dismiss
    /// Item is the photo being focused.
    var item: SetItem
    /// Done receives the new focus point, or nil to clear it.
    var done: (FocusPoint?) -> Void
    /// Image is the loaded photo.
    @State private var image: UIImage?
    /// Focus is the point chosen so far.
    @State private var focus: FocusPoint?

    var body: some View {
        NavigationStack {
            VStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .overlay {
                            GeometryReader { geometry in
                                ZStack {
                                    if let focus {
                                        Circle()
                                            .strokeBorder(.white, lineWidth: 2)
                                            .shadow(radius: 2)
                                            .frame(width: 44, height: 44)
                                            .position(
                                                x: focus.x * geometry.size.width, y: focus.y * geometry.size.height
                                            )
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture { location in
                                    focus = FocusPoint(
                                        x: min(max(location.x / geometry.size.width, 0), 1),
                                        y: min(max(location.y / geometry.size.height, 0), 1)
                                    )
                                }
                            }
                        }
                } else {
                    ProgressView()
                }
                Text("Tap the part of the photo the widget should keep in view.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Focus point")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        done(focus)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Clear") { focus = nil }
                        .disabled(focus == nil)
                }
            }
            .task {
                focus = item.focus
                image = await PhotoLoader.image(assetID: item.assetID, side: 1200)
            }
        }
    }
}

/// Thumbnail draws a square crop of one photo.
struct Thumbnail: View {
    /// AssetID is the photo's local identifier.
    var assetID: String
    /// Side is the thumbnail's edge length in points.
    var side: CGFloat
    /// Image is the loaded thumbnail.
    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .frame(width: side, height: side)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: assetID) {
                image = await PhotoLoader.image(assetID: assetID, side: side * 2, fast: true)
            }
    }
}

/// PhotoLoader loads photos from the library for the app's screens.
enum PhotoLoader {
    /// Image returns the photo scaled so its longer side is about side pixels.
    static func image(assetID: String, side: CGFloat, fast: Bool = false) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            return nil
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = fast ? .opportunistic : .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { continuation in
            var finished = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: fast ? .aspectFill : .aspectFit,
                options: options
            ) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !finished, !degraded || image == nil else { return }
                finished = true
                continuation.resume(returning: image)
            }
        }
    }
}
