import Foundation
import os
import Photos
import SwiftUI
import UIKit
import WidgetKit

/// WidgetRow describes one widget on the Home Screen for the app's list.
struct WidgetRow: Identifiable, Equatable {
    /// ID is unique per widget.
    var id: String
    /// Family is the widget size.
    var family: Family
    /// Source names the source in plain words, such as "Set: Beach 2025".
    var source: String
    /// PoolKey names the pool the widget shows, or nil while its settings are incomplete.
    var poolKey: String?
    /// Start is the widget's hidden start, which moves it along its pool.
    var start: Int
    /// Status is the widget's state in words when it is not preparing.
    var status: String
    /// PhotoPath is the prepared photo the widget shows now, when there is one.
    var photoPath: String?
    /// Warning says plainly when the source needs more than the access granted.
    var warning: String?
}

/// Busy describes preparation in progress.
struct Busy: Equatable {
    /// Key names the pool being prepared.
    var key: String
    /// Done counts photos finished.
    var done: Int
    /// Total counts photos chosen.
    var total: Int
}

/// ViewerTarget is the photo the full-screen viewer opens on.
struct ViewerTarget: Identifiable, Equatable {
    /// PoolKey names the pool the photo belongs to.
    var poolKey: String
    /// AssetID is the photo's local identifier.
    var assetID: String

    var id: String { poolKey + assetID }
}

/// AppModel holds the app's state and runs preparation while the app is open.
@MainActor
final class AppModel: ObservableObject {
    /// Status is the current photo access.
    @Published var status: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    /// Widgets lists the widgets on the Home Screen.
    @Published var widgets: [WidgetRow] = []
    /// Sets lists the hand-picked sets.
    @Published var sets: [PhotoSet] = []
    /// Presets lists the named looks.
    @Published var presets: [Preset] = []
    /// Busy describes preparation in progress, or nil when idle.
    @Published var busy: Busy?
    /// Viewer is the photo open full screen.
    @Published var viewer: ViewerTarget?
    /// Problem is the last error worth showing.
    @Published var problem: String?

    /// NoMatch is the status of a widget whose settings match no photos.
    static let noMatch = "No photos match this widget's settings"

    /// Store is the shared store.
    let store = Store.shared
    /// Log records failures without photo contents.
    private let log = Logger(subsystem: "com.dcadolph.matboard", category: "app")
    /// Running is the preparation task, so only one runs at a time.
    private var running: Task<Void, Never>?
    /// Rerun is set when a refresh is asked for while one runs.
    private var rerun = false

    /// Granted reports whether the app can read any photos.
    var granted: Bool { status == .authorized || status == .limited }

    /// Load reads sets and presets from the store.
    func load() {
        do {
            sets = try store.sets()
            presets = try store.presets()
        } catch {
            problem = "Saved sets or presets could not be read."
        }
    }

    /// RequestAccess asks for photo access, then refreshes.
    func requestAccess() {
        Task { _ = await requestAccessNow() }
    }

    /// RequestAccessNow asks for photo access, starts a refresh, and returns the answer.
    func requestAccessNow() async -> PHAuthorizationStatus {
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
        return status
    }

    /// Open handles a link from a widget.
    func open(_ url: URL) {
        switch Links.parse(url) {
        case .photo(let poolKey, let assetID):
            viewer = ViewerTarget(poolKey: poolKey, assetID: assetID)
        case .setup:
            if status == .notDetermined { requestAccess() }
        case nil:
            break
        }
    }

    /// RefreshAndWait refreshes and returns once the pass is done, for pull to refresh.
    func refreshAndWait() async {
        refresh()
        await running?.value
    }

    /// StatusText is a row's status, with preparation progress while its pool is being prepared.
    func statusText(for row: WidgetRow) -> String {
        guard let busy, busy.key == row.poolKey else { return row.status }
        return busy.total > 0 ? "Getting photos ready, \(busy.done) of \(busy.total)" : "Getting photos ready"
    }

    /// Refresh lists the widgets and prepares any pool that needs it. Force prepares them all.
    func refresh(force: Bool = false) {
        guard running == nil else {
            rerun = true
            return
        }
        running = Task {
            await run(force: force)
            running = nil
            if rerun {
                rerun = false
                refresh()
            }
        }
    }

    /// Run does one refresh pass.
    private func run(force: Bool) async {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try? store.saveAccess(AccessState(granted: granted, limited: status == .limited))
        let configurations: [WidgetInfo]
        do {
            configurations = try await withCheckedThrowingContinuation { continuation in
                WidgetCenter.shared.getCurrentConfigurations { continuation.resume(with: $0) }
            }
        } catch {
            log.error("widget list failed: \(error.localizedDescription, privacy: .public)")
            problem = "The widget list could not be read."
            return
        }
        let mine = configurations.filter { $0.kind == WidgetKinds.photo }
        if status == .notDetermined, !mine.isEmpty {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            try? store.saveAccess(AccessState(granted: granted, limited: status == .limited))
        }
        if granted {
            saveAlbums()
        }
        let calendar = Calendar.current
        var specs: [String: PoolSpec] = [:]
        var rows: [WidgetRow] = []
        for info in mine {
            let family = Family(info.family)
            guard let intent = info.widgetConfigurationIntent(of: PhotoWidgetIntent.self) else { continue }
            switch intent.resolve(family: family, store: store, calendar: calendar) {
            case .incomplete(let text):
                rows.append(WidgetRow(
                    id: "\(rows.count)-incomplete", family: family, source: source(for: intent),
                    poolKey: nil, start: 0, status: text, photoPath: nil, warning: nil
                ))
            case .ready(let spec):
                specs[spec.key] = spec
                let start = intent.start ?? 0
                rows.append(WidgetRow(
                    id: "\(rows.count)-\(spec.key)", family: family, source: source(for: intent),
                    poolKey: spec.key, start: start, status: roundStatus(for: spec) ?? status(for: spec.key),
                    photoPath: photoPath(for: spec, start: start), warning: warning(for: spec)
                ))
            }
        }
        widgets = rows
        guard granted else {
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let preparer = makePreparer(calendar: calendar)
        for (key, spec) in specs.sorted(by: { $0.key < $1.key }) {
            let now = Date()
            guard force || preparer.needsRefill(spec, now: now) else { continue }
            busy = Busy(key: key, done: 0, total: 0)
            do {
                try await preparer.prepare(spec, now: now) { done, total in
                    Task { @MainActor in self.busy = Busy(key: key, done: done, total: total) }
                }
            } catch {
                log.error("prepare failed: \(String(describing: error), privacy: .public)")
            }
            widgets = widgets.map { row in
                guard row.poolKey == key else { return row }
                var updated = row
                updated.status = self.status(for: key)
                updated.photoPath = self.photoPath(for: spec, start: row.start)
                return updated
            }
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.photo)
        }
        busy = nil
        store.removePools(except: Set(specs.keys))
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// MakePreparer builds a preparer sized for this device's screen.
    private func makePreparer(calendar: Calendar) -> Preparer {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let screen = scene?.screen.bounds.size ?? CGSize(width: 393, height: 852)
        let scale = scene?.screen.scale ?? 3
        let isPad = scene?.traitCollection.userInterfaceIdiom == .pad
        return Preparer(store: store, calendar: calendar, screen: screen, scale: scale, isPad: isPad)
    }

    /// SaveAlbums lists user and system albums for the widget editor.
    private func saveAlbums() {
        var albums: [AlbumRef] = []
        let smart: [PHAssetCollectionSubtype] = [
            .smartAlbumUserLibrary, .smartAlbumFavorites, .smartAlbumRecentlyAdded, .smartAlbumSelfPortraits,
            .smartAlbumDepthEffect, .smartAlbumPanoramas, .smartAlbumLivePhotos, .smartAlbumLongExposures,
            .smartAlbumRAW, .smartAlbumScreenshots,
        ]
        for subtype in smart {
            let found = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            found.enumerateObjects { collection, _, _ in
                albums.append(AlbumRef(
                    id: collection.localIdentifier, title: collection.localizedTitle ?? "Album", isSmart: true
                ))
            }
        }
        for subtype in [PHAssetCollectionSubtype.albumRegular, .albumCloudShared] {
            let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: subtype, options: nil)
            var mine: [AlbumRef] = []
            found.enumerateObjects { collection, _, _ in
                mine.append(AlbumRef(
                    id: collection.localIdentifier, title: collection.localizedTitle ?? "Album", isSmart: false
                ))
            }
            albums += mine.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        if (try? store.albums()) != albums {
            try? store.saveAlbums(albums)
        }
    }

    /// Source names a widget's source in plain words.
    private func source(for intent: PhotoWidgetIntent) -> String {
        switch intent.source {
        case .library: return "Whole library"
        case .onThisDay: return "On This Day"
        case .album:
            guard let album = intent.album, album.id != placeholderID else { return "Album" }
            return "Album: \(album.title)"
        case .handPicked:
            guard let set = intent.photoSet, set.id != placeholderID else { return "Hand-picked set" }
            return "Set: \(set.name)"
        }
    }

    /// PhotoPath returns the prepared photo a widget with this spec and start shows now.
    private func photoPath(for spec: PoolSpec, start: Int) -> String? {
        guard let manifest = try? store.manifest(spec.key) else { return nil }
        let offset = ((try? store.state(spec.key))?.offset ?? 0) + start
        guard let item = CurrentPhoto.item(manifest, spec: spec, offset: offset, now: Date(), calendar: .current)
        else { return nil }
        return store.poolDirectory(spec.key).appendingPathComponent(item.file).path
    }

    /// Status describes a pool in words.
    private func status(for key: String) -> String {
        guard let manifest = try? store.manifest(key) else { return "Not ready yet" }
        return manifest.items.isEmpty ? Self.noMatch : "Ready"
    }

    /// RoundStatus asks the owner to open Matboard once a pool has shown every photo. The widget
    /// itself keeps reshuffling the same photos and never shows this.
    private func roundStatus(for spec: PoolSpec) -> String? {
        guard let manifest = try? store.manifest(spec.key), !manifest.items.isEmpty else { return nil }
        let offset = (try? store.state(spec.key))?.offset ?? 0
        let used = Schedule.progress(
            now: Date(), rotation: spec.rotation, offset: offset, startSlot: manifest.startSlot, calendar: .current
        )
        return used >= manifest.items.count ? "Open Matboard to bring in new photos" : nil
    }

    /// Warning explains when limited access shrinks a source.
    private func warning(for spec: PoolSpec) -> String? {
        guard status == .limited, spec.source.kind != .handPicked else { return nil }
        return "This source sees only the photos you shared with Matboard. Allow full access to use all of them."
    }

    /// SaveSet adds or replaces a set and refreshes the widgets that use it.
    func saveSet(_ set: PhotoSet) {
        if let index = sets.firstIndex(where: { $0.id == set.id }) {
            sets[index] = set
        } else {
            sets.append(set)
        }
        persistSets()
    }

    /// DeleteSet removes a set.
    func deleteSet(_ set: PhotoSet) {
        sets.removeAll { $0.id == set.id }
        persistSets()
    }

    /// PersistSets writes the sets and prepares their widgets again.
    private func persistSets() {
        do {
            try store.saveSets(sets)
        } catch {
            problem = "The set could not be saved."
        }
        refresh(force: true)
    }

    /// SavePreset adds or replaces a preset.
    func savePreset(_ preset: Preset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        persistPresets()
    }

    /// DeletePreset removes a preset.
    func deletePreset(_ preset: Preset) {
        presets.removeAll { $0.id == preset.id }
        persistPresets()
    }

    /// PersistPresets writes the presets and prepares widgets again.
    private func persistPresets() {
        do {
            try store.savePresets(presets)
        } catch {
            problem = "The preset could not be saved."
        }
        refresh()
    }
}
