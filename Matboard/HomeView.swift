import Photos
import PhotosUI
import SwiftUI
import UIKit

/// HomeView is the app's main screen: photo access, the widgets, sets, and presets.
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    /// Editing is the set open in the editor.
    @State private var editingSet: PhotoSet?
    /// EditingPreset is the preset open in the editor.
    @State private var editingPreset: Preset?

    var body: some View {
        NavigationStack {
            List {
                accessSection
                widgetSection
                setSection
                presetSection
            }
            .navigationTitle("Matboard")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.refresh(force: true)
                    } label: {
                        Label("Refresh photos", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.busy != nil || !model.granted)
                }
            }
            .sheet(item: $editingSet) { set in
                SetEditorView(set: set)
                    .environmentObject(model)
            }
            .sheet(item: $editingPreset) { preset in
                PresetEditorView(preset: preset)
                    .environmentObject(model)
            }
            .fullScreenCover(item: $model.viewer) { target in
                ViewerView(target: target)
                    .environmentObject(model)
            }
        }
    }

    /// AccessSection explains photo access when it is missing or limited.
    @ViewBuilder
    private var accessSection: some View {
        switch model.status {
        case .authorized:
            EmptyView()
        case .limited:
            Section {
                Text("Matboard sees only the photos you shared with it. Hand-picked sets work fully. Albums, On This Day, and the whole library need full access.")
                Button("Share more photos") { presentLimitedPicker() }
                Button("Allow full access in Settings") { openSettings() }
            } header: {
                Text("Photo access")
            }
        case .notDetermined:
            Section {
                Text("Matboard needs your photos to fill your widgets. They stay on this device.")
                Button("Choose photos") { model.requestAccess() }
            } header: {
                Text("Photo access")
            }
        default:
            Section {
                Text("Matboard cannot see your photos. Turn on access in Settings to fill your widgets.")
                Button("Open Settings") { openSettings() }
            } header: {
                Text("Photo access")
            }
        }
    }

    /// WidgetSection lists the widgets on the Home Screen and preparation progress.
    private var widgetSection: some View {
        Section {
            if let busy = model.busy {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Getting \(busy.label) ready")
                        .font(.subheadline)
                    if busy.total > 0 {
                        ProgressView(value: Double(busy.done), total: Double(busy.total))
                        Text("\(busy.done) of \(busy.total)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
            }
            if model.widgets.isEmpty {
                Text("Add a Matboard widget: touch and hold the Home Screen, tap Edit, then Add Widget, and choose Matboard. Touch and hold the widget and tap Edit Widget to pick its photos and look.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.widgets) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(row.title).font(.headline)
                        Spacer()
                        Text(familyName(row.family))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !row.detail.isEmpty {
                        Text(row.detail).font(.subheadline)
                    }
                    Text(row.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let warning = row.warning {
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Your widgets")
        } footer: {
            Text("Photos are prepared while Matboard is open, so open it now and then to bring in new ones.")
        }
    }

    /// SetSection lists the hand-picked sets.
    private var setSection: some View {
        Section {
            ForEach(model.sets) { set in
                Button {
                    editingSet = set
                } label: {
                    HStack {
                        Text(set.name)
                        Spacer()
                        Text(set.items.count == 1 ? "1 photo" : "\(set.items.count) photos")
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(.primary)
            }
            .onDelete { offsets in
                offsets.map { model.sets[$0] }.forEach(model.deleteSet)
            }
            Button {
                if model.status == .notDetermined { model.requestAccess() }
                editingSet = PhotoSet(id: UUID(), name: "", items: [])
            } label: {
                Label("New set", systemImage: "plus")
            }
        } header: {
            Text("Hand-picked sets")
        }
    }

    /// PresetSection lists the named looks.
    private var presetSection: some View {
        Section {
            ForEach(model.presets) { preset in
                Button(preset.name) { editingPreset = preset }
                    .tint(.primary)
            }
            .onDelete { offsets in
                offsets.map { model.presets[$0] }.forEach(model.deletePreset)
            }
            Button {
                editingPreset = Preset(id: UUID(), name: "", look: .standard)
            } label: {
                Label("New preset", systemImage: "plus")
            }
        } header: {
            Text("Presets")
        } footer: {
            Text("A preset is a saved look. Pick it in any widget's settings to use the same framing, mat, filter, and caption.")
        }
    }

    /// FamilyName names a widget size.
    private func familyName(_ family: Family) -> String {
        switch family {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .extraLarge: return "Extra large"
        }
    }

    /// OpenSettings opens Matboard's page in Settings.
    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// PresentLimitedPicker lets the owner share more photos with Matboard.
    private func presentLimitedPicker() {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.keyWindow?.rootViewController
        else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: root)
    }
}
