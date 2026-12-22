import SwiftUI

@main
struct MotionWindowControlApp: App {
    @StateObject private var controller = AppController()

    var body: some Scene {
        WindowGroup {
            ContentView(controller: controller)
                .frame(minWidth: 780, minHeight: 660)
        }
        .windowStyle(.titleBar)
    }
}
