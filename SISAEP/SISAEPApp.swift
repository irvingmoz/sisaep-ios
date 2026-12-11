import SwiftUI

@main
struct SISAEPApp: App {
    @StateObject private var auth = AuthStore()
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .preferredColorScheme(appearance == "dark" ? .dark : (appearance == "light" ? .light : nil))
                .tint(Color(red: 0.15, green: 0.38, blue: 0.31))
        }
    }
}
