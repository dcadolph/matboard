import Foundation
import os

/// StoreError lists what can go wrong reading or writing shared files.
enum StoreError: Error {
    case encode
    case decode
    case write
}

/// Store reads and writes Matboard's shared files in the app group container, the only channel
/// between the app and its widget.
struct Store: Sendable {
    /// AppGroup is the app group both targets belong to.
    static let appGroup = "group.com.dcadolph.matboard"

    /// Root is the directory that holds every shared file.
    let root: URL

    /// Shared is the store inside the app group container.
    static var shared: Store {
        let manager = FileManager.default
        let base = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Store(root: base.appendingPathComponent("Matboard", isDirectory: true))
    }

    /// Log records store failures without photo contents.
    private static let log = Logger(subsystem: "com.dcadolph.matboard", category: "store")

    /// Load decodes the file at path, or returns nil when it does not exist.
    func load<T: Decodable>(_ type: T.Type, _ path: String) throws -> T? {
        let url = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(T.self, from: data)
        } catch {
            Self.log.error("load failed: \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw StoreError.decode
        }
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
            throw StoreError.write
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

    /// SaveManifest replaces a pool's manifest and removes images it no longer lists.
    func saveManifest(_ manifest: PoolManifest) throws {
        try save(manifest, "pools/\(manifest.key)/manifest.json")
        let keep = Set(manifest.items.map(\.file) + ["manifest.json"])
        let directory = poolDirectory(manifest.key)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where !keep.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// State returns what a pool's widgets changed on their own.
    func state(_ key: String) throws -> WidgetState {
        try load(WidgetState.self, "state/\(key).json") ?? WidgetState(offset: 0)
    }

    /// Advance moves a pool's widgets on by one photo.
    func advance(_ key: String) throws {
        var current = try state(key)
        current.offset += 1
        try save(current, "state/\(key).json")
    }

    /// History returns what a pool has already used.
    func history(_ key: String) throws -> History { try load(History.self, "history/\(key).json") ?? .empty }

    /// SaveHistory replaces a pool's history.
    func saveHistory(_ history: History, _ key: String) throws { try save(history, "history/\(key).json") }

    /// RemovePools deletes every pool, state, and history file whose key is not in keep.
    func removePools(except keep: Set<String>) {
        let manager = FileManager.default
        for folder in ["pools", "state", "history"] {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            let names = (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names {
                let key = (name as NSString).deletingPathExtension
                guard !keep.contains(key) else { continue }
                try? manager.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }
}
