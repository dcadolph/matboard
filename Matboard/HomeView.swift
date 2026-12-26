import Photos
import PhotosUI
import SwiftUI
import UIKit

/// HomeView is the app's main screen: a tab each for widgets, sets, and presets.
struct HomeView: View {
    /// Cards asks the root to show the first-run cards.
    var showCards: (CardsRequest) -> Void
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            WidgetsTab(showCards: showCards)
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2") }
            SetsTab()
                .tabItem { Label("Sets", systemImage: "photo.stack") }
            PresetsTab()
                .tabItem { Label("Presets", systemImage: "slider.horizontal.3") }
        }
        .problemAlert($model.problem)
        .background(DamageAlert())
        .onChange(of: model.quiet) { _, quiet in
            guard quiet else { return }
            Task {
                // SwiftUI drops an alert that is asked for while another one closes.
                try? await Task.sleep(for: .milliseconds(600))
                model.showNext()
            }
        }
        .sheet(item: $model.draft) { set in
            SetEditorView(set: set)
                .environmentObject(model)
        }
    }
}

/// DamageAlert asks whether to start over with a damaged list. It draws nothing itself.
struct DamageAlert: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let words = model.asking.map(model.damageWords)
        Color.clear.alert(
            words?.title ?? "",
            isPresented: Binding(get: { model.asking != nil }, set: { if !$0 { model.asking = nil } }),
            presenting: model.asking
        ) { kind in
            Button("Start over", role: .destructive) { model.startOver(kind) }
            Button("Not now", role: .cancel) {}
        } message: { _ in Text(words?.message ?? "") }
    }
}

/// WidgetsTab lists the widgets on the Home Screen, or shows how to add one.
struct WidgetsTab: View {
    @EnvironmentObject private var model: AppModel
    /// ShowCards asks the root to show the first-run cards.
    var showCards: (CardsRequest) -> Void
    /// Selected is the widget whose detail sheet is open.
    @State private var selected: WidgetRow?
    /// ShowingWatchNote opens the note about Apple Watch and the Lock Screen.
    @State private var showingWatchNote = false
    /// ShowingStorage opens the Storage page.
    @State private var showingStorage = false

    var body: some View {
        NavigationStack {
            List {
                accessSection
                if model.widgetsUnread {
                    Text("Matboard couldn't check your widgets. Pull down to try again.")
                } else if model.widgets.isEmpty {
                    emptySection
                } else {
                    widgetSection
                }
                usageSection
            }
            .navigationTitle("Widgets")
            .refreshable { await model.refreshAndWait() }
            .navigationDestination(isPresented: $showingStorage) { StorageView() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { helpMenu }
            }
            .sheet(item: $selected) { row in
                WidgetDetailView(row: row)
                    .environmentObject(model)
            }
            .alert("Apple Watch and Lock Screen", isPresented: $showingWatchNote) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Matboard widgets are for the Home Screen and StandBy for now. On Apple Watch, the Photos watch face can show an album.")
            }
        }
    }

    /// HelpMenu offers the cards again and the note about other places widgets can go.
    private var helpMenu: some View {
        Menu {
            Button("How Matboard works") { showCards(.all) }
            Button("Adding a widget") { showCards(.addWidgetOnly) }
            Button("Apple Watch and Lock Screen") { showingWatchNote = true }
            Divider()
            Link("Privacy Policy", destination: Links.privacy)
            Link("Get Support", destination: Links.support)
        } label: {
            Label("Help", systemImage: "questionmark.circle")
        }
    }

    /// AccessSection asks for photo access while it is missing.
    @ViewBuilder
    private var accessSection: some View {
        switch model.status {
        case .authorized:
            EmptyView()
        case .limited:
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Matboard can see only the photos you picked.")
                        .font(.subheadline)
                    HStack(spacing: 16) {
                        Button("Add photos") { presentLimitedLibraryPicker() }
                            .buttonStyle(.bordered)
                        Button("Allow all photos", action: openSettings)
                            .buttonStyle(.borderless)
                            .font(.subheadline)
                    }
                }
            }
        case .notDetermined:
            Section {
                Text("Matboard fills your widgets with your photos. Tap Continue, and your \(deviceName) will ask what it may see.")
                Button("Continue") { model.requestAccess() }
                    .accessibilityIdentifier(AccessCard.askIdentifier)
            } header: {
                Text("Photo access")
            }
        default:
            Section {
                Text("Matboard cannot see your photos. Turn on access in Settings to fill your widgets.")
                Button("Open Settings", action: openSettings)
            } header: {
                Text("Photo access")
            }
        }
    }

    /// EmptySection shows how to add a first widget.
    private var emptySection: some View {
        Section {
            VStack(spacing: 14) {
                AddWidgetAnimation()
                    .frame(height: 260)
                Text(AddWidgetSteps.current.sentence)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                Button("Show me again") { showCards(.fromAddWidget) }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        } header: {
            Text("No widgets yet")
        }
    }

    /// WidgetSection lists each widget with the photo it shows now.
    private var widgetSection: some View {
        Section {
            ForEach(model.widgets) { row in
                WidgetRowView(
                    row: row, status: model.statusText(for: row), detail: model.detailText(for: row),
                    addPhotos: { presentLimitedLibraryPicker { model.refresh() } }
                )
                    .contentShape(Rectangle())
                    .onTapGesture { selected = row }
                    .accessibilityAddTraits(.isButton)
            }
        } header: {
            Text("Your widgets")
        }
    }

    /// UsageSection is the gray line that says how much space Matboard uses and opens Storage.
    @ViewBuilder
    private var usageSection: some View {
        if let usage = model.usageText {
            Section {
                Button {
                    showingStorage = true
                } label: {
                    HStack(spacing: 4) {
                        Text(usage)
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            }
        }
    }
}

/// WidgetRowView is one widget in the list: the photo it shows, its size, source, and status.
struct WidgetRowView: View {
    /// Row is the widget.
    var row: WidgetRow
    /// Status is the row's status, with progress while preparing.
    var status: String
    /// Detail is the quieter second line while a ready widget keeps filling.
    var detail: String?
    /// AddPhotos opens the picker that shares more photos with Matboard.
    var addPhotos: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            WidgetThumbnail(path: row.photoPath, family: row.family, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.source).font(.headline).lineLimit(1)
                Text(familyName(row.family))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if status == row.status.text {
                    if let hint = row.status.hint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let share = row.status.share {
                        Button(share, action: addPhotos)
                            .font(.caption)
                            .buttonStyle(.borderless)
                    }
                }
                if let warning = row.warning {
                    Button(action: addPhotos) {
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// WidgetThumbnail draws the photo a widget shows, shaped like the widget.
struct WidgetThumbnail: View {
    /// Path is the prepared photo, or nil when there is none yet.
    var path: String?
    /// Family decides the thumbnail's shape.
    var family: Family
    /// Height is the thumbnail's height in points.
    var height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: height * 0.18, style: .continuous)
        Group {
            if let path, let image = UIImage(contentsOfFile: path) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color(.tertiarySystemFill))
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
        }
        .frame(width: height * aspect(family), height: height)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    /// Aspect is a widget size's width over its height.
    private func aspect(_ family: Family) -> CGFloat {
        family == .medium ? 2.13 : 1
    }
}

/// WidgetDetailView shows a widget's photo larger and how to change it.
struct WidgetDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Row is the widget.
    var row: WidgetRow

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                WidgetThumbnail(path: row.photoPath, family: row.family, height: row.family == .medium ? 150 : 240)
                VStack(spacing: 4) {
                    Text(row.source).font(.title3.weight(.semibold))
                    Text("\(familyName(row.family)) · \(model.statusText(for: row))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text("To change this widget, touch and hold it on your Home Screen and tap Edit Widget.")
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Spacer()
            }
            .padding(.top, 24)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// NewRow is the row that adds to a list. While off it is gray and does nothing.
struct NewRow: View {
    /// Title is the row's words.
    var title: String
    /// Off is true while something new could not be saved.
    var off: Bool
    /// Action opens the editor.
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "plus").foregroundStyle(off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
            }
            .foregroundStyle(off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
        }
        .disabled(off)
    }
}

/// SetsTab lists the hand-picked sets.
struct SetsTab: View {
    @EnvironmentObject private var model: AppModel
    /// Editing is the set open in the editor.
    @State private var editing: PhotoSet?
    /// Deleting is the set waiting for a yes, because photos would be lost with it.
    @State private var deleting: PhotoSet?

    var body: some View {
        NavigationStack {
            List {
                if model.damaged.contains(.set) {
                    DamagedList(kind: .set)
                } else if model.sets.isEmpty, !model.unread.contains(.set) {
                    Text("A set is a hand-picked group of photos. Make one, then choose it as a widget's source.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.sets) { set in
                    Button {
                        editing = set
                    } label: {
                        HStack {
                            Text(set.name)
                            Spacer()
                            Text(model.countText(set))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                }
                .onDelete { offsets in
                    for set in offsets.map({ model.sets[$0] }) {
                        if model.deletingLoss(set).deleteWarning == nil {
                            delete(set)
                        } else {
                            deleting = set
                        }
                    }
                }
                NewRow(title: "New set", off: model.damaged.contains(.set)) {
                    editing = PhotoSet(id: UUID(), name: "", items: [])
                }
            }
            .navigationTitle("Sets")
            .sheet(item: $editing) { set in
                SetEditorView(set: set)
                    .environmentObject(model)
            }
            .alert(
                "Delete this set?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                presenting: deleting
            ) { set in
                Button("Delete set", role: .destructive) { delete(set) }
                Button("Cancel", role: .cancel) {}
            } message: { set in
                Text(model.deletingLoss(set).deleteWarning?.message ?? "")
            }
        }
    }

    /// Delete deletes a set, or says it could not.
    private func delete(_ set: PhotoSet) {
        do {
            try model.deleteSet(set)
        } catch {
            model.problem = .notDeleted(.set)
        }
    }
}

/// PresetsTab lists the named looks.
struct PresetsTab: View {
    @EnvironmentObject private var model: AppModel
    /// Editing is the preset open in the editor.
    @State private var editing: Preset?

    var body: some View {
        NavigationStack {
            List {
                if model.damaged.contains(.preset) {
                    DamagedList(kind: .preset)
                } else if model.presets.isEmpty, !model.unread.contains(.preset) {
                    Text("A preset saves a look so you can use it on other widgets.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.presets) { preset in
                    Button(preset.name) { editing = preset }
                        .tint(.primary)
                }
                .onDelete { offsets in
                    offsets.map { model.presets[$0] }.forEach(delete)
                }
                NewRow(title: "New preset", off: model.damaged.contains(.preset)) {
                    editing = Preset(id: UUID(), name: "", look: .standard)
                }
            }
            .navigationTitle("Presets")
            .sheet(item: $editing) { preset in
                PresetEditorView(preset: preset)
                    .environmentObject(model)
            }
        }
    }

    /// Delete deletes a preset, or says it could not.
    private func delete(_ preset: Preset) {
        do {
            try model.deletePreset(preset)
        } catch {
            model.problem = .notDeleted(.preset)
        }
    }
}

/// OpenSettings opens Matboard's page in Settings.
@MainActor
func openSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}

/// FamilyName names a widget size.
func familyName(_ family: Family) -> String {
    switch family {
    case .small: return "Small"
    case .medium: return "Medium"
    case .large: return "Large"
    case .extraLarge: return "Extra large"
    }
}
