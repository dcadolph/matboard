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
    /// Photos counts the photos prepared for the widget.
    var photos: Int
    /// PhotoPath is the prepared photo the widget shows now, when there is one.
    var photoPath: String?
    /// Warning says plainly when the source needs more than the access granted.
    var warning: String?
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
    @Published var status: PHAuthorizationStatus = PhotoAccess.status
    /// Widgets lists the widgets on the Home Screen.
    @Published var widgets: [WidgetRow] = []
    /// Sets lists the hand-picked sets.
    @Published var sets: [PhotoSet] = []
    /// Presets lists the named looks.
    @Published var presets: [Preset] = []
    /// Busy describes preparation in progress, or nil when idle.
    @Published var busy: Refill.Report?
    /// UsedBytes is the disk space Matboard uses, once measured.
    @Published var usedBytes: Int?
    /// Viewer is the photo open full screen.
    @Published var viewer: ViewerTarget?
    /// Draft is the unsaved set to open again after a trip to Settings closed the app.
    @Published var draft: PhotoSet?
    /// KeepFailures holds the photos Kept sets still lack, and why the last run could not copy them.
    @Published private(set) var keepFailures: [String: KeepFailure] = [:]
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
    /// Priority names the pool a widget's tap asked to prepare first.
    private var priority: String?
    /// Keeping copies photos for Kept sets, so only one run goes at a time.
    private var keeping: Task<Void, Never>?
    /// Watcher passes photo library changes in while the app runs.
    private var watcher: LibraryWatcher?

    /// Granted reports whether the app can read any photos.
    var granted: Bool { PhotoAccess.allowsReading(status) }

    /// Load reads sets and presets from the store, and the draft a trip to Settings left, once.
    func load() {
        do {
            sets = try store.sets()
            presets = try store.presets()
        } catch {
            problem = "Saved sets or presets could not be read."
        }
        if let left = store.takeDraft(now: Date()) { draft = left }
    }

    /// SaveDraft puts an unsaved set aside, since iOS closes the app when its photo access changes.
    func saveDraft(_ set: PhotoSet) {
        do {
            try store.saveDraft(SetDraft(date: Date(), set: set))
        } catch {
            log.error("draft not saved: \(String(describing: error), privacy: .public)")
        }
    }

    /// RequestAccess asks for photo access, then refreshes. Call it only from a tap on a button that
    /// says so, since iOS shows its prompt once.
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
        case .prepare(let poolKey):
            priority = poolKey
            refresh()
        case .setup, nil:
            break
        }
    }

    /// RefreshAndWait refreshes and returns once the pass is done, for pull to refresh.
    func refreshAndWait() async {
        refresh()
        await running?.value
    }

    /// StatusText is a row's status. A widget with fewer than FirstFill photos shows its
    /// progress toward them; after that it reads Ready.
    func statusText(for row: WidgetRow) -> String {
        guard let busy, busy.key == row.poolKey, row.photos < PoolPlan.firstFill else { return row.status }
        return "Getting photos ready, \(row.photos) of \(PoolPlan.firstFill)"
    }

    /// DetailText is the quieter second line while a ready widget's pool keeps filling.
    func detailText(for row: WidgetRow) -> String? {
        guard let busy, busy.key == row.poolKey, row.photos >= PoolPlan.firstFill else { return nil }
        switch busy.goal {
        case .firstFill, .full:
            return "Adding more photos, \(row.photos) of \(PoolPlan.cap)"
        case .roll:
            return "Bringing in new photos"
        }
    }

    /// UsageText is the disk line at the bottom of the Widgets tab.
    var usageText: String? {
        guard let usedBytes else { return nil }
        return "Matboard is using \(byteText(usedBytes))."
    }

    /// Refresh lists the widgets and prepares any pool that needs it.
    func refresh() {
        guard running == nil else {
            rerun = true
            return
        }
        running = Task {
            await run()
            running = nil
            if rerun {
                rerun = false
                refresh()
            }
        }
    }

    /// Run does one refresh pass.
    private func run() async {
        status = PhotoAccess.status
        if granted, watcher == nil {
            watcher = LibraryWatcher { [weak self] in self?.libraryChanged() }
        }
        pruneSets()
        let metrics = deviceMetrics()
        try? store.saveDeviceMetrics(metrics)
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
        if granted {
            saveAlbums()
        }
        let calendar = Calendar.current
        var resolved: [(family: Family, spec: PoolSpec, start: Int)] = []
        var rows: [WidgetRow] = []
        for info in mine {
            let family = Family(info.family)
            guard let intent = info.widgetConfigurationIntent(of: PhotoWidgetIntent.self) else { continue }
            switch intent.resolve(family: family, store: store, calendar: calendar) {
            case .incomplete(let text):
                rows.append(WidgetRow(
                    id: "\(rows.count)-incomplete", family: family, source: source(for: intent),
                    poolKey: nil, start: 0, status: text, photos: 0, photoPath: nil, warning: nil
                ))
            case .ready(let spec):
                let start = intent.start ?? 0
                resolved.append((family, spec, start))
                rows.append(WidgetRow(
                    id: "\(rows.count)-\(spec.key)", family: family, source: source(for: intent),
                    poolKey: spec.key, start: start, status: status(for: spec.key), photos: photoCount(spec.key),
                    photoPath: photoPath(for: spec, start: start), warning: warning(for: spec)
                ))
            }
        }
        widgets = rows
        usedBytes = store.bytes()
        if !granted {
            resolved.removeAll { ((try? Library.copies($0.spec, store: store)) ?? [:]).isEmpty }
        }
        guard granted || !resolved.isEmpty else {
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        if granted { keepMissing() }
        let jobs = Refill.jobs(resolved)
        let preparer = Preparer(store: store, calendar: calendar, metrics: metrics)
        let first = priority
        priority = nil
        _ = await Refill.shared.exclusive {
            await Refill.shared.pass(
                jobs, preparer: preparer, priority: first, budget: nil,
                report: { self.busy = $0 },
                poolChanged: { self.poolChanged($0, jobs: jobs) }
            )
        }
        busy = nil
        usedBytes = store.bytes()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// KeepMissing copies the photos Kept sets still lack, beside the pass so a slow download never
    /// holds up the widgets.
    private func keepMissing() {
        guard keeping == nil else { return }
        keeping = Task {
            let outcome = await Keeper(store: store).keepMissing()
            keeping = nil
            keepFailures = outcome.failed
            if !outcome.made.isEmpty { usedBytes = store.bytes() }
        }
    }

    /// PoolChanged updates the rows that read a pool after work on it.
    private func poolChanged(_ key: String, jobs: [String: PoolJob]) {
        guard let spec = jobs[key]?.spec else { return }
        widgets = widgets.map { row in
            guard row.poolKey == key else { return row }
            var updated = row
            updated.status = status(for: key)
            updated.photos = photoCount(key)
            updated.photoPath = photoPath(for: spec, start: row.start)
            return updated
        }
        usedBytes = store.bytes()
    }

    /// DeviceMetrics reads this device's screen, which sizes prepared photos.
    private func deviceMetrics() -> DeviceMetrics {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene else { return store.deviceMetrics() ?? Background.fallbackMetrics }
        let size = scene.screen.bounds.size
        return DeviceMetrics(
            width: size.width, height: size.height, scale: scene.screen.scale,
            isPad: scene.traitCollection.userInterfaceIdiom == .pad
        )
    }

    /// PhotoCount returns how many photos a pool holds.
    private func photoCount(_ key: String) -> Int { (try? store.manifest(key))?.items.count ?? 0 }

    /// SaveAlbums lists user and system albums for the widget editor.
    private func saveAlbums() {
        var albums: [AlbumRef] = []
        let smart: [PHAssetCollectionSubtype] = [
            .smartAlbumUserLibrary, .smartAlbumFavorites, .smartAlbumRecentlyAdded, .smartAlbumSelfPortraits,
            .smartAlbumDepthEffect, .smartAlbumPanoramas, .smartAlbumLivePhotos, .smartAlbumLongExposures,
            .smartAlbumRAW, .smartAlbumScreenshots,
        ]
        for subtype in smart {
            let found = PhotoAccess.albums(.smartAlbum, subtype)
            found.enumerateObjects { collection, _, _ in
                albums.append(AlbumRef(
                    id: collection.localIdentifier, title: collection.localizedTitle ?? "Album", isSmart: true
                ))
            }
        }
        for subtype in [PHAssetCollectionSubtype.albumRegular, .albumCloudShared] {
            let found = PhotoAccess.albums(.album, subtype)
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

    /// Warning explains when limited access shrinks a source.
    private func warning(for spec: PoolSpec) -> String? {
        guard status == .limited, spec.source.kind != .handPicked else { return nil }
        return "This source sees only the photos you shared with Matboard. Allow full access to use all of them."
    }

    /// SaveSet adds or replaces a set and refreshes the widgets that use it. Made holds photos the
    /// editor copied. Copies the saved sets no longer use are deleted, and the refresh makes any
    /// still missing.
    func saveSet(_ set: PhotoSet, made: Set<String> = []) {
        let before = PhotoSet.keptIDs(sets.filter { $0.id == set.id }).union(made)
        if let index = sets.firstIndex(where: { $0.id == set.id }) {
            sets[index] = set
        } else {
            sets.append(set)
        }
        persistSets(changed: set.id, unkept: before.subtracting(PhotoSet.keptIDs([set])))
    }

    /// SavingLoss works out what saving a set would delete for good.
    func savingLoss(_ set: PhotoSet, made: Set<String>) -> KeepLoss {
        KeepLoss.saving(
            set, over: sets.first { $0.id == set.id }, others: sets.filter { $0.id != set.id }, copies: copied(),
            made: made, certain: PhotoAccess.whole, inLibrary: inLibrary
        )
    }

    /// DeletingLoss works out what deleting a set would delete for good.
    func deletingLoss(_ set: PhotoSet) -> KeepLoss {
        KeepLoss.deleting(
            set, others: sets.filter { $0.id != set.id }, copies: copied(), certain: PhotoAccess.whole,
            inLibrary: inLibrary
        )
    }

    /// Copied returns the photos that have a kept copy.
    func copied() -> Set<String> { Set(((try? store.kept()) ?? [:]).keys) }

    /// InLibrary returns which photos the library has, hidden ones included.
    func inLibrary(_ ids: Set<String>) -> Set<String> {
        Library.present(Array(ids), keepHidden: true)
    }

    /// DeleteSet removes a set and the copies only it used.
    func deleteSet(_ set: PhotoSet) {
        sets.removeAll { $0.id == set.id }
        persistSets(changed: nil, unkept: PhotoSet.keptIDs([set]))
    }

    /// PersistSets writes the sets, then deletes the copies in unkept that no saved set uses. The
    /// store checks the sets on disk, so a failed write never costs a copy. A changed set's pools
    /// drop photos no longer in it, and the refresh that follows fills them again.
    private func persistSets(changed: UUID?, unkept: Set<String>) {
        do {
            try store.saveSets(sets)
        } catch {
            problem = "The set could not be saved."
        }
        if let changed, let set = sets.first(where: { $0.id == changed }) {
            pruneSetPools(set)
        }
        do {
            try store.removeKept(unkept)
            try store.confirmKept()
        } catch {
            log.error("kept copies not updated: \(String(describing: error), privacy: .public)")
        }
        refresh()
    }

    /// ReadableCount counts the photos in a set that a widget can show, leaving out photos not
    /// shared with Matboard, deleted, or hidden.
    func readableCount(_ set: PhotoSet) -> Int {
        Library.available(set, store: store)?.count ?? set.items.count
    }

    /// LibraryChanged drops photos deleted from the library from sets and pools, then refreshes
    /// when anything left, so a deletion made while the app runs leaves the widgets at once.
    private func libraryChanged() {
        let changed = pruneSets()
        var purged = 0
        for key in store.manifests().keys {
            purged += Library.purgeGone(key, store: store)
        }
        guard changed || purged > 0 else { return }
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
    }

    /// PruneSets removes photos deleted from the library from every set and its pools, except
    /// those a Kept set has a copy of, and reports whether any set changed. It runs only with
    /// full access, because with limited access a photo the owner stopped sharing looks the same
    /// as a deleted one.
    @discardableResult
    private func pruneSets() -> Bool {
        guard status == .authorized else { return false }
        var changed: [PhotoSet] = []
        for index in sets.indices {
            let ids = sets[index].items.map(\.assetID)
            guard let found = Library.available(sets[index], keepHidden: true, store: store),
                  found.count < Set(ids).count
            else { continue }
            sets[index].items.removeAll { !found.contains($0.assetID) }
            changed.append(sets[index])
        }
        guard !changed.isEmpty else { return false }
        do {
            try store.saveSets(sets)
        } catch {
            problem = "The set could not be saved."
        }
        changed.forEach(pruneSetPools)
        return true
    }

    /// PruneSetPools removes photos taken out of a set from every pool built on it, keeping at
    /// least the photos still in the set.
    private func pruneSetPools(_ set: PhotoSet) {
        let members = Set(set.items.map(\.assetID))
        for (key, manifest) in store.manifests() where manifest.spec.source.kind == .handPicked
            && manifest.spec.source.collectionID == set.id.uuidString {
            var removed: [String] = []
            try? store.withLock(key) {
                guard var current = try store.manifest(key) else { return }
                removed = current.items.filter { !members.contains($0.assetID) }.map(\.file)
                guard !removed.isEmpty else { return }
                current.items.removeAll { removed.contains($0.file) }
                try store.saveManifest(current)
            }
            removed.forEach { store.removeImage($0, key: key) }
        }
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

/// LibraryWatcher passes photo library changes to a handler on the main actor. Make one only once
/// Matboard may read photos, since registering shows the system prompt.
final class LibraryWatcher: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    /// Handler runs after each change.
    private let handler: @MainActor () -> Void

    /// Init registers the watcher with the photo library.
    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    /// PhotoLibraryDidChange hands the change to the main actor.
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in handler() }
    }
}
