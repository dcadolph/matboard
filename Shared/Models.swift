import CoreGraphics
import CryptoKit
import Foundation

/// SourceKind names where a widget draws its photos from.
enum SourceKind: String, Codable, CaseIterable, Sendable {
    case library
    case onThisDay
    case album
    case handPicked
}

/// Source identifies the one photo source a widget uses.
struct Source: Codable, Hashable, Sendable {
    /// Kind is the type of source.
    var kind: SourceKind
    /// CollectionID is the album local identifier or the hand-picked set ID, and empty otherwise.
    var collectionID: String
}

/// Orientation limits a source to photos of one shape.
enum Orientation: String, Codable, CaseIterable, Sendable {
    case all
    case landscape
    case portrait
}

/// SourceFilter narrows which photos a source yields.
struct SourceFilter: Codable, Hashable, Sendable {
    /// IncludeLivePhotos keeps Live Photos, shown as stills.
    var includeLivePhotos: Bool
    /// SkipScreenshots leaves screenshots out.
    var skipScreenshots: Bool
    /// Orientation keeps only photos of one shape.
    var orientation: Orientation
}

/// PhotoOrder is the order a widget walks through its photos.
enum PhotoOrder: String, Codable, CaseIterable, Sendable {
    case shuffle
    case newestFirst
    case oldestFirst
}

/// FillMode decides whether a photo fills the widget or fits inside it.
enum FillMode: String, Codable, CaseIterable, Sendable {
    case fill
    case fit
}

/// Mat is the border drawn around a photo.
enum Mat: String, Codable, CaseIterable, Sendable {
    case bare
    case white
    case black
    case blurred

    /// HasBorder reports whether the mat leaves a margin around the photo.
    var hasBorder: Bool { self != .bare }
}

/// PhotoFilter is the color treatment applied while preparing a photo.
enum PhotoFilter: String, Codable, CaseIterable, Sendable {
    case original
    case mono
    case warm
    case cool
    case fade
}

/// CaptionMode decides which caption a widget draws over a photo.
enum CaptionMode: String, Codable, CaseIterable, Sendable {
    case off
    case date
    case place
    case both

    /// ShowsDate reports whether the caption includes the date taken.
    var showsDate: Bool { self == .date || self == .both }
    /// ShowsPlace reports whether the caption includes the place taken.
    var showsPlace: Bool { self == .place || self == .both }
}

/// Look holds how a photo is drawn.
struct Look: Codable, Hashable, Sendable {
    /// Fill decides whether the photo fills or fits.
    var fill: FillMode
    /// Mat is the border around the photo.
    var mat: Mat
    /// Filter is the color treatment.
    var filter: PhotoFilter
    /// Caption is the text drawn over the photo.
    var caption: CaptionMode

    /// Crops reports whether the photo is cut to the widget's shape, so its focus point matters.
    var crops: Bool { fill == .fill && mat != .blurred }

    /// Standard is the look a new widget or preset starts with.
    static let standard = Look(fill: .fill, mat: .bare, filter: .original, caption: .off)
}

/// Rotation is how often a widget moves to its next photo.
enum Rotation: Codable, Hashable, Sendable {
    case interval(minutes: Int)
    case daily(hour: Int, minute: Int)
    case manual
}

/// Family is a widget size.
enum Family: String, Codable, CaseIterable, Sendable {
    case small
    case medium
    case large
    case extraLarge

    /// Shape is the pool shape widgets of this size share.
    var shape: Shape {
        switch self {
        case .small, .large: return .square
        case .medium, .extraLarge: return .wide
        }
    }
}

/// Shape groups widget sizes whose photos can be drawn from one pool.
enum Shape: String, Codable, CaseIterable, Sendable {
    case square
    case wide
}

/// PoolSpec is everything that decides which photos a pool holds and how they are prepared.
struct PoolSpec: Codable, Hashable, Sendable {
    /// Source is where the photos come from.
    var source: Source
    /// Filter narrows the source.
    var filter: SourceFilter
    /// Order is the order photos are shown in.
    var order: PhotoOrder
    /// Rotation is how often the photo changes.
    var rotation: Rotation
    /// Look is how each photo is drawn.
    var look: Look
    /// Shape is the shape of the widgets the pool serves.
    var shape: Shape

    /// RenderVersion changes whenever preparing draws photos differently. Photos drawn by an
    /// older version keep showing and are drawn again in place, so a pool never empties.
    static let renderVersion = 2

    /// Key names the pool on disk. Widgets with the same spec share one pool, whatever their
    /// size within a shape. The caption only matters to preparation through whether places are
    /// needed, so date-only and no caption share a key.
    var key: String {
        var copy = self
        copy.look.caption = look.caption.showsPlace ? .place : .off
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Encoding plain value types cannot fail, so an empty fallback is never used.
        let data = (try? encoder.encode(copy)) ?? Data()
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// FocusPoint is a point in a photo, in unit coordinates with the origin at the top left.
struct FocusPoint: Codable, Hashable, Sendable {
    /// X runs from 0 at the left edge to 1 at the right edge.
    var x: Double
    /// Y runs from 0 at the top edge to 1 at the bottom edge.
    var y: Double
}

/// SetItem is one photo in a hand-picked set.
struct SetItem: Codable, Hashable, Sendable {
    /// AssetID is the photo's local identifier in the photo library.
    var assetID: String
    /// Focus is the point the crop keeps in view, when the owner set one.
    var focus: FocusPoint?
    /// CloudID names the photo on every device, where AssetID is good on this one only. It is nil until
    /// Photos has given one.
    var cloudID: String? = nil
}

/// PhotoSet is a named, hand-picked group of photos.
struct PhotoSet: Codable, Hashable, Identifiable, Sendable {
    /// ID identifies the set.
    var id: UUID
    /// Name is the label shown in the app and the widget editor.
    var name: String
    /// Items are the photos in the set.
    var items: [SetItem]
    /// Keep is true when Matboard holds its own copy of each photo. It is nil for sets saved
    /// before the choice existed.
    var keep: Bool? = nil

    /// IsKept reports whether the set is Kept. Any other set is Live.
    var isKept: Bool { keep ?? false }

    /// KeptIDs returns the photos the Kept sets among sets need copies of.
    static func keptIDs(_ sets: [PhotoSet]) -> Set<String> {
        Set(sets.filter(\.isKept).flatMap { $0.items.map(\.assetID) })
    }

    /// CloudIDs returns the cloud identifiers saved in sets, by photo.
    static func cloudIDs(_ sets: [PhotoSet]) -> [String: String] {
        let known = sets.flatMap(\.items).compactMap { item in item.cloudID.map { (item.assetID, $0) } }
        return Dictionary(known) { first, _ in first }
    }

    /// Identify gives each photo that has no cloud identifier the one in ids. It never replaces one.
    mutating func identify(_ ids: [String: String]) {
        for index in items.indices where items[index].cloudID == nil {
            items[index].cloudID = ids[items[index].assetID]
        }
    }

    /// Differs reports whether the owner changed anything since saved. Cloud identifiers do not count,
    /// since Matboard adds them by itself.
    func differs(from saved: PhotoSet) -> Bool {
        func picked(_ set: PhotoSet) -> [SetItem] { set.items.map { SetItem(assetID: $0.assetID, focus: $0.focus) } }
        return name != saved.name || isKept != saved.isKept || picked(self) != picked(saved)
    }
}

/// Preset is a named look that any widget can use.
struct Preset: Codable, Hashable, Identifiable, Sendable {
    /// ID identifies the preset.
    var id: UUID
    /// Name is the label shown in the app and the widget editor.
    var name: String
    /// Look is the look the preset applies.
    var look: Look
}

/// AlbumRef is an album the widget editor can offer.
struct AlbumRef: Codable, Hashable, Identifiable, Sendable {
    /// ID is the album's local identifier.
    var id: String
    /// Title is the album's name.
    var title: String
    /// IsSmart marks albums the system keeps, such as Favorites.
    var isSmart: Bool
}

/// PoolItem is one prepared photo.
struct PoolItem: Codable, Hashable, Sendable {
    /// AssetID is the photo's local identifier.
    var assetID: String
    /// File is the prepared image's file name inside the pool directory.
    var file: String
    /// Date is when the photo was taken.
    var date: Date?
    /// Place is the place name the photo was taken at, when known.
    var place: String?
    /// DayKey is the month and day the item belongs to, for On This Day pools.
    var dayKey: String?
    /// Stamp records how the image was drawn, so out-of-date images are drawn again.
    var stamp: String
    /// Bytes is the image file's size.
    var bytes: Int
    /// Shown is the pool's tick when the photo last came up, as far as was written down. It is nil for a
    /// photo that had not come up by then.
    var shown: Int? = nil
    /// Fresh is true for a photo that was new when it joined a newest-first pool. It went in right after
    /// the photo on screen, so it is out of date order.
    var fresh: Bool? = nil
    /// Unnamed is true when looking up the photo's place failed, so it is to be looked up again.
    var unnamed: Bool? = nil
}

/// PoolManifest lists a pool's prepared photos.
struct PoolManifest: Codable, Equatable, Sendable {
    /// Key is the pool key.
    var key: String
    /// Spec is the spec the pool was prepared from.
    var spec: PoolSpec
    /// CreatedAt is when the pool was first prepared.
    var createdAt: Date
    /// StartSlot is the rotation slot, plus offset, that shows the first item.
    var startSlot: Int
    /// Items are the prepared photos in display order.
    var items: [PoolItem]
    /// Seats holds each widget's own place, by its hidden start: how far it is ahead of the pool's tick. A
    /// widget without one shows the photo at the tick itself.
    var seats: [Int: Int]? = nil
    /// Since is the tick when what had come up was last written into the photos. It is nil for none yet.
    var since: Int? = nil
}

/// WidgetState is what a widget changes on its own, such as Next taps.
struct WidgetState: Codable, Equatable, Sendable {
    /// Offset counts how many times the photo was moved on by hand.
    var offset: Int
}

/// History remembers what a pool has already used so refills do not repeat photos.
struct History: Codable, Equatable, Sendable {
    /// Shown holds the photos used since the last full pass of the source.
    var shown: Set<String>
    /// Newest is when the newest photo the pool ever had was taken. A photo taken later is new.
    var newest: Date? = nil

    /// Use marks a photo as used. When it begins a new pass, forget holds the photos to forget first. A
    /// date still ahead of now is a wrong clock, and does not count as the newest.
    mutating func use(_ photo: Chosen, forget: inout Set<String>, now: Date) {
        if photo.again {
            shown.subtract(forget)
            forget = []
        }
        shown.insert(photo.photo.id)
        if let date = photo.photo.date, date <= now { newest = max(newest ?? date, date) }
    }

    /// Empty is the history of a pool never prepared.
    static let empty = History(shown: [])
}

/// AccessState records photo access so the widget can explain itself without asking PhotoKit.
struct AccessState: Codable, Equatable, Sendable {
    /// Granted is true when the app can read at least some photos.
    var granted: Bool
    /// Limited is true when the owner shared only some photos.
    var limited: Bool
}

/// DeviceMetrics is the screen the app last ran on, so the widget and background work size
/// photos the same way the app does.
struct DeviceMetrics: Codable, Equatable, Sendable {
    /// Width is the screen width in points.
    var width: Double
    /// Height is the screen height in points.
    var height: Double
    /// Scale is the screen's pixels per point.
    var scale: Double
    /// IsPad selects iPad widget sizes.
    var isPad: Bool

    /// PixelSize returns the size to prepare photos at for family.
    func pixelSize(for family: Family) -> CGSize {
        WidgetMetrics.pixelSize(
            for: family, screen: CGSize(width: width, height: height), scale: scale, isPad: isPad
        )
    }
}
