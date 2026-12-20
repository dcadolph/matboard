import AppIntents
import Foundation
import WidgetKit

extension SourceKind: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Source"
    static var caseDisplayRepresentations: [SourceKind: DisplayRepresentation] = [
        .library: "Whole library",
        .onThisDay: "On This Day",
        .album: "Album",
        .handPicked: "Hand-picked set",
    ]
}

extension Orientation: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Orientation"
    static var caseDisplayRepresentations: [Orientation: DisplayRepresentation] = [
        .all: "Any",
        .landscape: "Landscape",
        .portrait: "Portrait",
    ]
}

extension PhotoOrder: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Order"
    static var caseDisplayRepresentations: [PhotoOrder: DisplayRepresentation] = [
        .shuffle: "Shuffle",
        .newestFirst: "Newest first",
        .oldestFirst: "Oldest first",
    ]
}

extension FillMode: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Framing"
    static var caseDisplayRepresentations: [FillMode: DisplayRepresentation] = [
        .fill: "Fill",
        .fit: "Fit",
    ]
}

extension Mat: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Mat"
    static var caseDisplayRepresentations: [Mat: DisplayRepresentation] = [
        .bare: "None",
        .white: "White",
        .black: "Black",
        .blurred: "Blurred",
    ]
}

extension PhotoFilter: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Filter"
    static var caseDisplayRepresentations: [PhotoFilter: DisplayRepresentation] = [
        .original: "None",
        .mono: "Mono",
        .warm: "Warm",
        .cool: "Cool",
        .fade: "Fade",
    ]
}

extension CaptionMode: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Caption"
    static var caseDisplayRepresentations: [CaptionMode: DisplayRepresentation] = [
        .off: "Off",
        .date: "Date",
        .place: "Place",
        .both: "Date and place",
    ]
}

/// RotationChoice is the rotation offered in the widget editor.
enum RotationChoice: String, AppEnum {
    case quarterHour
    case halfHour
    case hourly
    case threeHours
    case sixHours
    case daily
    case manual

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Change photo"
    static var caseDisplayRepresentations: [RotationChoice: DisplayRepresentation] = [
        .quarterHour: "Every 15 minutes",
        .halfHour: "Every 30 minutes",
        .hourly: "Every hour",
        .threeHours: "Every 3 hours",
        .sixHours: "Every 6 hours",
        .daily: "Daily",
        .manual: "Only when I tap Next",
    ]

    /// DefaultDailyHour is the hour a daily widget changes when no time was chosen.
    static let defaultDailyHour = 7

    /// Rotation turns the choice into a schedule rotation.
    func rotation(dailyTime: Date?, calendar: Calendar) -> Rotation {
        switch self {
        case .quarterHour: return .interval(minutes: 15)
        case .halfHour: return .interval(minutes: 30)
        case .hourly: return .interval(minutes: 60)
        case .threeHours: return .interval(minutes: 180)
        case .sixHours: return .interval(minutes: 360)
        case .manual: return .manual
        case .daily:
            guard let dailyTime else { return .daily(hour: Self.defaultDailyHour, minute: 0) }
            let parts = calendar.dateComponents([.hour, .minute], from: dailyTime)
            return .daily(hour: parts.hour ?? Self.defaultDailyHour, minute: parts.minute ?? 0)
        }
    }
}

/// PlaceholderID marks the one choice offered when the app has not saved a list yet, so the
/// widget editor shows what to do instead of an empty list that closes on its own.
let placeholderID = "none"

/// AlbumEntity is an album offered in the widget editor, read from the list the app saved.
struct AlbumEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Album"
    static var defaultQuery = AlbumQuery()
    /// Placeholder is the choice offered before the app has listed any albums.
    static let placeholder = AlbumEntity(id: placeholderID, title: "Open Matboard to list your albums")

    /// ID is the album's local identifier.
    var id: String
    /// Title is the album's name.
    var title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

/// AlbumQuery lists albums from the app's saved list.
struct AlbumQuery: EntityQuery {
    /// Entities returns the albums with the given identifiers.
    func entities(for identifiers: [String]) async throws -> [AlbumEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    /// SuggestedEntities returns every album, system albums first.
    func suggestedEntities() async throws -> [AlbumEntity] {
        Self.choices(try Store.shared.albums())
    }

    /// Choices turns the saved albums into editor choices, or the placeholder when there are none.
    static func choices(_ albums: [AlbumRef]) -> [AlbumEntity] {
        guard !albums.isEmpty else { return [AlbumEntity.placeholder] }
        return albums.map { AlbumEntity(id: $0.id, title: $0.title) }
    }
}

/// PhotoSetEntity is a hand-picked set offered in the widget editor.
struct PhotoSetEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Photo set"
    static var defaultQuery = PhotoSetQuery()
    /// Placeholder is the choice offered before any set exists.
    static let placeholder = PhotoSetEntity(id: placeholderID, name: "Open Matboard to make a set")

    /// ID is the set's identifier as a string.
    var id: String
    /// Name is the set's name.
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

/// PhotoSetQuery lists the hand-picked sets.
struct PhotoSetQuery: EntityQuery {
    /// Entities returns the sets with the given identifiers.
    func entities(for identifiers: [String]) async throws -> [PhotoSetEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    /// SuggestedEntities returns every set.
    func suggestedEntities() async throws -> [PhotoSetEntity] {
        Self.choices(try Store.shared.sets())
    }

    /// Choices turns the saved sets into editor choices, or the placeholder when there are none.
    static func choices(_ sets: [PhotoSet]) -> [PhotoSetEntity] {
        guard !sets.isEmpty else { return [PhotoSetEntity.placeholder] }
        return sets.map { PhotoSetEntity(id: $0.id.uuidString, name: $0.name) }
    }
}

/// PresetEntity is a named look offered in the widget editor.
struct PresetEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Preset"
    static var defaultQuery = PresetQuery()
    /// Placeholder is the choice offered before any look is saved. Choosing it keeps the widget's own look.
    static let placeholder = PresetEntity(id: placeholderID, name: "Open Matboard to save a look")

    /// ID is the preset's identifier as a string.
    var id: String
    /// Name is the preset's name.
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

/// PresetQuery lists the named looks.
struct PresetQuery: EntityQuery {
    /// Entities returns the presets with the given identifiers.
    func entities(for identifiers: [String]) async throws -> [PresetEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    /// SuggestedEntities returns every preset.
    func suggestedEntities() async throws -> [PresetEntity] {
        Self.choices(try Store.shared.presets())
    }

    /// Choices turns the saved looks into editor choices, or the placeholder when there are none.
    static func choices(_ presets: [Preset]) -> [PresetEntity] {
        guard !presets.isEmpty else { return [PresetEntity.placeholder] }
        return presets.map { PresetEntity(id: $0.id.uuidString, name: $0.name) }
    }
}

/// StartOptions fills a new widget's hidden start value with a random number.
struct StartOptions: DynamicOptionsProvider {
    /// Range bounds the random start.
    static let range = 0..<10_000

    /// Results returns a single option, since the value is never picked by hand.
    func results() async throws -> [Int] { [0] }

    /// DefaultResult returns the random start a new widget gets.
    func defaultResult() async -> Int? { Int.random(in: Self.range) }
}

/// Resolution is what a widget's configuration amounts to.
enum Resolution: Equatable {
    /// Ready carries a complete spec.
    case ready(PoolSpec)
    /// Incomplete carries what the owner still has to choose.
    case incomplete(String)
}

/// PhotoWidgetIntent holds one widget's own settings, edited from the Home Screen.
struct PhotoWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Photos"
    static var description = IntentDescription("Choose the photos and how they look.")

    @Parameter(
        title: "Source",
        description: "With limited photo access, Whole library shows only the photos you allowed.",
        default: .library
    )
    var source: SourceKind

    @Parameter(title: "Album")
    var album: AlbumEntity?

    @Parameter(title: "Set")
    var photoSet: PhotoSetEntity?

    @Parameter(title: "Change photo", default: .hourly)
    var rotation: RotationChoice

    @Parameter(title: "Daily at", kind: .time)
    var dailyTime: Date?

    @Parameter(title: "Order", default: .shuffle)
    var order: PhotoOrder

    @Parameter(title: "Live Photos as stills", default: true)
    var includeLivePhotos: Bool

    @Parameter(title: "Skip screenshots", default: true)
    var skipScreenshots: Bool

    @Parameter(title: "Orientation", default: .all)
    var orientation: Orientation

    @Parameter(title: "Preset")
    var preset: PresetEntity?

    @Parameter(title: "Framing", default: .fill)
    var fill: FillMode

    @Parameter(title: "Mat", default: .bare)
    var mat: Mat

    @Parameter(title: "Filter", default: .original)
    var filter: PhotoFilter

    @Parameter(title: "Caption", default: .off)
    var caption: CaptionMode

    @Parameter(title: "Next button", default: false)
    var showNext: Bool

    /// Start is a random place in the pool, filled in when the widget is added and never shown,
    /// so two widgets with the same settings show different photos.
    @Parameter(title: "Start", optionsProvider: StartOptions())
    var start: Int?

    static var parameterSummary: some ParameterSummary {
        When(\.$source, .equalTo, .album) {
            Summary("Show \(\.$source): \(\.$album)") {
                \.$rotation
                \.$dailyTime
                \.$order
                \.$includeLivePhotos
                \.$skipScreenshots
                \.$orientation
                \.$preset
                \.$fill
                \.$mat
                \.$filter
                \.$caption
                \.$showNext
            }
        } otherwise: {
            When(\.$source, .equalTo, .handPicked) {
                Summary("Show \(\.$source): \(\.$photoSet)") {
                    \.$rotation
                    \.$dailyTime
                    \.$order
                    \.$includeLivePhotos
                    \.$skipScreenshots
                    \.$orientation
                    \.$preset
                    \.$fill
                    \.$mat
                    \.$filter
                    \.$caption
                    \.$showNext
                }
            } otherwise: {
                Summary("Show \(\.$source)") {
                    \.$rotation
                    \.$dailyTime
                    \.$order
                    \.$includeLivePhotos
                    \.$skipScreenshots
                    \.$orientation
                    \.$preset
                    \.$fill
                    \.$mat
                    \.$filter
                    \.$caption
                    \.$showNext
                }
            }
        }
    }

    init() {}

    /// Resolve turns the settings into a pool spec for family, or says what is missing.
    func resolve(family: Family, store: Store, calendar: Calendar) -> Resolution {
        let collection: String
        switch source {
        case .album:
            guard let album else { return .incomplete("Edit the widget to choose an album.") }
            guard album.id != placeholderID else {
                return .incomplete("Open Matboard, then edit the widget to choose an album.")
            }
            collection = album.id
        case .handPicked:
            guard let photoSet else { return .incomplete("Edit the widget to choose a set.") }
            guard photoSet.id != placeholderID else {
                return .incomplete("Make a set in Matboard, then edit the widget to choose it.")
            }
            collection = photoSet.id
        case .library, .onThisDay:
            collection = ""
        }
        var look = Look(fill: fill, mat: mat, filter: filter, caption: caption)
        if let preset {
            let saved = (try? store.presets()) ?? []
            if let match = saved.first(where: { $0.id.uuidString == preset.id }) {
                look = match.look
            }
        }
        let spec = PoolSpec(
            source: Source(kind: source, collectionID: collection),
            filter: SourceFilter(
                includeLivePhotos: includeLivePhotos, skipScreenshots: skipScreenshots, orientation: orientation
            ),
            order: order,
            rotation: rotation.rotation(dailyTime: dailyTime, calendar: calendar),
            look: look,
            shape: family.shape
        )
        return .ready(spec)
    }
}

/// NextPhotoIntent moves a widget on to its next photo.
struct NextPhotoIntent: AppIntent {
    static var title: LocalizedStringResource = "Next photo"
    static var isDiscoverable = false

    @Parameter(title: "Pool")
    var poolKey: String

    init() {}

    /// Init makes an intent for the widgets showing the given pool.
    init(poolKey: String) {
        self.poolKey = poolKey
    }

    /// Perform advances the pool's offset. WidgetKit reloads the widget afterward.
    func perform() async throws -> some IntentResult {
        try Store.shared.advance(poolKey)
        return .result()
    }
}

extension Family {
    /// Init maps a WidgetKit family, treating anything unexpected as small.
    init(_ family: WidgetFamily) {
        switch family {
        case .systemMedium: self = .medium
        case .systemLarge: self = .large
        case .systemExtraLarge: self = .extraLarge
        default: self = .small
        }
    }
}
