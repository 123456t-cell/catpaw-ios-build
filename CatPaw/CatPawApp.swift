import SwiftUI

@main
struct CatPawApp: App {
    @StateObject private var model = ShellModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}
