import Foundation

/// SetDraft is an unsaved set put aside while the owner turns on photo access in Settings, since
/// iOS closes the app when that changes.
struct SetDraft: Codable, Equatable {
    /// MaxAge is how long a draft is worth opening again.
    static let maxAge: TimeInterval = 24 * 60 * 60

    /// Date is when the draft was saved.
    var date: Date
    /// Set is the set as it was in the editor.
    var set: PhotoSet
}

extension Store {
    /// DraftPath is where the draft is.
    private static let draftPath = "config/draft.json"

    /// SaveDraft puts an unsaved set aside.
    func saveDraft(_ draft: SetDraft) throws { try save(draft, Self.draftPath) }

    /// TakeDraft returns the set put aside, unless it is too old, and deletes it so it opens once.
    func takeDraft(now: Date) -> PhotoSet? {
        let draft = try? load(SetDraft.self, Self.draftPath)
        dropDraft()
        guard let draft, now.timeIntervalSince(draft.date) < SetDraft.maxAge else { return nil }
        return draft.set
    }

    /// DropDraft deletes the draft, if there is one.
    func dropDraft() {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(Self.draftPath))
    }
}
