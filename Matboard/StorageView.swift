import SwiftUI

/// StorageReport is what Matboard keeps on this device, split the way the Storage page shows it.
struct StorageReport: Equatable {
    /// SetRow is one Kept set's share.
    struct SetRow: Equatable, Identifiable {
        /// Set is the Kept set.
        var set: PhotoSet
        /// Photos counts the set's photos that have a copy.
        var photos: Int
        /// Bytes is the size of those copies.
        var bytes: Int

        var id: UUID { return set.id }
    }

    /// WidgetBytes is everything but kept copies.
    var widgetBytes: Int
    /// KeptBytes is every kept copy.
    var keptBytes: Int
    /// Rows are the Kept sets, largest first.
    var rows: [SetRow]

    /// Init measures the files in store. A photo in two Kept sets counts in both rows, since each
    /// needs it, but only once in the total.
    init(store: Store, sets: [PhotoSet]) {
        widgetBytes = store.preparedBytes()
        keptBytes = store.keptBytes()
        let copied = Set(((try? store.kept()) ?? [:]).keys)
        rows = sets.filter(\.isKept).map { set in
            let mine = PhotoSet.keptIDs([set]).intersection(copied)
            return SetRow(set: set, photos: mine.count, bytes: store.keptBytes(mine))
        }.sorted { $0.bytes == $1.bytes ? $0.set.name < $1.set.name : $0.bytes > $1.bytes }
    }
}

/// StorageView shows how much space Matboard uses and which sets keep copies.
struct StorageView: View {
    @EnvironmentObject private var model: AppModel
    /// Report is the last measurement.
    @State private var report: StorageReport?
    /// Editing is the set open in the editor.
    @State private var editing: PhotoSet?

    var body: some View {
        List {
            if let report {
                Section {
                    LabeledContent("Widget photos", value: byteText(report.widgetBytes))
                } footer: {
                    Text("Matboard makes these again when it needs them.")
                }
                Section {
                    LabeledContent("Kept copies", value: byteText(report.keptBytes))
                    ForEach(report.rows) { row in
                        Button {
                            editing = row.set
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.set.name)
                                    Text(row.photos == 1 ? "1 photo" : "\(row.photos) photos")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(byteText(row.bytes)).foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                    }
                    if report.rows.isEmpty, !model.damaged.contains(.set), !model.unread.contains(.set) {
                        Text("No kept photos. To keep some, open a set and turn on Keep copies in Matboard.")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Photos you asked Matboard to keep. They stay even if you delete them from Photos.")
                }
            }
        }
        .navigationTitle("Storage")
        .onAppear(perform: measure)
        .onChange(of: model.usedBytes) { measure() }
        .onChange(of: model.sets) { measure() }
        .sheet(item: $editing, onDismiss: measure) { set in
            SetEditorView(set: set)
                .environmentObject(model)
        }
    }

    /// Measure reads the sizes again.
    private func measure() {
        report = StorageReport(store: model.store, sets: model.sets)
    }
}
