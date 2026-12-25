import Foundation

/// SetPhotos sorts a set's photos by where Matboard finds them. The Sets list and the editor both
/// use it, so they always agree on the count.
struct SetPhotos: Equatable {
    /// Copied holds every photo with a kept copy, whether or not it is in the set.
    var copied: Set<String> = []
    /// OnlyHere holds photos with a kept copy that the library does not have.
    var onlyHere: Set<String> = []
    /// Hidden holds photos that are hidden in Photos.
    var hidden: Set<String> = []
    /// Missing holds photos that are neither in the library nor kept, which is known only with full
    /// access.
    var missing: Set<String> = []
    /// Whole is true when Matboard sees the whole library, so a photo it lacks is deleted.
    var whole = true

    /// Init starts with nothing known.
    init() {}

    /// Init sorts ids. Copies are the photos with a kept copy, or nil when that cannot be told, and
    /// then nothing is called missing. Found holds the photos the library has, and whether each is
    /// hidden.
    init(_ ids: Set<String>, copies: Set<String>?, found: [String: Bool], whole: Bool) {
        copied = copies ?? []
        self.whole = whole
        let absent = ids.subtracting(found.keys)
        onlyHere = absent.intersection(copied)
        hidden = Set(found.filter(\.value).keys).intersection(ids)
        missing = whole && copies != nil ? absent.subtracting(copied) : []
    }

    /// Counted returns the items Matboard has, leaving out the missing ones.
    func counted(_ items: [SetItem]) -> [SetItem] { items.filter { !missing.contains($0.assetID) } }

    /// LostAll reports whether every one of the items is missing.
    func lostAll(_ items: [SetItem]) -> Bool { !items.isEmpty && counted(items).isEmpty }
}
