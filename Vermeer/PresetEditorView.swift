import SwiftUI

/// PresetEditorView edits a named look.
struct PresetEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Preset is the preset being edited.
    @State var preset: Preset

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Gallery, Postcard, Darkroom", text: $preset.name)
                }
                Section("Look") {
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
                }
            }
            .navigationTitle(preset.name.isEmpty ? "New preset" : preset.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if preset.name.trimmingCharacters(in: .whitespaces).isEmpty {
                            preset.name = "My look"
                        }
                        model.savePreset(preset)
                        dismiss()
                    }
                }
            }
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
