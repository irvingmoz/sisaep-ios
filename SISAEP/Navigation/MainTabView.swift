import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var auth: AuthStore
    var body: some View {
        TabView {
            NavigationStack { HomeView() }
                .tabItem { Label("Inicio", systemImage: "house") }
            NavigationStack { PlaceholderModuleView(title: "Calendario", detail: "Calendario escolar IPN") }
                .tabItem { Label("Calendario", systemImage: "calendar") }
            NavigationStack { CampusAgendaView() }
                .tabItem { Label("Agenda", systemImage: "clock") }
            NavigationStack { CampusCoursesView() }
                .tabItem { Label("Clases", systemImage: "books.vertical") }
            NavigationStack { FeatureDirectoryView() }
                .tabItem { Label("Más", systemImage: "square.grid.2x2") }
        }
        .task(id: auth.email) { await auth.refreshProfile() }
    }
}

private struct HomeView: View {
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SISAEP").font(.largeTitle.bold())
                    Text(auth.email ?? "Cuenta")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            Section("Accesos") {
                if auth.isStudent {
                    NavigationLink {
                        StudentSubjectsView()
                    } label: {
                        Label("Inscribir materias", systemImage: "person.badge.plus")
                    }
                }
                NavigationLink {
                    FeatureDirectoryView()
                } label: {
                    Label("Campus y herramientas", systemImage: "square.grid.2x2")
                }
            }
            Section {
                Button(role: .destructive) { Task { await auth.signOut() } } label: {
                    Label("Cerrar sesión", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .navigationTitle("Inicio")
    }
}

private struct PlaceholderModuleView: View {
    let title: String
    let detail: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "hammer")
        } description: {
            Text("\(detail). Este módulo está en la cola de portabilidad desde Android.")
        }
        .navigationTitle(title)
    }
}
