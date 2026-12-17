import SwiftUI

@main
struct FrameStepperApp: App {
    init() {
        TempStore.removeAll()   // clear leftover copies from last time
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
