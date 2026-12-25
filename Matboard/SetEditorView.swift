import Photos
import PhotosUI
import SwiftUI
import UIKit

/// SetMerge applies a picker selection to a set's photos.
enum SetMerge {
    /// Apply keeps chosen photos in their order with their focus points, adds new ones at the end,
    /// and returns what was removed so it can be put back. Unlisted photos are ones the picker
    /// cannot show, so leaving them unchosen never removes them.
    static func apply(
        _ items: [SetItem], chosen: [String], unlisted: Set<String> = []
    ) -> (items: [SetItem], removed: [SetItem]) {
        let wanted = Set(chosen).union(unlisted)
        let kept = items.filter { wanted.contains($0.assetID) }
        let removed = items.filter { !wanted.contains($0.assetID) }
        var known = Set(kept.map(\.assetID))
        var added: [SetItem] = []
        for id in chosen where !known.contains(id) {
            known.insert(id)
            added.append(SetItem(assetID: id, focus: nil))
        }
        return (kept + added, removed)
    }

    /// Unseen counts the photos in ids that the library will not hand to Matboard.
    static func unseen(_ ids: [String]) -> Int {
        guard !ids.isEmpty else { return 0 }
        return ids.count - PhotoAccess.assets(ids: ids).count
    }
}

/// PresentLimitedLibraryPicker lets the owner share more photos with Matboard, then calls done.
@MainActor
func presentLimitedLibraryPicker(done: @escaping () -> Void = {}) {
    guard let root = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first?.keyWindow?.rootViewController
    else { return }
    let top = root.presentedViewController ?? root
    PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in
        Task { @MainActor in done() }
    }
}

/// SetEditorView edits a hand-picked set: its name, its photos, and each photo's focus point.
struct SetEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Phase tells when the owner comes back from Settings.
    @Environment(\.scenePhase) private var phase
    /// Set is the set being edited.
    @State var set: PhotoSet
    /// Picking shows Apple's photo picker.
    @State private var picking = false
    /// Selection is the picker's selection, opened with the set's photos already chosen.
    @State private var selection: [PhotosPickerItem] = []
    /// Removed holds the photos the last pick took out, for Undo.
    @State private var removed: [SetItem] = []
    /// BannerTask hides the Undo banner after a few seconds.
    @State private var bannerTask: Task<Void, Never>?
    /// Unseen counts set photos Matboard cannot read with limited access.
    @State private var unseen = 0
    /// Focusing is the item whose focus point is being set.
    @State private var focusing: SetItem?
    /// Keeping copies photos while the editor is open.
    @StateObject private var keeping = KeepSession()
    /// Copied holds the photos that have a kept copy.
    @State private var copied: Set<String> = []
    /// OnlyHere holds photos with a kept copy that the library does not have.
    @State private var onlyHere: Set<String> = []
    /// Missing holds photos without a kept copy that the library does not have or keeps hidden. The
    /// picker cannot show them, so a pick never removes them.
    @State private var missing: Set<String> = []
    /// Whole is true when Matboard sees the whole library, so OnlyHere photos are known deleted.
    @State private var whole = true
    /// KeptBytes is the size of this set's kept copies.
    @State private var keptBytes = 0
    /// Warning is the question to answer before Save deletes kept copies.
    @State private var warning: KeepLoss.Words?
    /// Large is the photos to leave out if the owner stops at the 1 GB question. It is empty when
    /// the question is about the switch.
    @State private var large: Set<String>?
    /// Away is true while the app is in the background.
    @State private var away = false
    /// Failed says why the last Save did not work.
    @State private var failed: Problem?
    /// Discarding asks before a swipe down throws changes away.
    @State private var discarding = false

    var body: some View {
        NavigationStack {
            Form {
                if let card = AccessCard(model.status) {
                    accessSection(card)
                }
                Section("Name") {
                    TextField("Family, Trips, Favorites", text: $set.name)
                }
                if unseen > 0 {
                    Section {
                        Text(unseen == 1
                            ? "1 photo in this set isn't shared with Matboard."
                            : "\(unseen) photos in this set aren't shared with Matboard.")
                        Button("Add photos") {
                            presentLimitedLibraryPicker {
                                measure()
                                copyIfKept()
                            }
                        }
                    }
                }
                if !onlyHereItems.isEmpty {
                    Section {
                        ForEach(onlyHereItems, id: \.assetID) { item in
                            HStack {
                                Thumbnail(assetID: item.assetID, side: 56)
                                    .onTapGesture { focusing = item }
                                Text(whole ? "Only in Matboard" : "Kept copy")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    set.items.removeAll { $0.assetID == item.assetID }
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        if !whole, model.granted {
                            Text(onlyHereItems.count == 1
                                ? "Matboard can't see this in Photos. It may be deleted, or not shared with Matboard."
                                : "Matboard can't see these in Photos. They may be deleted, or not shared with Matboard.")
                                .font(.footnote)
                                .textCase(nil)
                        }
                    }
                }
                Section {
                    if !gridItems.isEmpty, !model.granted {
                        Text(AccessCard.picked(gridItems.count))
                    } else if !gridItems.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 4)], spacing: 4) {
                            ForEach(gridItems, id: \.assetID) { item in
                                Thumbnail(assetID: item.assetID, side: 80)
                                    .overlay(alignment: .topTrailing) {
                                        if item.focus != nil {
                                            Image(systemName: "scope")
                                                .font(.caption2)
                                                .padding(3)
                                                .background(.ultraThinMaterial, in: Circle())
                                                .padding(3)
                                        }
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if showsCloud(item.assetID) {
                                            Image(systemName: "icloud")
                                                .font(.caption2)
                                                .padding(3)
                                                .background(.ultraThinMaterial, in: Circle())
                                                .padding(3)
                                                .accessibilityLabel("Not kept yet")
                                        }
                                    }
                                    .onTapGesture { focusing = item }
                                    .contextMenu {
                                        Button("Set focus point") { focusing = item }
                                        Button("Remove", role: .destructive) {
                                            set.items.removeAll { $0.assetID == item.assetID }
                                        }
                                    }
                            }
                        }
                    }
                    Button {
                        selection = pickable.map { PhotosPickerItem(itemIdentifier: $0.assetID) }
                        picking = true
                    } label: {
                        Label("Add photos", systemImage: "plus")
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(set.items.count == 1 ? "1 photo" : "\(set.items.count) photos")
                        Text("To show a whole album that keeps up with changes, choose Album as the widget's source.")
                            .font(.footnote)
                            .textCase(nil)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    if model.granted {
                        Text("Tap a photo to choose the point its crop keeps in view. Touch and hold to remove it.")
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { set.isKept }, set: setKeep)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Keep copies in Matboard")
                            Text(keepBlocked
                                ? "Needs photo access."
                                : "These stay in Matboard even if you delete them from Photos.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(keepBlocked)
                    if set.isKept, !set.items.isEmpty {
                        Text(keepText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(set.name.isEmpty ? "New set" : set.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: discard)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: askThenSave)
                        .disabled(set.items.isEmpty)
                }
            }
            .background(SwipeGuard(active: changed) { discarding = true })
            .problemAlert($failed)
            .alert("Discard changes?", isPresented: $discarding) {
                Button("Discard", role: .destructive, action: discard)
                Button("Keep Editing", role: .cancel) {}
            }
            .alert(
                warning?.title ?? "", isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } }),
                presenting: warning
            ) { _ in
                Button("Remove", role: .destructive, action: save)
                Button("Cancel", role: .cancel) { copyIfKept() }
            } message: { Text($0.message) }
            .alert(
                "Kept photos use \(byteText(model.store.keptBytes())) on this iPhone.",
                isPresented: Binding(get: { large != nil }, set: { if !$0 { large = nil } }), presenting: large
            ) { added in
                Button("Continue") { copyIfKept() }
                Button("Cancel", role: .cancel) {
                    if added.isEmpty {
                        set.keep = false
                    } else {
                        set.items.removeAll { added.contains($0.assetID) }
                        copyIfKept()
                    }
                }
            }
            .onChange(of: keeping.progress == nil) { measure() }
            .onChange(of: set.items) { measure() }
            .onChange(of: model.status) {
                measure()
                copyIfKept()
            }
            .onChange(of: model.usedBytes) { measure() }
            .onChange(of: phase) { _, now in
                if now == .background { away = true }
                // The editor outlived the trip to Settings, so the draft is not needed.
                if now == .active, away {
                    away = false
                    model.store.dropDraft()
                }
            }
            .photosPicker(
                isPresented: $picking, selection: $selection, maxSelectionCount: nil,
                selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current,
                photoLibrary: .shared()
            )
            .onChange(of: selection) { _, picked in
                applyPick(picked.compactMap(\.itemIdentifier))
            }
            .overlay(alignment: .bottom) {
                if !removed.isEmpty {
                    HStack {
                        Text(removed.count == 1 ? "Removed 1 photo" : "Removed \(removed.count) photos")
                        Spacer()
                        Button("Undo") { undoRemove() }
                            .fontWeight(.semibold)
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onAppear {
                measure()
                if changed { copyIfKept() }
            }
            .sheet(item: Binding(
                get: { focusing.map { FocusTarget(item: $0) } },
                set: { focusing = $0?.item }
            )) { target in
                FocusEditor(item: target.item) { focus in
                    if let index = set.items.firstIndex(where: { $0.assetID == target.item.assetID }) {
                        set.items[index].focus = focus
                    }
                }
            }
        }
    }
}

extension SetEditorView {
    /// ApplyPick updates the set from the picker, offering Undo when photos were taken out.
    private func applyPick(_ chosen: [String]) {
        let before = Set(set.items.map(\.assetID))
        guard chosen != pickable.map(\.assetID) else { return }
        let result = SetMerge.apply(set.items, chosen: chosen, unlisted: onlyHere.union(missing))
        set.items = result.items
        let added = Set(result.items.map(\.assetID)).subtracting(before)
        if set.isKept, model.granted, !added.isEmpty {
            if tooLarge { large = added } else { copyIfKept() }
        }
        guard !result.removed.isEmpty else { return }
        withAnimation { removed = result.removed }
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation { removed = [] }
        }
    }

    /// UndoRemove puts the last removed photos back with their focus points.
    private func undoRemove() {
        bannerTask?.cancel()
        let present = Set(set.items.map(\.assetID))
        set.items += removed.filter { !present.contains($0.assetID) }
        withAnimation { removed = [] }
    }

    /// Pickable are the set's photos that the picker can show.
    private var pickable: [SetItem] { return gridItems.filter { !missing.contains($0.assetID) } }

    /// GridItems are the set's photos apart from those only Matboard still has.
    private var gridItems: [SetItem] { return set.items.filter { !onlyHere.contains($0.assetID) } }

    /// OnlyHereItems are the set's photos that only Matboard still has.
    private var onlyHereItems: [SetItem] { return set.items.filter { onlyHere.contains($0.assetID) } }

    /// TooLarge reports whether kept copies already take enough space to ask before adding more.
    private var tooLarge: Bool { model.store.keptBytes() > KeepSession.askAbove }

    /// Changed reports whether anything differs from the saved set.
    private var changed: Bool {
        guard let saved = model.sets.first(where: { $0.id == set.id }) else {
            return !set.name.isEmpty || !set.items.isEmpty || set.isKept
        }
        return saved.name != set.name || saved.items != set.items || saved.isKept != set.isKept
    }

    /// AccessSection is the card that says why Matboard cannot see the photos.
    private func accessSection(_ card: AccessCard) -> some View {
        Section {
            Text(card.text)
            if let action = card.action {
                Button(action.title) {
                    switch action {
                    case .ask:
                        model.requestAccess()
                    case .openSettings:
                        if changed { model.saveDraft(set) }
                        openSettings()
                    }
                }
            }
        }
    }

    /// KeepBlocked is true while Keep is off and could not copy anything, so it may not be turned
    /// on. Before access was ever asked for, turning it on asks.
    private var keepBlocked: Bool { !set.isKept && !model.granted && model.status != .notDetermined }

    /// ShowsCloud reports whether a photo has no copy because iCloud could not be reached.
    private func showsCloud(_ id: String) -> Bool {
        set.isKept && model.granted && keeping.progress == nil && !copied.contains(id) && failure(id) == .iCloud
    }

    /// Failure is why a photo has no copy, when known.
    private func failure(_ id: String) -> KeepFailure? { keeping.failures[id] ?? model.keepFailures[id] }

    /// KeepText says how copying is going, or what is kept and why the rest is not.
    private var keepText: String {
        let ids = Set(set.items.map(\.assetID))
        let missing = ids.subtracting(copied)
        let reason = model.granted && unseen == 0 ? missing.compactMap(failure).min() : .noAccess
        return KeepLine.text(
            kept: ids.count - missing.count, total: ids.count, bytes: keptBytes, progress: keeping.progress,
            failure: reason
        )
    }

    /// Measure reads again which photos have copies, which the library lacks, and their size.
    private func measure() {
        let ids = Set(set.items.map(\.assetID))
        copied = model.copied()
        whole = PhotoAccess.whole
        let mine = ids.intersection(copied)
        onlyHere = mine.subtracting(model.inLibrary(mine))
        let rest = ids.subtracting(copied)
        missing = whole ? rest.subtracting(Library.present(Array(rest))) : []
        keptBytes = set.isKept ? model.store.keptBytes(ids) : 0
        unseen = model.status == .limited ? SetMerge.unseen(Array(ids.subtracting(copied))) : 0
    }

    /// SetKeep turns Keep on or off in the editor, asking for access first when that never happened.
    /// Copying starts at once, and nothing is deleted before Save.
    private func setKeep(_ keep: Bool) {
        if keep, model.status == .notDetermined {
            Task {
                if PhotoAccess.allowsReading(await model.requestAccessNow()) { setKeep(true) }
            }
            return
        }
        set.keep = keep
        if !keep {
            Task { await keeping.stop() }
        } else if tooLarge {
            large = []
        } else {
            copyIfKept()
        }
    }

    /// CopyIfKept copies the photos of a Kept set that have no copy yet. Without access it waits.
    private func copyIfKept() {
        guard set.isKept, model.granted, !set.items.isEmpty else { return }
        keeping.start(set.items.map(\.assetID))
    }

    /// AskThenSave saves at once, or asks first when that would delete kept copies.
    private func askThenSave() {
        Task {
            warning = model.savingLoss(set, made: await keeping.stop()).saveWarning
            if warning == nil { save() }
        }
    }

    /// Save saves the set and closes the editor. The app makes any copies still missing. When the set
    /// cannot be saved, the editor stays open as it was.
    private func save() {
        var named = set
        if named.name.trimmingCharacters(in: .whitespaces).isEmpty {
            named.name = "My photos"
        }
        do {
            try model.saveSet(named, made: keeping.made)
        } catch {
            failed = .notSaved(.set, error)
            copyIfKept()
            return
        }
        model.store.dropDraft()
        dismiss()
    }

    /// Discard closes the editor and deletes only the copies made since it opened.
    private func discard() {
        model.store.dropDraft()
        Task { await keeping.cancel() }
        dismiss()
    }
}

/// ByteText writes a size in MB or GB, or KB when it is small.
func byteText(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

/// SwipeGuard holds a sheet open while there are changes, and tells the sheet when the owner
/// tried to swipe it down, which SwiftUI does not report.
struct SwipeGuard: UIViewControllerRepresentable {
    /// Active is true while the sheet must stay open.
    var active: Bool
    /// Attempted runs after a swipe that was held back.
    var attempted: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.active = active
        controller.attempted = attempted
        controller.attach()
    }

    /// Controller stands in as the sheet's delegate and passes everything else on.
    final class Controller: UIViewController, UIAdaptivePresentationControllerDelegate {
        /// Active is true while the sheet must stay open.
        var active = false
        /// Attempted runs after a swipe that was held back.
        var attempted: () -> Void = {}
        /// Original is the delegate SwiftUI set.
        private weak var original: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }

        /// Attach takes over the sheet's delegate once the sheet is on screen.
        func attach() {
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            guard let sheet = top.presentationController, sheet.delegate !== self, top.presentingViewController != nil
            else { return }
            original = sheet.delegate
            sheet.delegate = self
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            !active && (original?.presentationControllerShouldDismiss?(presentationController) ?? true)
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            if active { attempted() }
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (original?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}

/// FocusTarget wraps a set item so it can drive a sheet.
struct FocusTarget: Identifiable {
    /// Item is the item being focused.
    var item: SetItem

    var id: String { item.assetID }
}

/// FocusEditor shows one photo and lets the owner tap the point to keep in view.
struct FocusEditor: View {
    @Environment(\.dismiss) private var dismiss
    /// Item is the photo being focused.
    var item: SetItem
    /// Done receives the new focus point, or nil to clear it.
    var done: (FocusPoint?) -> Void
    /// Image is the loaded photo.
    @State private var image: UIImage?
    /// Focus is the point chosen so far.
    @State private var focus: FocusPoint?

    var body: some View {
        NavigationStack {
            VStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .overlay {
                            GeometryReader { geometry in
                                ZStack {
                                    if let focus {
                                        Circle()
                                            .strokeBorder(.white, lineWidth: 2)
                                            .shadow(radius: 2)
                                            .frame(width: 44, height: 44)
                                            .position(
                                                x: focus.x * geometry.size.width, y: focus.y * geometry.size.height
                                            )
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture { location in
                                    focus = FocusPoint(
                                        x: min(max(location.x / geometry.size.width, 0), 1),
                                        y: min(max(location.y / geometry.size.height, 0), 1)
                                    )
                                }
                            }
                        }
                } else {
                    ProgressView()
                }
                Text("Tap the part of the photo the widget should keep in view.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Focus point")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        done(focus)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Clear") { focus = nil }
                        .disabled(focus == nil)
                }
            }
            .task {
                focus = item.focus
                image = await PhotoLoader.image(assetID: item.assetID, side: 1200)
            }
        }
    }
}

/// Thumbnail draws a square crop of one photo.
struct Thumbnail: View {
    /// AssetID is the photo's local identifier.
    var assetID: String
    /// Side is the thumbnail's edge length in points.
    var side: CGFloat
    /// Image is the loaded thumbnail.
    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .frame(width: side, height: side)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: assetID) {
                image = await PhotoLoader.image(assetID: assetID, side: side * 2, fast: true)
            }
    }
}

/// PhotoLoader loads photos for the app's screens: from the library, or from Matboard's own copy
/// once the library no longer has the photo.
enum PhotoLoader {
    /// Image returns the photo scaled so its longer side is about side pixels.
    static func image(
        assetID: String, side: CGFloat, fast: Bool = false, store: Store = .shared
    ) async -> UIImage? {
        guard let asset = Library.asset(assetID) else {
            guard let copy = (try? store.kept())?[assetID] else { return nil }
            let target = CGSize(width: side, height: side)
            return Library.loadKept(copy, target: target, store: store).map { UIImage(cgImage: $0) }
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = fast ? .opportunistic : .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { continuation in
            var finished = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: fast ? .aspectFill : .aspectFit,
                options: options
            ) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !finished, !degraded || image == nil else { return }
                finished = true
                continuation.resume(returning: image)
            }
        }
    }
}
