import SwiftUI

@main
struct SensorSimulatorApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 640)
                #endif
        }
    }
}
