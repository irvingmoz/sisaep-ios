import SwiftUI

struct RootView: View {
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        Group {
            if !auth.configurationIsValid {
                ConfigurationView()
            } else if auth.isRestoring {
                ProgressView("Restaurando sesión…")
            } else if auth.email != nil {
                MainTabView()
            } else {
                AuthenticationView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: auth.email)
    }
}

private struct ConfigurationView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Falta configurar SISAEP", systemImage: "slider.horizontal.3")
        } description: {
            Text("En Xcode define SISAEP_SUPABASE_HOST y SISAEP_SUPABASE_PUBLISHABLE_KEY para el esquema de desarrollo.")
        }
    }
}
