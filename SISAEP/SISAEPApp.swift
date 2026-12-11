import SwiftUI

@main
struct SISAEPApp: App {
    @StateObject private var auth = AuthStore()
    @StateObject private var offline = OfflineActions()
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(offline)
                .task(id: auth.currentUserID) { await offline.monitor(auth: auth) }
                .preferredColorScheme(appearance == "dark" ? .dark : (appearance == "light" ? .light : nil))
                .tint(Color(red: 0.15, green: 0.38, blue: 0.31))
        }
    }
}
