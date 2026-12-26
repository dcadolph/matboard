import SwiftUI
import UIKit
import WidgetKit

/// PhotoContent is what a widget needs to draw one prepared photo.
struct PhotoContent: Equatable {
    /// ImagePath is the prepared image file.
    var imagePath: String
    /// Caption is the text drawn over the photo, if any.
    var caption: String?
    /// AssetID is the photo's local identifier, used by the tap link.
    var assetID: String
    /// Start is the widget's hidden start, which moves it along its pool.
    var start: Int
    /// PoolKey names the pool the photo came from.
    var poolKey: String
    /// ShowNext draws the Next button.
    var showNext: Bool
    /// Fit draws the photo whole instead of filling the widget.
    var fit: Bool
}

/// PhotoEntry is one timeline entry.
struct PhotoEntry: TimelineEntry {
    /// Date is when the entry appears.
    var date: Date
    /// Photo is the photo to draw, or nil to draw Message.
    var photo: PhotoContent?
    /// Message explains why there is no photo.
    var message: String
    /// Link is where tapping the message goes.
    var link: URL?
}

/// PhotoProvider builds timelines from prepared pools. Each build first drops photos deleted
/// from the library or hidden. When a widget's pool is empty it
/// prepares a few small photos itself, then borrows a photo from another pool with the same
/// source, and only then asks to be tapped.
struct PhotoProvider: AppIntentTimelineProvider {
    /// NeedsAccess is the message shown before the app can read photos.
    static let needsAccess = "Tap to choose photos"
    /// NoMatch is the message shown when no photo the widget may show matches its settings.
    static let noMatch = "No photos match this widget's settings"
    /// NoneThisDay is the message for On This Day when no day of the window has photos.
    static let noneThisDay = "No photos from around this day in earlier years."
    /// NeedsPrepare is the message shown when nothing else worked.
    static let needsPrepare = "Tap to get photos ready"
    /// Retry is how soon a widget showing a borrowed photo or the message tries again.
    static let retry: TimeInterval = 15 * 60

    /// Placeholder returns the entry shown while the widget loads.
    func placeholder(in context: Context) -> PhotoEntry {
        PhotoEntry(date: Date(), photo: nil, message: "Matboard", link: Links.setup)
    }

    /// Snapshot returns the entry for the widget gallery and transitions. The gallery never
    /// prepares photos.
    func snapshot(for configuration: PhotoWidgetIntent, in context: Context) async -> PhotoEntry {
        await entries(
            for: configuration, family: Family(context.family), now: Date(), mayPrepare: !context.isPreview
        ).entries.first ?? placeholder(in: context)
    }

    /// Timeline returns up to a day of entries.
    func timeline(for configuration: PhotoWidgetIntent, in context: Context) async -> Timeline<PhotoEntry> {
        let result = await entries(
            for: configuration, family: Family(context.family), now: Date(), mayPrepare: !context.isPreview
        )
        return Timeline(entries: result.entries, policy: result.policy)
    }

    /// Entries builds the entries and reload policy for one widget.
    func entries(
        for configuration: PhotoWidgetIntent, family: Family, now: Date, mayPrepare: Bool
    ) async -> (entries: [PhotoEntry], policy: TimelineReloadPolicy) {
        let store = Store.shared
        let calendar = Calendar.current
        var build = Build(date: now, family: family, photos: 0, purged: 0, quick: nil, shown: "message")
        defer {
            if mayPrepare {
                store.appendDiagnostic(build, log: "timeline")
            }
        }
        func message(_ text: String, link: URL = Links.setup, retry: Bool = false) -> ([PhotoEntry], TimelineReloadPolicy) {
            ([PhotoEntry(date: now, photo: nil, message: text, link: link)],
             retry ? .after(now.addingTimeInterval(Self.retry)) : .never)
        }
        let granted = (try? store.access())?.granted ?? false
        let spec: PoolSpec
        switch configuration.resolve(family: family, store: store, calendar: calendar) {
        case .incomplete(let text): return message(granted ? text : Self.needsAccess)
        case .ready(let ready): spec = ready
        }
        let copies = (try? Library.copies(spec, store: store)) ?? [:]
        guard granted || !copies.isEmpty else { return message(Self.needsAccess) }
        let key = spec.key
        var manifest = try? store.manifest(key)
        if mayPrepare, manifest?.items.isEmpty == false {
            build.purged = Library.purgeGone(key, store: store, now: now, calendar: calendar)
            if build.purged > 0 {
                manifest = try? store.manifest(key)
            }
        }
        build.photos = manifest?.items.count ?? 0
        var outcome = QuickFill.Outcome.notReady
        /// Empty reports whether a pool has nothing to show now. One with only passed days has nothing.
        func empty(_ pool: PoolManifest?) -> Bool {
            pool.map { CurrentPhoto.positions($0, on: now, calendar: calendar).isEmpty } ?? true
        }
        if empty(manifest), mayPrepare {
            let metrics = store.deviceMetrics() ?? DeviceMetrics(width: 393, height: 852, scale: 3, isPad: false)
            outcome = await QuickFill.fill(
                spec, family: family, target: metrics.pixelSize(for: family), store: store, now: now, calendar: calendar
            )
            build.quick = "\(outcome)"
            if outcome == .filled {
                manifest = try? store.manifest(key)
            }
        }
        let start = configuration.start ?? 0
        if mayPrepare, let pool = manifest, !empty(pool), pool.seats?[start] == nil {
            manifest = (try? store.change(key, seating: [start], now: now, calendar: calendar) { _ in }) ?? pool
        }
        guard let manifest, !empty(manifest) else {
            let readable = PhotoAccess.readable
            if outcome == .nothingMatches, readable {
                return message(spec.source.kind == .onThisDay ? Self.noneThisDay : Self.noMatch, retry: true)
            }
            if let borrowed = borrow(spec, configuration: configuration, family: family, store: store, now: now) {
                build.shown = "borrowed"
                return ([borrowed], .after(now.addingTimeInterval(Self.retry)))
            }
            guard readable else { return message(Self.needsAccess) }
            return message(Self.needsPrepare, link: Links.prepare(poolKey: key), retry: true)
        }
        let offset = (try? store.state(key))?.offset ?? 0
        let directory = store.poolDirectory(key)
        let dates = Schedule.dates(
            from: now, rotation: spec.rotation, midnights: spec.source.kind == .onThisDay, calendar: calendar
        )
        let entries = dates.compactMap { date -> PhotoEntry? in
            guard let item = CurrentPhoto.item(manifest, start: start, offset: offset, now: date, calendar: calendar)
            else { return nil }
            let content = PhotoContent(
                imagePath: directory.appendingPathComponent(item.file).path,
                caption: caption(spec.look.caption, item: item, calendar: calendar),
                assetID: item.assetID,
                start: start,
                poolKey: key,
                showNext: configuration.showNext && family != .small,
                fit: spec.look.fill == .fit && spec.look.mat == .bare
            )
            return PhotoEntry(date: date, photo: content, message: "", link: nil)
        }
        build.shown = "pool"
        let policy: TimelineReloadPolicy = dates.count > 1 ? .atEnd : .never
        return (entries, policy)
    }

    /// Build is one timeline build, written to the timeline log for measurement.
    struct Build: Codable {
        /// Date is when the build ran.
        var date: Date
        /// Family is the widget size.
        var family: Family
        /// Photos counts the pool's photos after gone ones were dropped.
        var photos: Int
        /// Purged counts photos dropped for being deleted or hidden.
        var purged: Int
        /// Quick is how the widget's own fill ended, when it ran.
        var quick: String?
        /// Shown says what the widget shows: pool, borrowed, or message.
        var shown: String
    }

    /// Borrow returns a photo from another prepared pool with the same source, preferring one of
    /// the same shape and look. A photo drawn with another look is shown whole.
    private func borrow(
        _ spec: PoolSpec, configuration: PhotoWidgetIntent, family: Family, store: Store, now: Date
    ) -> PhotoEntry? {
        for (key, manifest) in store.manifests() where manifest.spec.source == spec.source {
            _ = Library.purgeGone(key, store: store)
        }
        let candidates = store.manifests().values.filter {
            $0.key != spec.key && $0.spec.source == spec.source && !$0.items.isEmpty
        }
        let best = candidates.max { left, right in
            func score(_ manifest: PoolManifest) -> Int {
                (manifest.spec.look == spec.look ? 2 : 0) + (manifest.spec.shape == spec.shape ? 1 : 0)
            }
            return score(left) < score(right)
        }
        guard let best else { return nil }
        let calendar = Calendar.current
        let start = configuration.start ?? 0
        let offset = (try? store.state(best.key))?.offset ?? 0
        guard let item = CurrentPhoto.item(best, start: start, offset: offset, now: now, calendar: calendar)
        else { return nil }
        let content = PhotoContent(
            imagePath: store.poolDirectory(best.key).appendingPathComponent(item.file).path,
            caption: caption(spec.look.caption, item: item, calendar: calendar),
            assetID: item.assetID,
            start: start,
            poolKey: best.key,
            showNext: false,
            fit: best.spec.look != spec.look || (spec.look.fill == .fit && spec.look.mat == .bare)
        )
        return PhotoEntry(date: now, photo: content, message: "", link: nil)
    }

    /// Caption returns the words drawn over a photo.
    private func caption(_ mode: CaptionMode, item: PoolItem, calendar: Calendar) -> String? {
        CaptionText.text(mode: mode, date: item.date, place: item.place, locale: .current, timeZone: calendar.timeZone)
    }
}

/// PhotoWidgetView draws one entry.
struct PhotoWidgetView: View {
    /// Entry is the entry to draw.
    var entry: PhotoEntry

    var body: some View {
        if let photo = entry.photo, let image = UIImage(contentsOfFile: photo.imagePath) {
            PhotoFace(photo: photo, image: image)
        } else {
            MessageFace(
                text: entry.photo == nil ? entry.message : PhotoProvider.needsPrepare, link: entry.link ?? Links.setup
            )
        }
    }
}

/// PhotoFace draws a prepared photo with its caption and Next button.
struct PhotoFace: View {
    /// Photo describes the photo.
    var photo: PhotoContent
    /// Image is the decoded prepared image.
    var image: UIImage

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image(uiImage: image)
                .resizable()
                .fullColorWhenTinted()
                .aspectRatio(contentMode: photo.fit ? .fit : .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if let caption = photo.caption {
                Text(caption)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .padding(.top, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                    )
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if photo.showNext {
                Button(intent: NextPhotoIntent(poolKey: photo.poolKey)) {
                    Image(systemName: "forward.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
        .widgetURL(Links.photo(poolKey: photo.poolKey, assetID: photo.assetID, start: photo.start))
    }
}

/// MessageFace explains why there is no photo yet.
struct MessageFace: View {
    /// Text is the explanation.
    var text: String
    /// Link is where tapping goes.
    var link: URL

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.title2)
            Text(text)
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(link)
    }
}

extension Image {
    /// FullColorWhenTinted keeps photos in full color on tinted Home Screens.
    @ViewBuilder
    func fullColorWhenTinted() -> some View {
        if #available(iOS 18.0, *) {
            self.widgetAccentedRenderingMode(.fullColor)
        } else {
            self
        }
    }
}

/// PhotoWidget is the Matboard photo widget.
struct PhotoWidget: Widget {
    /// Kind identifies the widget to WidgetKit and the app.
    static let kind = WidgetKinds.photo

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: PhotoWidgetIntent.self, provider: PhotoProvider()) { entry in
            PhotoWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
        }
        .configurationDisplayName("Photos")
        .description("Your photos, framed your way.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

/// MatboardWidgets bundles the extension's widgets.
@main
struct MatboardWidgets: WidgetBundle {
    var body: some Widget {
        PhotoWidget()
    }
}
