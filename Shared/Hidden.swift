import Foundation
import os

/// HiddenUnsaved holds photos seen hidden that could not be written down, by store, for as long as
/// this process runs.
private let hiddenUnsaved = OSAllocatedUnfairLock<[URL: Set<String>]>(initialState: [:])

extension Store {
    /// HiddenLock names the lock that guards the list of hidden photos.
    static let hiddenLock = "hidden"
    /// HiddenPath is the list's file. It is apart from the sets, so it can never undo a saved set.
    private static let hiddenPath = "config/hidden.json"
    /// HiddenLog records failures without photo contents.
    private static let hiddenLog = Logger(subsystem: "com.dcadolph.matboard", category: "hidden")

    /// Hidden returns the photos Matboard last saw hidden in Photos.
    func hidden() throws -> Set<String> {
        let unsaved = hiddenUnsaved.withLock { $0[root] ?? [] }
        return try (load(Set<String>.self, Self.hiddenPath) ?? []).union(unsaved)
    }

    /// NoteHidden remembers which of the photos Photos returned are hidden, forgets the ones that no
    /// longer are, and returns every photo remembered. A photo that is not in found keeps its state. When
    /// the list cannot be written, the photos count as hidden while the app runs, and the next call
    /// tries again.
    @discardableResult
    func noteHidden(_ found: [String: Bool]) throws -> Set<String> {
        let seen = Set(found.filter(\.value).keys)
        let clear = Set(found.keys).subtracting(seen)
        let known = try hidden()
        let unsaved = hiddenUnsaved.withLock { $0[root] ?? [] }
        guard !unsaved.isEmpty || !seen.isSubset(of: known) || !known.isDisjoint(with: clear) else { return known }
        hiddenUnsaved.withLock { $0[root] = unsaved.union(seen).subtracting(clear) }
        do {
            try changeHidden { $0 = $0.union(unsaved).union(seen).subtracting(clear) }
            hiddenUnsaved.withLock { $0[root]?.subtract(unsaved.union(seen)) }
        } catch {
            Self.hiddenLog.error("hidden photos not saved: \(String(describing: error), privacy: .public)")
        }
        return known.union(seen).subtracting(clear)
    }

    /// ShowKept forgets that photos were hidden, because the owner asked to see their kept copies.
    func showKept(_ ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        try changeHidden { $0.subtract(ids) }
        hiddenUnsaved.withLock { $0[root]?.subtract(ids) }
    }

    /// ForgetHidden forgets the photos that no saved set has. It forgets nothing while the sets cannot be
    /// read.
    func forgetHidden() throws {
        let members = Set(try sets().flatMap { $0.items.map(\.assetID) })
        hiddenUnsaved.withLock { $0[root]?.formIntersection(members) }
        guard !(try hidden()).isSubset(of: members) else { return }
        try changeHidden { $0.formIntersection(members) }
    }

    /// ReplaceHidden starts a new list with ids in place of one that is damaged.
    func replaceHidden(_ ids: Set<String>) throws {
        try withLock(Self.hiddenLock) { try save(ids, Self.hiddenPath) }
    }

    /// ChangeHidden applies a change to the list on disk, writing only when something changed.
    private func changeHidden(_ change: (inout Set<String>) -> Void) throws {
        try withLock(Self.hiddenLock) {
            let old = try load(Set<String>.self, Self.hiddenPath) ?? []
            var new = old
            change(&new)
            if new != old { try save(new, Self.hiddenPath) }
        }
    }
}

extension Library {
    /// Look asks Photos about ids and remembers which are hidden. Found is what Photos returned. Hidden
    /// holds the photos among ids to leave out: hidden now, or hidden when Photos last returned them. A
    /// photo hidden while the Hidden album was open stays out once the album is locked, when Photos no
    /// longer says anything about it.
    static func look(_ ids: [String], store: Store) throws -> (found: [String: Bool], hidden: Set<String>) {
        let found = found(ids)
        do {
            return (found, try store.noteHidden(found).intersection(ids))
        } catch StoreError.decode {
            // Which copies were hidden is lost with the list, so every copy Photos cannot vouch for stays
            // out until the owner shows it again.
            let kept = Array(try store.kept().keys)
            let library = Self.found(kept)
            try store.replaceHidden(Set(kept.filter { library[$0] != false }))
            return (found, try store.noteHidden(found).intersection(ids))
        }
    }
}
