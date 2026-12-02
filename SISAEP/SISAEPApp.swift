import SwiftUI

@main
struct SISAEPApp: App {
    @StateObject private var auth = AuthStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .tint(Color(red: 0.15, green: 0.38, blue: 0.31))
        }
    }
}
