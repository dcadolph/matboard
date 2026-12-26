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
    /// Status says how the widget is doing.
    var status: WidgetStatus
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
    /// Start is the hidden start of the widget the photo was tapped on.
    var start: Int

    var id: String { "\(poolKey) \(assetID) \(start)" }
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
    /// Problem is the error to show, until the owner closes its alert.
    @Published var problem: Problem?
    /// Asking is the damaged list whose alert offers to start over, until the owner closes it.
    @Published var asking: Problem.Kind?
    /// Damaged holds the lists that were read but make no sense. Opening Matboard again won't help.
    @Published private(set) var damaged: Set<Problem.Kind> = []
    /// Unread holds the lists that could not be read, which may pass.
    @Published private(set) var unread: Set<Problem.Kind> = []
    /// WidgetsUnread is true while iOS would not say which widgets are on the Home Screen.
    @Published private(set) var widgetsUnread = false

    /// LibraryChanges counts changes to the photo library, so an open editor looks again.
    @Published private(set) var libraryChanges = 0

    /// KeptPhotosName is the set that holds every kept copy after the owner starts over.
    nonisolated static let keptPhotosName = "Kept photos"

    /// Notice is an alert waiting for its turn, since only one shows at a time.
    private enum Notice {
        /// Problem says something went wrong.
        case problem(Problem)
        /// Damage offers to start over.
        case damage(Problem.Kind)
    }

    /// Notices are the alerts still to show, first one first.
    private var notices: [Notice] = []
    /// DraftTaken is true once the draft was looked for.
    private var draftTaken = false
    /// Store is the shared store.
    let store: Store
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

    /// Identifying is the last lookup of cloud identifiers.
    private(set) var identifying: Task<Void, Never>?
    /// Identified holds the photos already looked up since launch, so each is tried once.
    private var identified: Set<String> = []
    /// CloudIDs looks up cloud identifiers by local identifier.
    private let cloudIDs: @Sendable ([String]) -> [String: String]

    /// Init makes a model on the shared store unless another is given.
    init(
        store: Store = .shared,
        cloudIDs: @escaping @Sendable ([String]) -> [String: String] = { PhotoAccess.cloudIDs($0) }
    ) {
        self.store = store
        self.cloudIDs = cloudIDs
    }

    /// Granted reports whether the app can read any photos.
    var granted: Bool { PhotoAccess.allowsReading(status) }

    /// Load reads the sets and the presets, each on its own so one damaged file does not hide the
    /// other, then shows what went wrong.
    func load() {
        read([.set, .preset])
        if !unread.isEmpty { notices.insert(.problem(.unreadable), at: 0) }
        showNext()
    }

    /// Retry reads again what could not be read before. Call it when the app comes to the front.
    func retry() {
        guard !unread.isEmpty else { return }
        read([.set, .preset].filter(unread.contains))
        showNext()
    }

    /// Read reads each list and notes the ones that are damaged or could not be read.
    private func read(_ kinds: [Problem.Kind]) {
        for kind in kinds {
            do {
                switch kind {
                case .set: sets = try store.sets()
                case .preset: presets = try store.presets()
                }
                settle(kind)
            } catch StoreError.read {
                unread.insert(kind)
            } catch {
                unread.remove(kind)
                damaged.insert(kind)
                notices.append(.damage(kind))
            }
        }
    }

    /// Settle notes that a list is fine again.
    private func settle(_ kind: Problem.Kind) {
        if damaged.contains(kind) { damaged.remove(kind) }
        if unread.contains(kind) { unread.remove(kind) }
    }

    /// Quiet is true while no alert is on screen.
    var quiet: Bool { problem == nil && asking == nil }

    /// ShowNext shows the next alert once the last one is gone. After them all it opens the draft a
    /// trip to Settings left, once. The draft waits while the sets cannot be read, since it could
    /// not be saved.
    func showNext() {
        guard quiet else { return }
        if !notices.isEmpty {
            switch notices.removeFirst() {
            case .problem(let next): problem = next
            case .damage(let kind): asking = kind
            }
            return
        }
        guard !draftTaken, !damaged.contains(.set), !unread.contains(.set) else { return }
        draftTaken = true
        if let left = store.takeDraft(now: Date()) { draft = left }
    }

    /// AskToStartOver brings a damaged list's alert back.
    func askToStartOver(_ kind: Problem.Kind) { asking = kind }

    /// DamageWords are the words of a damaged list's alert.
    func damageWords(_ kind: Problem.Kind) -> Problem { .damaged(kind, kept: !keptItems().isEmpty) }

    /// StartOver sets a damaged list aside and begins a new one. The new list of sets holds every
    /// kept copy in one set, so none is left where nobody can see or remove it. A failure changes
    /// nothing, and its alert waits for the question's to close.
    func startOver(_ kind: Problem.Kind) {
        do {
            if TestSwitches.on(TestSwitches.failSaves) { throw StoreError.full }
            switch kind {
            case .set:
                sets = try replaceDamaged(kind, read: store.sets) {
                    let kept = keptItems()
                    return kept.isEmpty
                        ? [] : [PhotoSet(id: UUID(), name: Self.keptPhotosName, items: kept, keep: true)]
                }
            case .preset:
                presets = try replaceDamaged(kind, read: store.presets) { [] }
            }
            settle(kind)
            refresh()
        } catch {
            log.error("start over failed: \(String(describing: error), privacy: .public)")
            notices.insert(.problem(.notStartedOver), at: 0)
        }
    }

    /// ReplaceDamaged returns the list on disk if it can be opened after all, or else puts a new one
    /// in its place.
    private func replaceDamaged<T: Encodable>(
        _ kind: Problem.Kind, read: () throws -> [T], with new: () -> [T]
    ) throws -> [T] {
        do {
            return try read()
        } catch StoreError.decode {
            let list = new()
            try store.startOver(list, kind.file)
            return list
        }
    }

    /// KeptItems lists every kept copy, oldest first and undated ones last. It leaves out copies made
    /// in an editor that was never saved, and is empty when the copies cannot be listed.
    private func keptItems() -> [SetItem] {
        ((try? store.kept()) ?? [:]).values.filter { !$0.provisional }
            .sorted { ($0.date ?? .distantFuture, $0.assetID) < ($1.date ?? .distantFuture, $1.assetID) }
            .map { SetItem(assetID: $0.assetID, focus: nil) }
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
        case .photo(let poolKey, let assetID, let start):
            viewer = ViewerTarget(poolKey: poolKey, assetID: assetID, start: start)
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
        guard let busy, busy.key == row.poolKey, row.photos < PoolPlan.firstFill, row.status.fills
        else { return row.status.text }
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
        let metrics = deviceMetrics()
        try? store.saveDeviceMetrics(metrics)
        noteHidden()
        recordCloudIDs()
        try? store.saveAccess(AccessState(granted: granted, limited: status == .limited))
        let configurations: [WidgetInfo]
        do {
            configurations = try await withCheckedThrowingContinuation { continuation in
                WidgetCenter.shared.getCurrentConfigurations { continuation.resume(with: $0) }
            }
        } catch {
            log.error("widget list failed: \(error.localizedDescription, privacy: .public)")
            widgetsUnread = true
            return
        }
        widgetsUnread = false
        let mine = TestSwitches.on(TestSwitches.noWidgets)
            ? [] : configurations.filter { $0.kind == WidgetKinds.photo }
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
                    poolKey: nil, start: 0, status: granted ? .incomplete(text) : .needsAccess, photos: 0,
                    photoPath: nil, warning: nil
                ))
            case .ready(let spec):
                let start = intent.start ?? 0
                let look = look(at: spec, start: start)
                resolved.append((family, spec, start))
                rows.append(WidgetRow(
                    id: "\(rows.count)-\(spec.key)", family: family, source: source(for: intent),
                    poolKey: spec.key, start: start, status: look.status, photos: photoCount(spec.key),
                    photoPath: look.path, warning: look.status.fills ? warning(for: spec) : nil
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
    /// holds up the widgets. It asks iOS for time to go on after the owner leaves. Whatever is not
    /// copied by then is picked up later.
    private func keepMissing() {
        guard keeping == nil else { return }
        let time = BackgroundTime()
        keeping = Task {
            let outcome = await Keeper(store: store).keepMissing()
            time.end()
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
            (updated.status, updated.photoPath) = look(at: spec, start: row.start)
            updated.photos = photoCount(key)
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

    /// PhotoPath returns the prepared photo a widget with this spec and start shows now. Like the
    /// widget, it first drops photos deleted or hidden since the pool was made.
    func photoPath(for spec: PoolSpec, start: Int) -> String? {
        _ = Library.purgeGone(spec.key, store: store)
        guard let manifest = try? store.manifest(spec.key) else { return nil }
        let offset = ((try? store.state(spec.key))?.offset ?? 0) + start
        guard let item = CurrentPhoto.item(manifest, spec: spec, offset: offset, now: Date(), calendar: .current)
        else { return nil }
        return store.poolDirectory(spec.key).appendingPathComponent(item.file).path
    }

    /// Look returns how a widget with this spec and start is doing, and the prepared photo it shows now. It
    /// has none while the widget asks for access.
    func look(at spec: PoolSpec, start: Int) -> (status: WidgetStatus, path: String?) {
        let path = photoPath(for: spec, start: start)
        let copies = (try? Library.copies(spec, store: store)) ?? [:]
        var facts = WidgetStatus.Facts(
            access: status, kind: spec.source.kind, copies: !copies.isEmpty,
            photos: (try? store.manifest(spec.key))?.items.count
        )
        switch spec.source.kind {
        case .handPicked:
            if let sets = try? store.sets() {
                let set = sets.first { $0.id.uuidString == spec.source.collectionID }
                let ids = set?.items.map(\.assetID) ?? []
                facts.gone = set == nil
                facts.unshared = !ids.isEmpty && Library.found(ids).isEmpty
            }
        case .album:
            facts.gone = granted && PhotoAccess.album(spec.source.collectionID) == nil
        case .library, .onThisDay:
            break
        }
        let status = WidgetStatus(facts)
        return (status, status == .needsAccess ? nil : path)
    }

    /// Warning explains when limited access shrinks a source.
    private func warning(for spec: PoolSpec) -> String? {
        guard status == .limited, spec.source.kind != .handPicked else { return nil }
        return "This source sees only the photos you shared with Matboard. Allow full access to use all of them."
    }

    /// NoteHidden looks at the photos of every set, so one hidden while no widget or list shows its set
    /// is remembered too.
    private func noteHidden() {
        guard granted, let sets = try? store.sets() else { return }
        _ = try? Library.look(Array(Set(sets.flatMap { $0.items.map(\.assetID) })), store: store)
    }

    /// RecordCloudIDs looks up the cloud identifiers the saved photos still lack, once per launch, and
    /// adds them to the sets saved by then. Nothing waits for it, and a photo without one is tried again
    /// at the next launch. The old phone may be gone by the time a new one needs them.
    private func recordCloudIDs() {
        guard granted, let sets = try? store.sets() else { return }
        let lacking = Set(sets.flatMap(\.items).filter { $0.cloudID == nil }.map(\.assetID)).subtracting(identified)
        guard !lacking.isEmpty else { return }
        identified.formUnion(lacking)
        identifying = Task { [cloudIDs] in
            let found = await Task.detached(priority: .utility) { cloudIDs(Array(lacking)) }.value
                .filter { !$0.value.isEmpty }
            guard !found.isEmpty else { return }
            do {
                try changeSets { sets in
                    for index in sets.indices { sets[index].identify(found) }
                }
            } catch {
                log.error("cloud identifiers not saved: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// SaveSet adds or replaces a set and refreshes the widgets that use it, or throws. When the set
    /// cannot be written nothing changes. Made holds photos the editor copied. Copies the saved sets no
    /// longer use are deleted, and the refresh makes any still missing. Shown holds photos seen hidden
    /// whose kept copies the owner wants back. It is written last, and saving again retries it.
    func saveSet(_ set: PhotoSet, made: Set<String> = [], shown: Set<String> = []) throws {
        var before = made
        try changeSets { sets in
            var set = set
            set.identify(PhotoSet.cloudIDs(sets))
            before.formUnion(PhotoSet.keptIDs(sets.filter { $0.id == set.id }))
            if let index = sets.firstIndex(where: { $0.id == set.id }) {
                sets[index] = set
            } else {
                sets.append(set)
            }
        }
        pruneSetPools(set)
        dropCopies(before.subtracting(PhotoSet.keptIDs([set])))
        if set.isKept, granted { keepMissing() }
        recordCloudIDs()
        defer { refresh() }
        try store.showKept(shown.intersection(set.items.map(\.assetID)))
    }

    /// SavingLoss works out what saving a set would delete for good.
    func savingLoss(_ set: PhotoSet, made: Set<String>) -> KeepLoss {
        KeepLoss.saving(
            set, over: sets.first { $0.id == set.id }, others: sets.filter { $0.id != set.id }, copies: copied(),
            made: made, inLibrary: inLibrary
        )
    }

    /// DeletingLoss works out what deleting a set would delete for good.
    func deletingLoss(_ set: PhotoSet) -> KeepLoss {
        KeepLoss.deleting(
            set, others: sets.filter { $0.id != set.id }, copies: copied(),
            inLibrary: inLibrary
        )
    }

    /// Copied returns the photos that have a kept copy.
    func copied() -> Set<String> { Set(((try? store.kept()) ?? [:]).keys) }

    /// InLibrary returns which photos the library has, hidden ones included.
    func inLibrary(_ ids: Set<String>) -> Set<String> {
        Library.present(Array(ids), keepHidden: true)
    }

    /// DeleteSet removes a set and the copies only it used, or throws and changes nothing.
    func deleteSet(_ set: PhotoSet) throws {
        try changeSets { $0.removeAll { $0.id == set.id } }
        dropCopies(PhotoSet.keptIDs([set]))
        refresh()
    }

    /// ChangeSets applies a change to the sets on disk, and shows it only once it is written, so the
    /// list never holds a set that would be gone at the next launch.
    private func changeSets(_ change: (inout [PhotoSet]) -> Void) throws {
        var changed = try store.sets()
        change(&changed)
        if TestSwitches.on(TestSwitches.failSaves) { throw StoreError.full }
        try store.saveSets(changed)
        sets = changed
        settle(.set)
        forgetHidden()
    }

    /// ForgetHidden forgets hidden photos that are in no saved set.
    func forgetHidden() {
        do {
            try store.forgetHidden()
        } catch {
            log.error("hidden photos not forgotten: \(String(describing: error), privacy: .public)")
        }
    }

    /// DropCopies deletes the kept copies in ids that no saved set uses, and confirms the rest. Call
    /// it only after the sets are written.
    private func dropCopies(_ ids: Set<String>) {
        do {
            try store.removeKept(ids)
            try store.confirmKept()
        } catch {
            log.error("kept copies not updated: \(String(describing: error), privacy: .public)")
        }
    }

    /// Photos sorts a set's photos by where Matboard finds them. Shown holds photos seen hidden whose
    /// kept copies the owner asked to see. When what was seen hidden cannot be read, every photo that
    /// Photos does not return counts as hidden.
    func photos(_ set: PhotoSet, shown: Set<String> = []) -> SetPhotos {
        let ids = Set(set.items.map(\.assetID))
        let look = try? Library.look(Array(ids), store: store)
        return SetPhotos(
            ids, copies: (try? store.kept()).map { Set($0.keys) }, found: look?.found ?? Library.found(Array(ids)),
            remembered: (look?.hidden ?? ids).subtracting(shown), whole: PhotoAccess.whole
        )
    }

    /// CountText says how many photos a set has. With full access it matches the editor.
    func countText(_ set: PhotoSet) -> String {
        guard PhotoAccess.whole else {
            let count = readableCount(set)
            return count == 0 && !granted ? "Needs photo access" : MissingWords.count(count)
        }
        let photos = photos(set)
        return photos.lostAll(set.items) ? MissingWords.noneFound : MissingWords.count(photos.counted(set.items).count)
    }

    /// ReadableCount counts the photos in a set that a widget can show, leaving out photos not
    /// shared with Matboard, deleted, or hidden.
    func readableCount(_ set: PhotoSet) -> Int {
        Library.available(set, store: store)?.count ?? set.items.count
    }

    /// LibraryChanged drops photos deleted from the library from every pool, then refreshes when any
    /// left, so a deletion made while the app runs leaves the widgets at once. Sets keep every photo
    /// the owner picked: a library that is briefly empty, or a new device that gave its photos new
    /// identifiers, looks the same as a deletion. Counts and widgets leave out what cannot be found.
    private func libraryChanged() {
        noteHidden()
        libraryChanges += 1
        var purged = 0
        for key in store.manifests().keys {
            purged += Library.purgeGone(key, store: store)
        }
        guard purged > 0 else { return }
        WidgetCenter.shared.reloadAllTimelines()
        refresh()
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

    /// SavePreset adds or replaces a preset, or throws and changes nothing.
    func savePreset(_ preset: Preset) throws {
        try changePresets { presets in
            if let index = presets.firstIndex(where: { $0.id == preset.id }) {
                presets[index] = preset
            } else {
                presets.append(preset)
            }
        }
    }

    /// DeletePreset removes a preset, or throws and changes nothing.
    func deletePreset(_ preset: Preset) throws {
        try changePresets { $0.removeAll { $0.id == preset.id } }
    }

    /// ChangePresets applies a change to the presets on disk, shows it once it is written, and
    /// prepares widgets again.
    private func changePresets(_ change: (inout [Preset]) -> Void) throws {
        var changed = try store.presets()
        change(&changed)
        if TestSwitches.on(TestSwitches.failSaves) { throw StoreError.full }
        try store.savePresets(changed)
        presets = changed
        settle(.preset)
        refresh()
    }
}

/// BackgroundTime keeps the app running for a short while after the owner leaves it, until end is
/// called or iOS takes the time back.
@MainActor
private final class BackgroundTime {
    /// Task names the time iOS gave.
    private var task = UIBackgroundTaskIdentifier.invalid

    /// Init asks for the time.
    init() {
        task = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    /// End gives the time back.
    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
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
