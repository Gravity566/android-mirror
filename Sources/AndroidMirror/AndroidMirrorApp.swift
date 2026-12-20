import SwiftUI

@main
struct AndroidMirrorApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup("Android Mirror") {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 860, minHeight: 560)
                .task { app.start() }
        }
    }
}
