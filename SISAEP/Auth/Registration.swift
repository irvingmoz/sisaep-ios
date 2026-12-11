import SwiftUI
import Security
import WebKit

struct RegistrationReceipt: Codable {
    let p_id: String
    let p_token: String

    init() {
        p_id = UUID().uuidString.lowercased()
        p_token = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    private static let key = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.sisaep.ios.registration",
        kSecAttrAccount as String: "receipt"
    ] as [String: Any]

    static func load() -> Self? {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        var item = Self.key
        item[kSecValueData as String] = try JSONEncoder().encode(self)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw RegistrationError("No se pudo guardar el comprobante en este dispositivo.")
        }
    }
}

struct RegistrationSchool: Decodable, Identifiable {
    let id: String
    let nombre: String
    let siglas: String?
}

struct RegistrationForm: Codable {
    var nombre = ""
    var apellido_paterno = ""
    var apellido_materno = ""
    var boleta_o_empleado = ""
    var correo = ""
    var curp = ""
    var escuela_id = ""

    var valid: Bool {
        [nombre, apellido_paterno, apellido_materno, boleta_o_empleado, correo, curp, escuela_id]
            .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 254 }
            && correo.contains("@") && curp.trimmingCharacters(in: .whitespacesAndNewlines).count == 18
    }

    var normalized: Self {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Self(nombre: trim(nombre), apellido_paterno: trim(apellido_paterno),
                    apellido_materno: trim(apellido_materno), boleta_o_empleado: trim(boleta_o_empleado),
                    correo: trim(correo).lowercased(), curp: trim(curp).uppercased(), escuela_id: escuela_id)
    }
}

struct OwnRegistration: Decodable {
    let estado: String
    let version: Int
    let datos: RegistrationForm
}

struct ActivationStatus: Decodable {
    let estado: String
    let cuenta: String?
}

struct RegistrationSubmission: Encodable {
    let p_id: String
    let p_token: String
    let p_solicitud: RegistrationForm
    let p_version: Int?
    let desafio: String?
}

struct RegistrationID: Decodable { let id: String }

struct RegistrationChallenge: Decodable {
    let activo: Bool
    let widget: String?
    let clave_publica: String?

    func url() throws -> URL? {
        guard activo else { return nil }
        guard let widget, let clave_publica,
              clave_publica.range(of: #"^[a-zA-Z0-9_-]{10,120}$"#, options: .regularExpression) != nil,
              var parts = URLComponents(string: widget), parts.scheme == "https", parts.host != nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw RegistrationError("La verificación del prerregistro no está disponible.")
        }
        parts.queryItems = [URLQueryItem(name: "sitekey", value: clave_publica)]
        return parts.url
    }
}

struct RegistrationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct RegistrationView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var receipt = RegistrationReceipt.load()
    @State private var schools: [RegistrationSchool] = []
    @State private var form = RegistrationForm()
    @State private var application: OwnRegistration?
    @State private var status: ActivationStatus?
    @State private var busy = false
    @State private var loaded = false
    @State private var editing = false
    @State private var error: String?
    @State private var notice: String?
    @State private var widget: Widget?
    @State private var password = ""
    @State private var confirmation = ""
    @State private var code = ""
    @State private var nextResend = Date.distantPast

    private struct Widget: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Form {
            if !loaded && busy {
                ProgressView("Consultando solicitud…")
            }
            if let state = status?.estado ?? application?.estado {
                Section("Solicitud") {
                    LabeledContent("Estado", value: state)
                    if let email = application?.datos.correo {
                        LabeledContent("Correo", value: email)
                    }
                    if !editing && ["Pendiente", "Rechazado"].contains(state), let application {
                        Button("Corregir solicitud") {
                            form = application.datos
                            editing = true
                        }
                    }
                }
                if state == "Aceptado", let application {
                    activation(for: application)
                }
            }
            if loaded && (editing || (application == nil && status == nil)) {
                Section(editing ? "Actualizar datos" : "Prerregistro") {
                    TextField("Nombre", text: $form.nombre)
                    TextField("Apellido paterno", text: $form.apellido_paterno)
                    TextField("Apellido materno", text: $form.apellido_materno)
                    TextField("Boleta o número de empleado", text: $form.boleta_o_empleado)
                        .textInputAutocapitalization(.characters)
                    TextField("CURP", text: $form.curp)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Correo", text: $form.correo).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Plantel", selection: $form.escuela_id) {
                        Text("Selecciona tu plantel").tag("")
                        ForEach(schools) { Text($0.siglas ?? $0.nombre).tag($0.id) }
                    }
                    Button(editing ? "Enviar corrección" : "Enviar solicitud") {
                        run {
                            if let url = try await auth.registrationWidget() {
                                widget = Widget(url: url)
                            } else {
                                try await submit(challenge: nil)
                            }
                        }
                    }
                    .disabled(busy || !form.valid)
                    if editing { Button("Cancelar edición") { editing = false } }
                }
            }
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Prerregistro")
        .toolbar {
            Button("Actualizar", systemImage: "arrow.clockwise") { run { try await refresh() } }
                .disabled(busy)
        }
        .task { await perform { try await refresh() } }
        .sheet(item: $widget) { challenge in
            NavigationStack {
                ChallengeView(url: challenge.url) { token in
                    widget = nil
                    run { try await submit(challenge: token) }
                }
                .navigationTitle("Verifica tu solicitud")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancelar") { widget = nil } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func activation(for application: OwnRegistration) -> some View {
        switch status?.cuenta {
        case "CONFIRMADA":
            Section { Text("Tu correo ya está confirmado. Puedes iniciar sesión.") }
        case "SIN_CUENTA":
            Section("Activar mi cuenta") {
                SecureField("Nueva contraseña", text: $password)
                    .textContentType(.newPassword)
                SecureField("Confirmar contraseña", text: $confirmation)
                    .textContentType(.newPassword)
                Button("Enviar código") {
                    run {
                        defer { password = ""; confirmation = "" }
                        guard (8...20).contains(password.count), password == confirmation else {
                            throw RegistrationError("Usa entre 8 y 20 caracteres y confirma la misma contraseña.")
                        }
                        try await auth.createApprovedAccount(application, password: password)
                        nextResend = Date().addingTimeInterval(60)
                        try await refresh()
                    }
                }
                .disabled(busy || password.isEmpty || confirmation.isEmpty)
            }
        case "POR_CONFIRMAR":
            Section("Confirmar correo") {
                TextField("Código del correo", text: $code)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                Button("Confirmar código") {
                    run {
                        try await auth.confirmRegistration(application, code: code)
                        code = ""
                        try await refresh()
                    }
                }
                .disabled(busy || code.isEmpty)
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let remaining = max(0, Int(ceil(nextResend.timeIntervalSince(timeline.date))))
                    Button(remaining == 0 ? "Reenviar código" : "Reenviar en \(remaining) s") {
                        run {
                            try await auth.resendRegistration(application)
                            nextResend = Date().addingTimeInterval(60)
                            notice = "Revisa tu correo para obtener el código más reciente."
                        }
                    }
                    .disabled(busy || remaining > 0)
                }
            }
        default:
            Section { Text("Actualiza el estado para consultar la activación.") }
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        Task { await perform(operation) }
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func refresh() async throws {
        if let receipt {
            let own = try await auth.ownRegistration(receipt)
            application = own
            status = own == nil ? nil : try await auth.activationStatus(receipt)
        }
        if schools.isEmpty && status?.estado != "Aceptado" {
            schools = try await auth.registrationSchools()
        }
        loaded = true
    }

    private func submit(challenge: String?) async throws {
        let proof: RegistrationReceipt
        if let receipt {
            proof = receipt
        } else {
            proof = RegistrationReceipt()
            try proof.save()
            receipt = proof
        }
        try await auth.submitRegistration(form.normalized, receipt: proof,
                                          version: editing ? application?.version : nil, challenge: challenge)
        editing = false
        notice = "Solicitud enviada. Consulta aquí el resultado de la revisión."
        try await refresh()
    }
}

private struct ChallengeView: UIViewRepresentable {
    let url: URL
    let complete: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(url: url, complete: complete) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.poll?.cancel()
        uiView.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let url: URL
        let complete: (String) -> Void
        var poll: Task<Void, Never>?

        init(url: URL, complete: @escaping (String) -> Void) {
            self.url = url
            self.complete = complete
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let destination = action.request.url, let frame = action.targetFrame else { return .cancel }
            if frame.isMainFrame { return destination == url ? .allow : .cancel }
            return destination.scheme == "about" ||
                (destination.scheme == "https" && destination.host == "challenges.cloudflare.com") ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            poll?.cancel()
            poll = Task { [weak self, weak webView] in
                while !Task.isCancelled, let self, let webView, webView.url == self.url {
                    if let token = (try? await webView.evaluateJavaScript("window.pruebaSisaep?.() ?? null")) as? String,
                       (1...2048).contains(token.count), webView.url == self.url, !Task.isCancelled {
                        self.complete(token)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
    }
}
