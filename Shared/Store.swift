import Foundation
import os

/// StoreError lists what can go wrong reading or writing shared files.
enum StoreError: Error {
    case encode
    /// Read is a file that could not be read, which may pass.
    case read
    /// Decode is a file that was read but makes no sense, which means it is damaged.
    case decode
    case write
    case full

    /// Init tells a full disk from any other failed write.
    init(writing error: Error) {
        let failed = error as NSError
        let cause = failed.userInfo[NSUnderlyingErrorKey] as? NSError
        let full = (error as? CocoaError)?.code == .fileWriteOutOfSpace
            || [failed, cause].contains { $0?.domain == NSPOSIXErrorDomain && $0?.code == Int(ENOSPC) }
        self = full ? .full : .write
    }
}

/// Store reads and writes Matboard's shared files in the app group container, the only channel
/// between the app and its widget.
struct Store: Sendable {
    /// AppGroup is the app group both targets belong to.
    static let appGroup = "group.com.dcadolph.matboard"

    /// Root is the directory that holds every shared file.
    let root: URL
    /// DiagnosticsRoot holds measurement logs. On a device it sits where the cable tools can copy
    /// it from, outside Root.
    let diagnosticsRoot: URL

    /// Init makes a store at root, with diagnostics inside it unless placed elsewhere.
    init(root: URL, diagnosticsRoot: URL? = nil) {
        self.root = root
        self.diagnosticsRoot = diagnosticsRoot ?? root.appendingPathComponent("diagnostics", isDirectory: true)
    }

    /// Shared is the store inside the app group container.
    static var shared: Store {
        let manager = FileManager.default
        let base = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Store(
            root: base.appendingPathComponent("Matboard", isDirectory: true),
            diagnosticsRoot: base.appendingPathComponent("Library/Diagnostics", isDirectory: true)
        )
    }

    /// Log records store failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "store")

    /// Load decodes the file at path, or returns nil when it does not exist.
    func load<T: Decodable>(_ type: T.Type, _ path: String) throws -> T? {
        let url = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try read(url)
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(T.self, from: data)
        } catch {
            Self.log.error("load failed: \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw StoreError.decode
        }
    }

    /// Read returns a file's bytes.
    private func read(_ url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url)
        } catch {
            let name = url.lastPathComponent
            Self.log.error("read failed: \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw StoreError.read
        }
    }

    /// StartOver replaces a damaged settings file with value, once a copy of it is set aside beside
    /// it. When either step fails the damaged file stays as it was.
    func startOver<T: Encodable>(_ value: T, _ name: String) throws {
        let config = root.appendingPathComponent("config")
        let data = try read(config.appendingPathComponent("\(name).json"))
        do {
            try data.write(to: config.appendingPathComponent("\(name)-damaged.json"), options: .atomic)
        } catch {
            throw StoreError(writing: error)
        }
        try save(value, "config/\(name).json")
    }

    /// Save encodes value to path, replacing the old file in one step.
    func save<T: Encodable>(_ value: T, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw StoreError.encode
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            Self.log.error("save failed: \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw StoreError(writing: error)
        }
    }

    /// Sets returns the hand-picked sets.
    func sets() throws -> [PhotoSet] { try load([PhotoSet].self, "config/sets.json") ?? [] }

    /// SaveSets replaces the hand-picked sets.
    func saveSets(_ sets: [PhotoSet]) throws { try save(sets, "config/sets.json") }

    /// Presets returns the named looks.
    func presets() throws -> [Preset] { try load([Preset].self, "config/presets.json") ?? [] }

    /// SavePresets replaces the named looks.
    func savePresets(_ presets: [Preset]) throws { try save(presets, "config/presets.json") }

    /// Albums returns the albums the app last listed.
    func albums() throws -> [AlbumRef] { try load([AlbumRef].self, "config/albums.json") ?? [] }

    /// SaveAlbums replaces the album list.
    func saveAlbums(_ albums: [AlbumRef]) throws { try save(albums, "config/albums.json") }

    /// Access returns the photo access the app last saw.
    func access() throws -> AccessState? { try load(AccessState.self, "config/access.json") }

    /// SaveAccess records photo access for the widget.
    func saveAccess(_ access: AccessState) throws { try save(access, "config/access.json") }

    /// Places returns cached place names keyed by rounded coordinate.
    func places() throws -> [String: String] { try load([String: String].self, "config/places.json") ?? [:] }

    /// SavePlaces replaces the place name cache.
    func savePlaces(_ places: [String: String]) throws { try save(places, "config/places.json") }

    /// PoolDirectory returns the directory holding a pool's images.
    func poolDirectory(_ key: String) -> URL {
        root.appendingPathComponent("pools/\(key)", isDirectory: true)
    }

    /// Manifest returns a pool's manifest, or nil when it was never prepared.
    func manifest(_ key: String) throws -> PoolManifest? {
        try load(PoolManifest.self, "pools/\(key)/manifest.json")
    }

    /// SaveManifest replaces a pool's manifest. Images it stops listing are removed by whoever
    /// replaced them, since another process may be writing an image it has not listed yet.
    func saveManifest(_ manifest: PoolManifest) throws {
        try save(manifest, "pools/\(manifest.key)/manifest.json")
    }

    /// RemoveImage deletes one prepared image.
    func removeImage(_ file: String, key: String) {
        try? FileManager.default.removeItem(at: poolDirectory(key).appendingPathComponent(file))
    }

    /// Sweep deletes images a pool's manifest does not list and that are older than age, left
    /// behind by work that stopped partway.
    func sweep(_ key: String, olderThan age: TimeInterval, now: Date) {
        guard let manifest = try? manifest(key) else { return }
        let keep = Set(manifest.items.map(\.file) + ["manifest.json"])
        let directory = poolDirectory(key)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where !keep.contains(name) {
            let url = directory.appendingPathComponent(name)
            let made = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let made, now.timeIntervalSince(made) < age { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Manifests returns every pool manifest that can be read, keyed by pool key.
    func manifests() -> [String: PoolManifest] {
        let directory = root.appendingPathComponent("pools", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var found: [String: PoolManifest] = [:]
        for name in names {
            if let manifest = try? manifest(name) { found[name] = manifest }
        }
        return found
    }

    /// WithLock runs body while holding the pool's lock, shared by the app and the widget, so
    /// read-change-write steps on a manifest or history never interleave.
    func withLock<T>(_ key: String, _ body: () throws -> T) throws -> T {
        let directory = root.appendingPathComponent("locks", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("\(key).lock").path
        let handle = open(path, O_CREAT | O_RDWR, 0o644)
        guard handle >= 0 else { throw StoreError.write }
        defer { close(handle) }
        guard flock(handle, LOCK_EX) == 0 else { throw StoreError.write }
        defer { flock(handle, LOCK_UN) }
        return try body()
    }

    /// DeviceMetrics returns the screen the app last ran on.
    func deviceMetrics() -> DeviceMetrics? { try? load(DeviceMetrics.self, "config/device.json") }

    /// SaveDeviceMetrics records the screen for the widget and background work.
    func saveDeviceMetrics(_ metrics: DeviceMetrics) throws {
        guard deviceMetrics() != metrics else { return }
        try save(metrics, "config/device.json")
    }

    /// Bytes returns the disk space everything under Root uses.
    func bytes() -> Int { Self.bytes(in: root) }

    /// Bytes returns the disk space a directory's files use.
    static func bytes(in directory: URL) -> Int {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let walk = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else {
            return 0
        }
        var total = 0
        for case let url as URL in walk {
            total += fileBytes(url)
        }
        return total
    }

    /// FileBytes returns the disk space one file uses, or zero when there is no such file.
    static func fileBytes(_ url: URL) -> Int {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0
    }

    /// AppendDiagnostic adds an entry to a measurement log, keeping the most recent 60.
    func appendDiagnostic<T: Codable>(_ entry: T, log name: String) {
        let url = diagnosticsRoot.appendingPathComponent("\(name).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var entries = (try? Data(contentsOf: url)).flatMap { try? decoder.decode([T].self, from: $0) } ?? []
        entries.append(entry)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Array(entries.suffix(60))) else { return }
        try? FileManager.default.createDirectory(at: diagnosticsRoot, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// State returns what a pool's widgets changed on their own.
    func state(_ key: String) throws -> WidgetState {
        try load(WidgetState.self, "state/\(key).json") ?? WidgetState(offset: 0)
    }

    /// Advance moves a pool's widgets on by one photo, once the pool has written down what came up before.
    func advance(_ key: String, now: Date = Date(), calendar: Calendar = .current) throws {
        try withLock(key) {
            var current = try state(key)
            if let pool = try? manifest(key) {
                try? saveManifest(pool.settled(offset: current.offset, now: now, calendar: calendar))
            }
            current.offset += 1
            try save(current, "state/\(key).json")
        }
    }

    /// Change is the one way to change a pool that exists. It holds the pool's lock while body edits the
    /// pool, keeps every widget on its photo, gives starts without a seat one, saves, and deletes the images
    /// the pool no longer lists. Create makes the pool when there is none, and without it nothing happens.
    /// It returns the pool as saved.
    @discardableResult
    func change(
        _ key: String, seating starts: [Int] = [], now: Date, calendar: Calendar, create: (() -> PoolManifest)? = nil,
        _ body: (inout PoolManifest) throws -> Void
    ) throws -> PoolManifest? {
        try withLock(key) {
            let saved = try manifest(key)
            guard let before = saved ?? create?() else { return nil }
            var after = before
            try body(&after)
            let offset = (try? state(key))?.offset ?? 0
            after.rearrange(from: before, offset: offset, now: now, calendar: calendar)
            after.seat(starts, offset: offset, now: now, calendar: calendar)
            guard after != saved else { return after }
            try saveManifest(after)
            Set(before.items.map(\.file)).subtracting(after.items.map(\.file)).forEach { removeImage($0, key: key) }
            return after
        }
    }

    /// History returns what a pool has already used.
    func history(_ key: String) throws -> History { try load(History.self, "history/\(key).json") ?? .empty }

    /// SaveHistory replaces a pool's history.
    func saveHistory(_ history: History, _ key: String) throws { try save(history, "history/\(key).json") }

    /// RemovePools deletes every pool, state, and history file whose key is not in keep.
    func removePools(except keep: Set<String>) {
        let manager = FileManager.default
        let shared = [Self.keptLock, Self.hiddenLock]
        for folder in ["pools", "state", "history", "locks"] {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            let names = (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names {
                let key = (name as NSString).deletingPathExtension
                guard !keep.contains(key), !(folder == "locks" && shared.contains(key)) else { continue }
                try? manager.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }
}
