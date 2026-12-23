import SwiftUI

/// MatboardApp is the app's entry point.
@main
struct MatboardApp: App {
    /// Model is the app's shared state.
    @StateObject private var model = AppModel()
    /// Phase tells the app when it comes to the front, the moment pools are refilled.
    @Environment(\.scenePhase) private var phase

    init() {
        Background.register()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(RootView.resetSetsArgument) {
            Self.resetSets(.shared)
        }
        #endif
        Keeper(store: .shared).cleanUp()
        if ProcessInfo.processInfo.arguments.contains(RootView.resetArgument) {
            UserDefaults.standard.removeObject(forKey: RootView.seenKey)
        }
    }

    #if DEBUG
    /// ResetSets removes every set and kept copy, so each UI test starts clean. Released builds do
    /// not have it.
    private static func resetSets(_ store: Store) {
        try? store.saveSets([])
        try? store.removeKept(Set(((try? store.kept()) ?? [:]).keys))
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
                .onAppear { model.load() }
        }
        .onChange(of: phase) { _, now in
            if now == .active {
                model.refresh()
            } else if now == .background {
                Background.schedule()
            }
        }
    }
}

/// RootView shows the first-run cards once, then the home screen, and the full-screen viewer.
struct RootView: View {
    /// SeenKey stores that the first-run cards were shown.
    static let seenKey = "seenFirstRun"
    /// ResetArgument is a launch argument that shows the cards again, for UI tests.
    static let resetArgument = "--reset-first-run"
    /// ResetSetsArgument is a launch argument that removes all sets, for UI tests in debug builds.
    static let resetSetsArgument = "--reset-sets"

    @EnvironmentObject private var model: AppModel
    /// Seen is true once the first-run cards were shown.
    @AppStorage(RootView.seenKey) private var seen = false
    /// Cards is the request for cards on screen, or nil.
    @State private var cards: CardsRequest?

    var body: some View {
        HomeView { cards = $0 }
            .fullScreenCover(item: $cards) { request in
                FirstRunView(request: request) {
                    seen = true
                    cards = nil
                }
                .environmentObject(model)
            }
            .fullScreenCover(item: $model.viewer) { target in
                ViewerView(target: target)
                    .environmentObject(model)
            }
            .onAppear {
                if !seen { cards = .all }
            }
    }
}
