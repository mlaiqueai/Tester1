import SwiftUI

@main
struct CallScribeApp: App {
    @State private var library = CallLibrary.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(library)
        }
    }
}
