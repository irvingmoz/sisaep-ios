import SwiftUI

struct SchoolNotice: Decodable, Identifiable {
    let id: UUID
    let titulo: String
    let mensaje: String
    let tipo_aviso: String?
    let fecha_expiracion: String?
}

struct NoticeFeedView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var notices: [SchoolNotice] = []
    @State private var adding = false
    @State private var busy = true
    @State private var error: String?

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if !busy && error == nil && notices.isEmpty { Text("Sin noticias recientes").foregroundStyle(.secondary) }
            ForEach(notices) { notice in
                NavigationLink {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let type = notice.tipo_aviso { Text(type.capitalized).font(.subheadline) }
                            Text(notice.mensaje).textSelection(.enabled)
                            if let expires = notice.fecha_expiracion {
                                Text("Vigente hasta " + SchoolDate.display(expires)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    .navigationTitle(notice.titulo)
                } label: {
                    VStack(alignment: .leading) {
                        Text(notice.titulo).font(.headline)
                        Text(notice.mensaje).lineLimit(2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Noticias y avisos")
        .toolbar {
            if auth.canPublishNotices {
                Button("Publicar aviso", systemImage: "plus") { adding = true }
            }
        }
        .sheet(isPresented: $adding) { PublishNoticeView { await load() } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let _: CampusProfile = try await auth.campusGET("/api/me")
            notices = try await auth.rpc("sisaep_noticias_recientes", body: [String: String]())
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

struct AccountProfile: Decodable {
    let nombre: String
    let apellido_paterno: String
    let apellido_materno: String
    let escuela_cct: String
    let boleta_o_empleado: String
    let correo: String
    let id_tipo_usuario: Int
}

struct AccountSession: Decodable, Identifiable {
    let id: UUID
    let agente: String?
    let ultima_actividad: String
    let cerrada_en: String?
    let actual: Bool
}

struct AccountView: View {
    @EnvironmentObject private var auth: AuthStore
    @AppStorage("appearance") private var appearance = "system"
    @State private var profile: AccountProfile?
    @State private var sessions: [AccountSession] = []
    @State private var busy = false
    @State private var error: String?
    @State private var confirmation = false
    @State private var changingPassword = false

    var body: some View {
        Form {
            Section("Perfil") {
                LabeledContent("Correo", value: profile?.correo ?? auth.email ?? "")
                if let profile {
                    LabeledContent("Nombre", value: [profile.nombre, profile.apellido_paterno, profile.apellido_materno].joined(separator: " "))
                    LabeledContent("Plantel", value: profile.escuela_cct)
                    LabeledContent("Boleta o número de empleado", value: profile.boleta_o_empleado)
                }
            }
            Section("Apariencia") {
                Picker("Tema", selection: $appearance) {
                    Text("Sistema").tag("system")
                    Text("Claro").tag("light")
                    Text("Oscuro").tag("dark")
                }
            }
            Section("Seguridad") {
                Button("Cambiar contraseña") { changingPassword = true }
                Button("Cerrar las otras sesiones", role: .destructive) { confirmation = true }
                    .disabled(busy || !sessions.contains { !$0.actual && $0.cerrada_en == nil })
                ForEach(sessions) { session in
                    VStack(alignment: .leading) {
                        Text(session.actual ? "Esta sesión" : (session.agente ?? "Otro dispositivo"))
                        Text(session.cerrada_en.map { "Terminó " + SchoolDate.display($0) }
                             ?? SchoolDate.display(session.ultima_actividad)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            Button("Cerrar sesión", role: .destructive) { Task { await auth.signOut() } }
                .disabled(busy || auth.isWorking)
        }
        .navigationTitle("Perfil y sesiones")
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $changingPassword) { ChangeAccountPasswordView() }
        .confirmationDialog("¿Cerrar todas las otras sesiones?", isPresented: $confirmation, titleVisibility: .visible) {
            Button("Cerrar otras sesiones", role: .destructive) { Task { await revoke() } }
        }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let owner = try await auth.currentAccountID()
            sessions = try await auth.campusGET("/api/account/sessions")
            let rows: [AccountProfile] = try await auth.backend("/rest/v1/sic_usuarios", query: [
                URLQueryItem(name: "id_usuario", value: "eq." + owner),
                URLQueryItem(name: "select", value: "nombre,apellido_paterno,apellido_materno,escuela_cct,boleta_o_empleado,correo,id_tipo_usuario")
            ])
            profile = rows.first
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func revoke() async {
        busy = true
        defer { busy = false }
        do {
            let _: EmptyResponse = try await auth.campusPOST("/api/account/revoke", body: [String: String]())
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct ChangeAccountPasswordView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var replacement = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var success = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                if success {
                    Label("Contraseña actualizada", systemImage: "checkmark.circle")
                } else {
                    SecureField("Contraseña actual", text: $current).textContentType(.password)
                    SecureField("Nueva contraseña", text: $replacement).textContentType(.newPassword)
                    SecureField("Confirmar contraseña", text: $confirmation).textContentType(.newPassword)
                    Button("Actualizar contraseña") { Task { await save() } }
                        .disabled(busy || current.isEmpty || !(8...20).contains(replacement.count) || replacement != confirmation)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Cambiar contraseña")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }

    private func save() async {
        busy = true
        error = nil
        defer { current = ""; replacement = ""; confirmation = ""; busy = false }
        do {
            let _: EmptyResponse = try await auth.campusPOST("/api/account/password",
                body: ["actual": current, "nueva": replacement, "confirmacion": confirmation])
            success = true
        } catch { self.error = error.localizedDescription }
    }
}

private struct PublishNoticeView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    let published: () async -> Void
    @State private var title = ""
    @State private var message = ""
    @State private var category = "informativo"
    @State private var hasExpiry = false
    @State private var expiration = Date().addingTimeInterval(3600)
    @State private var busy = false
    @State private var error: String?
    @State private var last: NoticeRequest?

    private struct NoticeRequest: Encodable {
        let p_id: UUID
        let p_aviso: [String: String]
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Título", text: $title)
                TextField("Contenido", text: $message, axis: .vertical)
                Picker("Tipo de aviso", selection: $category) {
                    ForEach(["informativo", "urgente", "evento", "mantenimiento"], id: \.self) {
                        Text($0.capitalized).tag($0)
                    }
                }
                Toggle("Caduca", isOn: $hasExpiry)
                if hasExpiry { DatePicker("Vigente hasta", selection: $expiration, in: Date()...) }
                Button("Publicar") { Task { await save() } }.disabled(busy || title.isEmpty || title.count > 50 || message.isEmpty || message.count > 20000)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Publicar aviso")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        var body = ["titulo": title, "mensaje": message, "tipo_aviso": category]
        if hasExpiry { body["fecha_expiracion"] = expiration.ISO8601Format() }
        let request = last.flatMap { $0.p_aviso == body ? $0 : nil } ?? NoticeRequest(p_id: UUID(), p_aviso: body)
        last = request
        do {
            let _: EmptyResponse = try await auth.rpc("sisaep_publicar_aviso_offline", body: request)
            await published()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
