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

    /// Restore puts removed photos back in their old places. Order is the set before they went.
    static func restore(_ removed: [SetItem], to items: [SetItem], order: [String]) -> [SetItem] {
        let present = Set(items.map(\.assetID))
        let all = items + removed.filter { !present.contains($0.assetID) }
        let known = Set(order)
        let old = Dictionary(all.map { ($0.assetID, $0) }) { first, _ in first }
        return order.compactMap { old[$0] } + all.filter { !known.contains($0.assetID) }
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
    /// Removed holds the photos the last change took out, for Undo.
    @State private var removed: [SetItem] = []
    /// Order is the set's photos before Removed went, so Undo restores their places.
    @State private var order: [String] = []
    /// BannerTask hides the Undo banner after a few seconds.
    @State private var bannerTask: Task<Void, Never>?
    /// Unseen counts set photos Matboard cannot read with limited access.
    @State private var unseen = 0
    /// Focusing is the item whose focus point is being set.
    @State private var focusing: SetItem?
    /// Keeping copies photos while the editor is open.
    @StateObject private var keeping = KeepSession()
    /// Photos says where Matboard finds each of the set's photos.
    @State private var photos = SetPhotos()
    /// Shown holds photos last seen hidden whose kept copies will show again after Save.
    @State private var shown: Set<String> = []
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
    /// SquareSide is the edge length of a photo in the grid, in points.
    private static let squareSide: CGFloat = 80

    var body: some View {
        NavigationStack {
            form
                .onChange(of: keeping.progress == nil) { measure() }
                .onChange(of: set.items) { measure() }
                .onChange(of: shown) { measure() }
                .onChange(of: model.status) {
                    measure()
                    copyIfKept()
                }
                .onChange(of: model.usedBytes) { measure() }
                .onChange(of: model.libraryChanges) { measure() }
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
    /// Form is the editor's sections, its buttons, and the questions it asks.
    private var form: some View {
        Form {
            if let card = AccessCard(model.status) {
                accessSection(card)
            }
            Section("Name") {
                TextField("Family, Trips, Favorites", text: $set.name)
            }
            unsharedSection
            missingSection
            onlyHereSection
            photosSection
            keepSection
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
        ) { words in
            Button(words.button, role: .destructive, action: save)
            Button("Cancel", role: .cancel) {}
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
    }

    /// UnsharedSection says how many photos limited access leaves out.
    @ViewBuilder
    private var unsharedSection: some View {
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
    }

    /// MissingSection says which photos cannot be found, and what to do about it.
    @ViewBuilder
    private var missingSection: some View {
        if photos.lostAll(set.items) {
            Section {
                Text(MissingWords.all())
                Button("Pick photos", action: pick)
            }
        } else if !missingItems.isEmpty {
            Section {
                Text(MissingWords.some(missingItems.count))
                Button(MissingWords.remove(missingItems.count), action: removeMissing)
            }
        }
    }

    /// OnlyHereSection lists the photos that only Matboard still has.
    @ViewBuilder
    private var onlyHereSection: some View {
        if !onlyHereItems.isEmpty {
            Section {
                ForEach(onlyHereItems, id: \.assetID) { item in
                    HStack {
                        Thumbnail(assetID: item.assetID, side: 56)
                            .onTapGesture { focusing = item }
                        Text(photos.whole ? "Only in Matboard" : "Kept copy")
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
                if model.granted {
                    Text(KeptWords.onlyHere(onlyHereItems.count, whole: photos.whole))
                        .font(.footnote)
                        .textCase(nil)
                }
            }
        }
    }

    /// PhotosSection is the grid of photos, with the button that adds more.
    @ViewBuilder
    private var photosSection: some View {
        Section {
            if !gridItems.isEmpty, !model.granted {
                Text(AccessCard.picked(gridItems.count))
            } else if !gridItems.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 4)], spacing: 4) {
                    ForEach(gridItems, id: \.assetID) { item in
                        if isHidden(item) { hiddenSquare(item) } else { square(item) }
                    }
                }
                if let line = HiddenWords.line(hiddenCount, of: set.items.count, was: !photos.wasHidden.isEmpty) {
                    Text(line)
                }
            }
            if !photos.lostAll(set.items) {
                Button(action: pick) { Label("Add photos", systemImage: "plus") }
            }
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                if !photos.lostAll(set.items) {
                    Text(MissingWords.count(photos.counted(set.items).count))
                }
                Text("To show a whole album that keeps up with changes, choose Album as the widget's source.")
                    .font(.footnote)
                    .textCase(nil)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            if model.granted, !photos.lostAll(set.items) {
                Text("Tap a photo to choose the point its crop keeps in view. Touch and hold to remove it.")
            }
        }
    }

    /// Square shows a photo of the set. A tap chooses the point its crop keeps in view.
    private func square(_ item: SetItem) -> some View {
        Thumbnail(assetID: item.assetID, side: Self.squareSide)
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
                removeButton(item)
            }
    }

    /// HiddenSquare stands in for a photo hidden in Photos, even when Matboard holds a copy, since its
    /// owner chose not to see it. When Photos no longer returns the photo it may be deleted, so its copy
    /// can be brought back.
    private func hiddenSquare(_ item: SetItem) -> some View {
        let was = photos.wasHidden.contains(item.assetID)
        return Thumbnail.background
            .frame(width: Self.squareSide, height: Self.squareSide)
            .overlay { Image(systemName: "eye.slash").foregroundStyle(.secondary) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HiddenWords.square(was: was))
            .contextMenu {
                if was, photos.copied.contains(item.assetID) {
                    Button(HiddenWords.showKept) { shown.insert(item.assetID) }
                }
                removeButton(item)
            }
    }

    /// RemoveButton takes one photo out of the set, offering Undo.
    private func removeButton(_ item: SetItem) -> some View {
        Button("Remove", role: .destructive) {
            let old = set.items.map(\.assetID)
            set.items.removeAll { $0.assetID == item.assetID }
            offerUndo([item], order: old)
        }
    }

    /// KeepSection is the Keep switch and the line that says how copying goes.
    @ViewBuilder
    private var keepSection: some View {
        Section {
            Toggle(isOn: Binding(get: { set.isKept }, set: setKeep)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep copies in Matboard")
                    Text(keepBlocked
                        ? "Needs photo access."
                        : KeptWords.promise(set.items.count, hidden: markedHidden))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(keepBlocked)
            if set.isKept, !photos.keepable(set.items).isEmpty {
                Text(keepText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// ApplyPick updates the set from the picker, offering Undo when photos were taken out.
    private func applyPick(_ chosen: [String]) {
        let before = Set(set.items.map(\.assetID))
        guard chosen != pickable.map(\.assetID) else { return }
        let result = SetMerge.apply(set.items, chosen: chosen, unlisted: unlisted)
        let old = set.items.map(\.assetID)
        set.items = result.items
        let added = Set(result.items.map(\.assetID)).subtracting(before)
        if set.isKept, model.granted, !added.isEmpty {
            if tooLarge { large = added } else { copyIfKept() }
        }
        offerUndo(result.removed, order: old)
    }

    /// Pick opens Apple's picker with the photos it can show already chosen.
    private func pick() {
        selection = pickable.map { PhotosPickerItem(itemIdentifier: $0.assetID) }
        picking = true
    }

    /// RemoveMissing takes the photos Matboard cannot find out of the set, offering Undo.
    private func removeMissing() {
        let gone = missingItems, old = set.items.map(\.assetID)
        set.items = photos.counted(set.items)
        offerUndo(gone, order: old)
    }

    /// OfferUndo shows the Undo banner for a few seconds. Order is the set before the photos went.
    private func offerUndo(_ gone: [SetItem], order old: [String]) {
        guard !gone.isEmpty else { return }
        order = old
        withAnimation { removed = gone }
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
        set.items = SetMerge.restore(removed, to: set.items, order: order)
        withAnimation { removed = [] }
    }

    /// Pickable are the set's photos that the picker can show.
    private var pickable: [SetItem] { return set.items.filter { !unlisted.contains($0.assetID) } }

    /// Unlisted are the photos the picker cannot show, so a pick never removes them.
    private var unlisted: Set<String> { photos.onlyHere.union(photos.missing).union(photos.hidden) }

    /// GridItems are the set's photos apart from the missing ones and those only Matboard still has.
    private var gridItems: [SetItem] { photos.counted(set.items).filter { !photos.onlyHere.contains($0.assetID) } }

    /// OnlyHereItems are the set's photos that only Matboard still has.
    private var onlyHereItems: [SetItem] { return set.items.filter { photos.onlyHere.contains($0.assetID) } }

    /// MissingItems are the set's photos that Matboard cannot find anywhere.
    private var missingItems: [SetItem] { return set.items.filter { photos.missing.contains($0.assetID) } }

    /// IsHidden reports whether a photo is hidden in Photos, or was when last seen.
    private func isHidden(_ item: SetItem) -> Bool { photos.hidden.contains(item.assetID) }

    /// HiddenCount is how many of the set's photos are hidden in Photos, or were when last seen.
    private var hiddenCount: Int { return set.items.filter(isHidden).count }

    /// MarkedHidden is the hidden count for the Keep text, which points at squares that show only with
    /// photo access unless every photo is hidden.
    private var markedHidden: Int { model.granted || hiddenCount == set.items.count ? hiddenCount : 0 }

    /// TooLarge reports whether kept copies already take enough space to ask before adding more.
    private var tooLarge: Bool { model.store.keptBytes() > KeepSession.askAbove }

    /// Changed reports whether anything differs from the saved set.
    private var changed: Bool {
        if !shown.isDisjoint(with: set.items.map(\.assetID)) { return true }
        guard let saved = model.sets.first(where: { $0.id == set.id }) else {
            return !set.name.isEmpty || !set.items.isEmpty || set.isKept
        }
        return set.differs(from: saved)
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
                .accessibilityIdentifier(action == .ask ? AccessCard.askIdentifier : "")
            }
        }
    }

    /// KeepBlocked is true while Keep is off and could not copy anything, so it may not be turned
    /// on. Before access was ever asked for, turning it on asks.
    private var keepBlocked: Bool { !set.isKept && !model.granted && model.status != .notDetermined }

    /// ShowsCloud reports whether a photo has no copy because iCloud could not be reached.
    private func showsCloud(_ id: String) -> Bool {
        set.isKept && model.granted && keeping.progress == nil && !photos.copied.contains(id) && failure(id) == .iCloud
    }

    /// Failure is why a photo has no copy, when known.
    private func failure(_ id: String) -> KeepFailure? { keeping.failures[id] ?? model.keepFailures[id] }

    /// KeepText says how copying is going, or what is kept and why the rest is not.
    private var keepText: String {
        let ids = Set(photos.keepable(set.items).map(\.assetID))
        let rest = ids.subtracting(photos.copied)
        let reason = model.granted && unseen == 0 ? rest.compactMap(failure).min() : .noAccess
        return KeepLine.text(
            kept: ids.count - rest.count, total: ids.count, bytes: keptBytes, progress: keeping.progress,
            failure: reason
        )
    }

    /// Measure reads again where the photos are, and the size of their copies.
    private func measure() {
        let ids = Set(set.items.map(\.assetID))
        photos = model.photos(set, shown: shown)
        keptBytes = set.isKept ? model.store.keptBytes(ids) : 0
        let explained = photos.copied.union(photos.wasHidden)
        unseen = model.status == .limited ? SetMerge.unseen(Array(ids.subtracting(explained))) : 0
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
        warning = model.savingLoss(set, made: keeping.made).saveWarning
        if warning == nil { save() }
    }

    /// Save writes the set at once, whatever is being copied, and closes the editor. The app makes any
    /// copies still missing. When the set cannot be saved, the editor stays open as it was.
    private func save() {
        var named = set
        if named.name.trimmingCharacters(in: .whitespaces).isEmpty {
            named.name = "My photos"
        }
        do {
            try keeping.save { try model.saveSet(named, made: $0, shown: shown) }
        } catch {
            failed = .notSaved(.set, error)
            return
        }
        model.store.dropDraft()
        dismiss()
    }

    /// Discard closes the editor and deletes only the copies made since it opened.
    private func discard() {
        model.store.dropDraft()
        model.forgetHidden()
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
    /// Failed is shown when the photo does not come.
    static let failed = "Matboard couldn't load this photo. Check your internet connection and try again."

    @Environment(\.dismiss) private var dismiss
    /// Item is the photo being focused.
    var item: SetItem
    /// Done receives the new focus point, or nil to clear it.
    var done: (FocusPoint?) -> Void
    /// Image is the loaded photo.
    @State private var image: UIImage?
    /// Focus is the point chosen so far.
    @State private var focus: FocusPoint?
    /// Late is true once the photo took too long or did not come.
    @State private var late = false
    /// Waiting is true while the photo may still come.
    @State private var waiting = true
    /// Attempt counts the tries to load the photo.
    @State private var attempt = 0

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
                    if waiting { ProgressView() }
                    if late {
                        Text(Self.failed)
                            .multilineTextAlignment(.center)
                            .padding()
                        Button("Try Again") { attempt += 1 }
                            .buttonStyle(.bordered)
                    }
                }
                if image != nil || !late {
                    Text("Tap the part of the photo the widget should keep in view.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding()
                }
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
            .onAppear { focus = item.focus }
            .task(id: attempt) {
                (waiting, late) = (true, false)
                let mine = attempt
                let loaded = await PhotoLoader.patiently {
                    if attempt == mine { late = true }
                } load: {
                    await PhotoLoader.image(assetID: item.assetID, side: 1200)
                }
                guard !Task.isCancelled else { return }
                image = loaded
                (waiting, late) = (false, loaded == nil)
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
    /// Background shows until the photo loads.
    static let background = Color.secondary.opacity(0.15)
    /// Image is the loaded thumbnail.
    @State private var image: UIImage?

    var body: some View {
        Self.background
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
    /// Patience is how long a photo may take before the screen says it is not coming.
    static let patience = Duration.seconds(5)

    /// Patiently waits for load however long it takes, and calls late once if it takes longer than patience.
    @MainActor
    static func patiently(
        _ patience: Duration = patience, late: @escaping @MainActor () -> Void,
        load: @MainActor () async -> UIImage?
    ) async -> UIImage? {
        let timer = Task {
            try await Task.sleep(for: patience)
            late()
        }
        defer { timer.cancel() }
        return await load()
    }

    /// Image returns the photo scaled so its longer side is about side pixels.
    static func image(
        assetID: String, side: CGFloat, fast: Bool = false, store: Store = .shared
    ) async -> UIImage? {
        if !fast, TestSwitches.on(TestSwitches.slowPhotos) { try? await Task.sleep(for: .seconds(12)) }
        if !fast, TestSwitches.on(TestSwitches.failPhotos) { return nil }
        guard let asset = Library.asset(assetID) else {
            guard let copy = (try? store.kept())?[assetID] else { return nil }
            let target = CGSize(width: side, height: side)
            return Library.loadKept(copy, target: target, store: store).map { UIImage(cgImage: $0) }
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = fast ? .opportunistic : .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        let size = CGSize(width: side, height: side)
        guard fast else { return await Library.request(asset, target: size, mode: .aspectFit, options: options).image }
        return await withCheckedContinuation { continuation in
            var finished = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFill,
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
