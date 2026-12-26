import SwiftUI

/// PresetEditorView edits a named look.
struct PresetEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Preset is the preset being edited.
    @State var preset: Preset
    /// Failed says why the last Save did not work.
    @State private var failed: Problem?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Gallery, Postcard, Darkroom", text: $preset.name)
                }
                Section {
                    Picker("Framing", selection: $preset.look.fill) {
                        ForEach(FillMode.allCases, id: \.self) { Text(name($0)).tag($0) }
                    }
                    Picker("Mat", selection: $preset.look.mat) {
                        ForEach(Mat.allCases, id: \.self) { Text(name($0)).tag($0) }
                    }
                    Picker("Filter", selection: $preset.look.filter) {
                        ForEach(PhotoFilter.allCases, id: \.self) { Text(name($0)).tag($0) }
                    }
                    Picker("Caption", selection: $preset.look.caption) {
                        ForEach(CaptionMode.allCases, id: \.self) { Text(name($0)).tag($0) }
                    }
                } header: {
                    Text("Look")
                } footer: {
                    if let note = PlaceWords.note(preset.look.caption) { Text(note) }
                }
            }
            .navigationTitle(preset.name.isEmpty ? "New preset" : preset.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
            .problemAlert($failed)
        }
    }

    /// Save saves the preset and closes the editor, which stays open as it was when that fails.
    private func save() {
        var named = preset
        if named.name.trimmingCharacters(in: .whitespaces).isEmpty {
            named.name = "My look"
        }
        do {
            try model.savePreset(named)
            dismiss()
        } catch {
            failed = .notSaved(.preset, error)
        }
    }

    /// Name returns the label the widget editor uses for an option, so both screens match.
    private func name<T: AppEnumLabeled>(_ value: T) -> String { value.label }
}

/// AppEnumLabeled gives an option the same label in the app as in the widget editor.
protocol AppEnumLabeled {
    /// Label is the option's display name.
    var label: String { get }
}

extension FillMode: AppEnumLabeled {
    var label: String { String(localized: Self.caseDisplayRepresentations[self]?.title ?? "") }
}

extension Mat: AppEnumLabeled {
    var label: String { String(localized: Self.caseDisplayRepresentations[self]?.title ?? "") }
}

extension PhotoFilter: AppEnumLabeled {
    var label: String { String(localized: Self.caseDisplayRepresentations[self]?.title ?? "") }
}

extension CaptionMode: AppEnumLabeled {
    var label: String { String(localized: Self.caseDisplayRepresentations[self]?.title ?? "") }
}
