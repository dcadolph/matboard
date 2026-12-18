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
}

/// PhotoProvider builds timelines from pools the app already prepared. It never touches the
/// photo library, so it stays well inside the extension's memory limit.
struct PhotoProvider: AppIntentTimelineProvider {
    /// NeedsAccess is the message shown before the app can read photos.
    static let needsAccess = "Tap to choose photos"
    /// NeedsPrepare is the message shown before the app has prepared this widget's photos.
    static let needsPrepare = "Open Matboard to get these photos ready"

    /// Placeholder returns the entry shown while the widget loads.
    func placeholder(in context: Context) -> PhotoEntry {
        PhotoEntry(date: Date(), photo: nil, message: "Matboard")
    }

    /// Snapshot returns the entry for the widget gallery and transitions.
    func snapshot(for configuration: PhotoWidgetIntent, in context: Context) async -> PhotoEntry {
        entries(for: configuration, family: Family(context.family), now: Date()).entries.first
            ?? placeholder(in: context)
    }

    /// Timeline returns up to a day of entries.
    func timeline(for configuration: PhotoWidgetIntent, in context: Context) async -> Timeline<PhotoEntry> {
        let result = entries(for: configuration, family: Family(context.family), now: Date())
        return Timeline(entries: result.entries, policy: result.policy)
    }

    /// Entries builds the entries and reload policy for one widget.
    func entries(
        for configuration: PhotoWidgetIntent, family: Family, now: Date
    ) -> (entries: [PhotoEntry], policy: TimelineReloadPolicy) {
        let store = Store.shared
        let calendar = Calendar.current
        func message(_ text: String) -> ([PhotoEntry], TimelineReloadPolicy) {
            ([PhotoEntry(date: now, photo: nil, message: text)], .never)
        }
        guard let access = try? store.access(), access.granted else { return message(Self.needsAccess) }
        let spec: PoolSpec
        switch configuration.resolve(family: family, store: store, calendar: calendar) {
        case .incomplete(let text): return message(text)
        case .ready(let ready): spec = ready
        }
        let key = spec.key
        guard let manifest = try? store.manifest(key), !manifest.items.isEmpty else {
            return message(Self.needsPrepare)
        }
        let offset = ((try? store.state(key))?.offset ?? 0) + (configuration.start ?? 0)
        let directory = store.poolDirectory(key)
        func items(on date: Date) -> [PoolItem] {
            guard spec.source.kind == .onThisDay else { return manifest.items }
            let day = OnThisDay.dayKey(date, calendar: calendar)
            let today = manifest.items.filter { $0.dayKey == day }
            return today.isEmpty ? manifest.items : today
        }
        let scheduled = Schedule.timeline(
            now: now,
            rotation: spec.rotation,
            count: { items(on: $0).count },
            offset: offset,
            startSlot: manifest.startSlot,
            reshuffle: spec.order == .shuffle,
            calendar: calendar
        )
        let entries = scheduled.map { slot -> PhotoEntry in
            let item = items(on: slot.date)[slot.index]
            let caption = CaptionText.text(
                mode: spec.look.caption, date: item.date, place: item.place,
                locale: .current, timeZone: calendar.timeZone
            )
            let content = PhotoContent(
                imagePath: directory.appendingPathComponent(item.file).path,
                caption: caption,
                assetID: item.assetID,
                poolKey: key,
                showNext: configuration.showNext && family != .small,
                fit: spec.look.fill == .fit && spec.look.mat == .bare
            )
            return PhotoEntry(date: slot.date, photo: content, message: "")
        }
        let policy: TimelineReloadPolicy = spec.rotation == .manual ? .never : .atEnd
        return (entries, policy)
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
            MessageFace(text: entry.photo == nil ? entry.message : PhotoProvider.needsPrepare)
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
        .widgetURL(Links.photo(poolKey: photo.poolKey, assetID: photo.assetID))
    }
}

/// MessageFace explains why there is no photo yet.
struct MessageFace: View {
    /// Text is the explanation.
    var text: String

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
        .widgetURL(Links.setup)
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
