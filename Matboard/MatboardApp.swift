import SwiftUI

/// MatboardApp is the app's entry point.
@main
struct MatboardApp: App {
    /// Model is the app's shared state.
    @StateObject private var model = AppModel()
    /// Phase tells the app when it comes to the front, the moment pools are refilled.
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
                .onAppear { model.load() }
        }
        .onChange(of: phase) { _, now in
            if now == .active {
                model.refresh()
            }
        }
    }
}
