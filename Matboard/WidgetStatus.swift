import Photos

/// WidgetStatus is what a row on the Widgets tab says about its widget.
enum WidgetStatus: Equatable {
    /// Ready means the widget has photos to show.
    case ready
    /// Waiting means the widget's photos were never prepared.
    case waiting
    /// Incomplete means the widget's settings lack a choice, said in its words.
    case incomplete(String)
    /// NeedsAccess means Matboard can see no photos and the widget has no kept copies.
    case needsAccess
    /// AlbumGone means the widget's album was deleted.
    case albumGone
    /// AlbumsUnseen means Photos shows no albums, because only some photos are shared.
    case albumsUnseen
    /// SetGone means the widget's set was deleted.
    case setGone
    /// NoneShared means none of the set's photos are shared with Matboard.
    case noneShared
    /// NoneSharedMatch means none of the shared photos match the widget's settings.
    case noneSharedMatch
    /// NoneThisDay means no earlier year has a photo from around this day.
    case noneThisDay
    /// NoneMatch means no photos match the widget's settings.
    case noneMatch

    /// Facts are what decides the status of a widget whose settings are complete.
    struct Facts {
        /// Access is the current photo access.
        var access: PHAuthorizationStatus
        /// Kind is the type of the widget's source.
        var kind: SourceKind
        /// Copies is true when the widget's set has kept copies to show.
        var copies = false
        /// Gone is true when the widget's album or set cannot be found.
        var gone = false
        /// Unshared is true when the widget's set has photos and Photos returns none of them.
        var unshared = false
        /// Photos counts the prepared photos, or is nil when the widget was never prepared.
        var photos: Int?
    }

    /// Init picks the first status that is true of facts.
    init(_ facts: Facts) {
        let limited = facts.access == .limited
        if !PhotoAccess.allowsReading(facts.access), !facts.copies {
            self = .needsAccess
        } else if facts.gone {
            self = facts.kind == .handPicked ? .setGone : limited ? .albumsUnseen : .albumGone
        } else if limited, facts.unshared, !facts.copies {
            self = .noneShared
        } else if let photos = facts.photos {
            if photos > 0 {
                self = .ready
            } else if limited, facts.kind != .handPicked {
                self = .noneSharedMatch
            } else {
                self = facts.kind == .onThisDay ? .noneThisDay : .noneMatch
            }
        } else {
            self = .waiting
        }
    }

    /// Text is the row's sentence.
    var text: String {
        switch self {
        case .ready: return "Ready"
        case .waiting: return "Not ready yet"
        case .incomplete(let text): return text
        case .needsAccess: return "Needs photo access"
        case .albumGone:
            return "This album is gone. Touch and hold the widget, tap Edit Widget, and choose another."
        case .albumsUnseen:
            return "Matboard can't see albums while only some photos are shared. Share all photos, or choose another"
                + " source."
        case .setGone:
            return "This set was deleted. Touch and hold the widget, tap Edit Widget, and choose another."
        case .noneShared: return "None of this set's photos are shared with Matboard."
        case .noneSharedMatch: return "None of the photos you shared match this widget's settings."
        case .noneThisDay: return "No photos from around this day in earlier years."
        case .noneMatch: return "No photos match this widget's settings."
        }
    }

    /// Hint is the second line, which says what to do.
    var hint: String? {
        switch self {
        case .noneSharedMatch: return "Share more photos, or touch and hold the widget and tap Edit Widget."
        case .noneMatch: return "Touch and hold the widget and tap Edit Widget to change them."
        default: return nil
        }
    }

    /// Share is the title of the button that shares more photos, when that helps.
    var share: String? { self == .noneShared ? "Share them with Matboard" : nil }

    /// Fills reports whether preparing photos can change the status, so its progress may show instead.
    var fills: Bool {
        switch self {
        case .ready, .waiting, .noneSharedMatch, .noneThisDay, .noneMatch: return true
        default: return false
        }
    }
}
