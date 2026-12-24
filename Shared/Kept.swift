import Foundation

/// KeptPhoto is one display copy Matboard holds of a photo in a Kept set, so the photo stays even
/// after it is deleted from the library.
struct KeptPhoto: Codable, Hashable, Sendable {
    /// AssetID is the photo's local identifier in the photo library.
    var assetID: String
    /// File is the copy's file name inside the kept directory.
    var file: String
    /// Date is when the photo was taken.
    var date: Date?
    /// Latitude is where the photo was taken, when known.
    var latitude: Double?
    /// Longitude is where the photo was taken, when known.
    var longitude: Double?
    /// Place is the place name the photo was taken at, when known.
    var place: String?
    /// Width is the copy's width in pixels.
    var width: Int
    /// Height is the copy's height in pixels.
    var height: Int
    /// Provisional marks a copy made in an open set editor. Only marked copies are ever cleaned
    /// up without being asked, since any other copy could be the only one left.
    var provisional: Bool
}

extension Store {
    /// KeptLock names the lock that guards the kept index.
    static let keptLock = "kept"

    /// KeptDirectory holds the kept copies and their index.
    var keptDirectory: URL { root.appendingPathComponent("kept", isDirectory: true) }

    /// Kept returns every kept copy by asset identifier. It throws when the index cannot be read,
    /// so a damaged index is never taken for an empty one and written over.
    func kept() throws -> [String: KeptPhoto] { try load([String: KeptPhoto].self, "kept/index.json") ?? [:] }

    /// KeptURL returns where a kept copy's image is.
    func keptURL(_ photo: KeptPhoto) -> URL { keptDirectory.appendingPathComponent(photo.file) }

    /// AddKept saves a copy's image and lists it. A photo already kept stays as it is, and the
    /// result says whether a new copy was made.
    @discardableResult
    func addKept(_ photo: KeptPhoto, data: Data) throws -> Bool {
        try withLock(Self.keptLock) {
            var index = try kept()
            guard index[photo.assetID] == nil else { return false }
            let url = keptURL(photo)
            do {
                try FileManager.default.createDirectory(at: keptDirectory, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                throw StoreError(writing: error)
            }
            index[photo.assetID] = photo
            do {
                try save(index, "kept/index.json")
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
            return true
        }
    }

    /// ConfirmKept clears the provisional mark on every copy a saved Kept set uses.
    func confirmKept() throws {
        try withLock(Self.keptLock) {
            var index = try kept()
            let marked = PhotoSet.keptIDs(try sets()).filter { index[$0]?.provisional == true }
            guard !marked.isEmpty else { return }
            for id in marked {
                index[id]?.provisional = false
            }
            try save(index, "kept/index.json")
        }
    }

    /// DropProvisional deletes provisional copies no saved Kept set uses: the ones in ids when an
    /// editor is canceled, or all of them at launch. It returns how many it deleted.
    @discardableResult
    func dropProvisional(_ ids: Set<String>? = nil) throws -> Int {
        try dropKept { $0.provisional && (ids?.contains($0.assetID) ?? true) }
    }

    /// RemoveKept deletes the copies in ids, sparing any a saved Kept set still uses. Save the sets
    /// first. It returns how many it deleted.
    @discardableResult
    func removeKept(_ ids: Set<String>) throws -> Int {
        try dropKept { ids.contains($0.assetID) }
    }

    /// DropKept deletes the matching copies that no saved Kept set uses. The index is written
    /// before any image goes, so it never lists a missing one.
    private func dropKept(where matches: (KeptPhoto) -> Bool) throws -> Int {
        try withLock(Self.keptLock) {
            var index = try kept()
            let needed = PhotoSet.keptIDs(try sets())
            let gone = index.values.filter { matches($0) && !needed.contains($0.assetID) }
            guard !gone.isEmpty else { return 0 }
            for photo in gone {
                index[photo.assetID] = nil
            }
            try save(index, "kept/index.json")
            for photo in gone {
                try? FileManager.default.removeItem(at: keptURL(photo))
            }
            return gone.count
        }
    }

    /// KeptBytes returns the disk space the copies of the given photos use, measured the same way
    /// as the totals.
    func keptBytes(_ ids: Set<String>) -> Int {
        ((try? kept()) ?? [:]).values.filter { ids.contains($0.assetID) }.reduce(0) { total, photo in
            total + Self.fileBytes(keptURL(photo))
        }
    }

    /// KeptBytes returns the disk space kept copies use, without the list that names them.
    func keptBytes() -> Int {
        Self.bytes(in: keptDirectory) - Self.fileBytes(keptDirectory.appendingPathComponent("index.json"))
    }

    /// PreparedBytes returns the disk space that counts toward the cap on prepared photos, which
    /// is everything but kept copies.
    func preparedBytes() -> Int { max(0, bytes() - keptBytes()) }
}
