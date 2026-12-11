import Foundation
import Combine
import Supabase

struct GroupBlock: Decodable {
    let dia: Int
    let horaInicio: String
    let horaFin: String

    enum CodingKeys: String, CodingKey {
        case dia
        case horaInicio = "hora_inicio"
        case horaFin = "hora_fin"
    }
}

struct CampusProfile: Decodable {
    let tipo: Int?
    let operador: Bool?

    enum CodingKeys: String, CodingKey {
        case tipo = "id_tipo_usuario"
        case operador
    }
}

struct AvailableGroup: Decodable, Identifiable {
    let id: String
    let nombre: String
    let secuencia: String
    let periodo: String
    let codigoMateria: String
    let versionID: String
    let libre: Bool
    let bloques: [GroupBlock]?
    var inscrita: Bool

    enum CodingKeys: String, CodingKey {
        case id, nombre, secuencia, periodo, libre, inscrita, bloques
        case codigoMateria = "codigo_materia"
        case versionID = "version_id"
    }
}

struct CampusCourse: Decodable, Identifiable {
    let id: String
    let nombre: String
    let secuencia: String
    let periodo: String
    let chat: String
    let esProfesor: Bool
    let grupoID: String?

    enum CodingKeys: String, CodingKey {
        case id, nombre, secuencia, periodo, chat
        case esProfesor = "es_profesor"
        case grupoID = "grupo_id"
    }
}

struct CampusTask: Decodable, Identifiable {
    let id: String
    let titulo: String
    let curso: String
    let cursoNombre: String
    let secuencia: String
    let periodo: String
    let venceEn: String?
    let entregada: Bool
    let esProfesor: Bool
    let estado: String

    enum CodingKeys: String, CodingKey {
        case id, titulo, curso, secuencia, periodo, entregada, estado
        case cursoNombre = "curso_nombre"
        case venceEn = "vence_en"
        case esProfesor = "es_profesor"
    }
}

struct CampusPost: Decodable, Identifiable {
    let id: String
    let tipo: String
    let titulo: String
    let contenido: String
    let nombre: String
    let creadoEn: String
    let venceEn: String?
    let archivo: UUID?

    enum CodingKeys: String, CodingKey {
        case id, tipo, titulo, contenido, nombre, archivo
        case creadoEn = "creado_en"
        case venceEn = "vence_en"
    }
}

@MainActor
final class AuthStore: ObservableObject {
    @Published private(set) var email: String?
    @Published private(set) var currentUserID: UUID?
    @Published private(set) var isStudent = false
    @Published private(set) var isTeacher = false
    @Published private(set) var isOperator = false
    @Published private(set) var canPublishNotices = false
    private var authUpdates: Task<Void, Never>?
    @Published private(set) var isRestoring = true
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?
    @Published var successMessage: String?

    let client: SupabaseClient?
    let configurationIsValid: Bool
    private var openedCampusSessionID: String?
    private let authBaseURL: URL?
    private let publicKey: String
    private let http: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    init(bundle: Bundle = .main) {
        let rawURL = bundle.object(forInfoDictionaryKey: "SUPABASE_URL") as? String ?? ""
        let rawKey = bundle.object(forInfoDictionaryKey: "SUPABASE_PUBLISHABLE_KEY") as? String ?? ""
        let url = URL(string: rawURL)
        let validURL = url?.scheme == "https" && url?.host?.hasSuffix(".supabase.co") == true
        let jwtParts = rawKey.split(separator: ".")
        let claims: [String: Any]? = jwtParts.count == 3
            ? Data(base64URL: String(jwtParts[1])).flatMap {
                (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
            } : nil
        let validKey = rawKey.hasPrefix("sb_publishable_") || claims?["role"] as? String == "anon"
        configurationIsValid = validURL && validKey
        authBaseURL = configurationIsValid ? url : nil
        publicKey = rawKey
        client = authBaseURL.map { SupabaseClient(supabaseURL: $0, supabaseKey: rawKey) }

        guard configurationIsValid else {
            isRestoring = false
            return
        }
        authUpdates = Task { [weak self, client] in
            guard let client else { return }
            for await (event, session) in await client.auth.authStateChanges {
                guard !Task.isCancelled else { return }
                if event == .signedOut {
                    self?.email = nil
                    self?.currentUserID = nil
                    self?.openedCampusSessionID = nil
                    self?.isStudent = false
                    self?.isTeacher = false
                    self?.isOperator = false
                    self?.canPublishNotices = false
                } else if event == .tokenRefreshed {
                    self?.currentUserID = session?.user.id
                    self?.email = session?.user.email
                }
            }
        }
        Task { await restoreSession() }
    }

    deinit { authUpdates?.cancel() }

    func refreshProfile() async {
        do {
            let profile: CampusProfile = try await campusGET("/api/me")
            isStudent = email != nil && profile.tipo == 1
            isTeacher = email != nil && profile.tipo == 2
            isOperator = email != nil && profile.operador == true
            canPublishNotices = email != nil && (profile.tipo == 3 || profile.tipo == 4)
        } catch {
            isStudent = false
            isTeacher = false
            isOperator = false
            canPublishNotices = false
        }
    }

    private func restoreSession() async {
        defer { isRestoring = false }
        guard let client else { return }
        do {
            let session = try await client.auth.session
            currentUserID = session.user.id
            email = session.user.email
        } catch {
            currentUserID = nil
            email = nil
        }
    }

    func signIn(email: String, password: String) async {
        guard let client else { return }
        isWorking = true
        errorMessage = nil
        successMessage = nil
        defer { isWorking = false }
        do {
            try await client.auth.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), password: password)
            let session = try await client.auth.session
            currentUserID = session.user.id
            self.email = session.user.email
            openedCampusSessionID = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        guard let client else { return }
        isWorking = true
        defer { isWorking = false }
        defer {
            email = nil
            currentUserID = nil
            isStudent = false
            isTeacher = false
            isOperator = false
            canPublishNotices = false
            openedCampusSessionID = nil
            errorMessage = nil
        }
        if openedCampusSessionID != nil {
            let _: [String: Bool]? = try? await campusRequest("/api/session/close", method: "POST")
        }
        try? await client.auth.signOut(scope: .local)
    }

    func requestRecovery(email: String) async {
        guard let client else { return }
        isWorking = true
        errorMessage = nil
        successMessage = nil
        defer { isWorking = false }
        do {
            try await client.auth.resetPasswordForEmail(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            successMessage = "Si la cuenta existe, recibirás un código de recuperación en su correo."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func completeRecovery(email: String, code: String, newPassword: String, confirmation: String) async {
        guard authBaseURL != nil else { return }
        let cleanPassword = newPassword
        guard (8...20).contains(cleanPassword.count) else {
            errorMessage = "La contraseña debe tener entre 8 y 20 caracteres."
            return
        }
        guard cleanPassword == confirmation else {
            errorMessage = "Las contraseñas no coinciden."
            return
        }
        isWorking = true
        errorMessage = nil
        successMessage = nil
        defer { isWorking = false }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let otp = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard otp.range(of: #"^[0-9]{6,10}$"#, options: .regularExpression) != nil else {
            errorMessage = "Escribe el código de recuperación recibido."
            return
        }
        do {
            let verification = try await recoveryRequest("verify", method: "POST", body: [
                "email": address, "token": otp, "type": "recovery"
            ])
            guard let token = verification["access_token"] as? String, !token.isEmpty,
                  let user = verification["user"] as? [String: Any],
                  (user["email"] as? String)?.lowercased() == address else {
                throw CampusAPIError.invalidSession
            }
            do {
                _ = try await recoveryRequest("user", method: "PUT", body: ["password": cleanPassword], token: token)
            } catch {
                _ = try? await recoveryRequest("logout?scope=local", method: "POST", body: [:], token: token)
                throw error
            }
            _ = try? await recoveryRequest("logout?scope=local", method: "POST", body: [:], token: token)
            successMessage = "Contraseña actualizada. Ya puedes iniciar sesión."
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recoveryRequest(_ path: String, method: String, body: [String: String], token: String? = nil) async throws -> [String: Any] {
        guard let base = authBaseURL, let url = URL(string: base.absoluteString + "/auth/v1/" + path) else {
            throw AppError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(publicKey, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await http.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw CampusAPIError.invalidResponse }
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            let code = payload["error_code"] as? String ?? payload["code"] as? String
            let message = code == "same_password" ? "Elige una contraseña distinta y solicita un código nuevo."
                : method == "PUT" ? "No se pudo cambiar la contraseña. Solicita un código nuevo."
                : "No se pudo validar el código de recuperación."
            throw CampusAPIError.http(status, message)
        }
        return payload
    }

    func availableGroups() async throws -> [AvailableGroup] {
        guard let client else { throw AppError.notConfigured }
        return try await client
            .rpc("sisaep_grupos_para_alta")
            .execute()
            .value
    }

    func enroll(_ group: AvailableGroup) async throws -> String {
        guard let client else { throw AppError.notConfigured }
        guard isStudent else { throw AppError.studentRequired }
        let _: CampusProfile = try await campusGET("/api/me")
        let result: String = try await client
            .rpc("sisaep_alta_materia_alumno", params: [
                "p_grupo": group.id,
                "p_version": group.versionID
            ])
            .execute()
            .value
        return result
    }

    func campusGET<Response: Decodable>(_ path: String, as type: Response.Type = Response.self) async throws -> Response {
        try await campusRequest(path, method: "GET")
    }

    func campusPOST<Payload: Encodable, Response: Decodable>(
        _ path: String, body: Payload, as type: Response.Type = Response.self
    ) async throws -> Response {
        try await campusRequest(path, method: "POST", body: JSONEncoder().encode(body))
    }

    private func campusRequest<Response: Decodable>(_ path: String, method: String, body: Data? = nil) async throws -> Response {
        let data = try await campusData(path, method: method, body: body)
        return try JSONDecoder().decode(Response.self, from: data.isEmpty ? Data("{}".utf8) : data)
    }

    func campusData(
        _ path: String, method: String = "GET", body: Data? = nil,
        contentType: String = "application/json", idempotencyKey: UUID? = nil, expectedOwner: UUID? = nil
    ) async throws -> Data {
        guard let client, let rawBase = authBaseURL,
              let baseURL = URL(string: rawBase.absoluteString + "/functions/v1/sisaep-campus") else {
            throw AppError.notConfigured
        }
        let session = try await client.auth.session
        if let expectedOwner, session.user.id != expectedOwner { throw CampusAPIError.accountChanged }
        let tokenParts = session.accessToken.split(separator: ".")
        guard tokenParts.count == 3,
              let claimsData = Data(base64URL: String(tokenParts[1])),
              let claims = try JSONSerialization.jsonObject(with: claimsData) as? [String: Any],
              let subject = claims["sub"] as? String,
              subject.lowercased() == session.user.id.uuidString.lowercased(),
              let sessionID = claims["session_id"] as? String, !sessionID.isEmpty else {
            throw CampusAPIError.invalidSession
        }

        if openedCampusSessionID != sessionID {
            guard let startURL = URL(string: baseURL.absoluteString + "/api/session/start") else { throw CampusAPIError.invalidURL }
            var start = URLRequest(url: startURL)
            start.httpMethod = "POST"
            start.httpBody = Data("{}".utf8)
            start.setValue("application/json", forHTTPHeaderField: "Content-Type")
            start.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
            start.setValue(sessionID, forHTTPHeaderField: "X-Campus-Session")
            start.setValue(publicKey, forHTTPHeaderField: "apikey")
            let (_, startResponse) = try await http.data(for: start)
            guard let startHTTP = startResponse as? HTTPURLResponse,
                  (200..<300).contains(startHTTP.statusCode) else {
                throw CampusAPIError.sessionStart
            }
            openedCampusSessionID = sessionID
        }

        guard let url = URL(string: baseURL.absoluteString + path) else { throw CampusAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if method == "POST" {
            request.httpBody = body ?? Data("{}".utf8)
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            if let idempotencyKey {
                request.setValue(idempotencyKey.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key")
            }
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(sessionID, forHTTPHeaderField: "X-Campus-Session")
        request.setValue(publicKey, forHTTPHeaderField: "apikey")
        let (data, response) = try await http.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CampusAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { openedCampusSessionID = nil }
            throw CampusAPIError.http(http.statusCode, Self.serverMessage(data) ?? "Campus rechazó la consulta.")
        }
        let current = try await client.auth.session
        guard current.user.id == session.user.id else { throw CampusAPIError.accountChanged }
        return data
    }

    func backend<Response: Decodable>(
        _ path: String, method: String = "GET", body: Data? = nil,
        authenticated: Bool = true, query: [URLQueryItem] = [], contentType: String = "application/json", expectedOwner: UUID? = nil
    ) async throws -> Response {
        guard let base = authBaseURL, let client,
              var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw AppError.notConfigured
        }
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        guard let url = parts.url else { throw CampusAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let session = authenticated ? try await client.auth.session : nil
        if let expectedOwner, session?.user.id != expectedOwner { throw CampusAPIError.accountChanged }
        if let session {
            request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await http.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw CampusAPIError.invalidResponse }
        guard (200..<300).contains(status) else {
            let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = fields?["error_code"] as? String ?? fields?["code"] as? String ?? fields?["codigo"] as? String
            let message: String
            switch code {
            case "email_address_not_authorized": message = "El servidor de correo no tiene habilitado el envío a esta dirección."
            case "over_email_send_rate_limit": message = "Espera antes de solicitar otro código."
            case "otp_expired": message = "El código venció o ya fue usado. Solicita otro."
            case "user_already_exists": message = "Este correo ya tiene una cuenta. Actualiza el estado o inicia sesión."
            case "SOLICITUD_CAMBIO": message = "La solicitud cambió. Actualiza su estado antes de corregirla."
            default: message = Self.serverMessage(data) ?? "El servidor rechazó la operación."
            }
            throw CampusAPIError.http(status, message)
        }
        if let session {
            let current = try await client.auth.session
            guard current.user.id == session.user.id else { throw CampusAPIError.accountChanged }
        }
        return try JSONDecoder().decode(Response.self, from: data.isEmpty ? Data("{}".utf8) : data)
    }

    func rpc<Payload: Encodable, Response: Decodable>(
        _ name: String, body: Payload, authenticated: Bool = true, expectedOwner: UUID? = nil
    ) async throws -> Response {
        try await backend("/rest/v1/rpc/" + name, method: "POST", body: JSONEncoder().encode(body), authenticated: authenticated, expectedOwner: expectedOwner)
    }

    func registrationSchools() async throws -> [RegistrationSchool] {
        try await rpc("sisaep_catalogo_escuelas", body: [String: String](), authenticated: false)
    }

    func ownRegistration(_ receipt: RegistrationReceipt) async throws -> OwnRegistration? {
        try await rpc("sisaep_solicitud_propia", body: receipt, authenticated: false)
    }

    func activationStatus(_ receipt: RegistrationReceipt) async throws -> ActivationStatus? {
        let states: [ActivationStatus] = try await rpc("sisaep_estado_activacion", body: receipt, authenticated: false)
        return states.first
    }

    func registrationWidget() async throws -> URL? {
        let config: RegistrationChallenge = try await backend(
            "/functions/v1/sisaep-prerregistro/configuracion", authenticated: false
        )
        return try config.url()
    }

    func submitRegistration(_ form: RegistrationForm, receipt: RegistrationReceipt, version: Int?, challenge: String?) async throws {
        let submission = RegistrationSubmission(p_id: receipt.p_id, p_token: receipt.p_token,
                                                p_solicitud: form, p_version: version, desafio: challenge)
        if challenge != nil {
            let created: RegistrationID = try await backend("/functions/v1/sisaep-prerregistro/solicitudes",
                method: "POST", body: JSONEncoder().encode(submission), authenticated: false)
            guard created.id.lowercased() == receipt.p_id else { throw CampusAPIError.invalidResponse }
        } else if version != nil {
            let _: OwnRegistration = try await rpc("sisaep_corregir_solicitud", body: submission, authenticated: false)
        } else {
            let rows: [RegistrationID] = try await rpc("sisaep_crear_solicitud", body: submission, authenticated: false)
            guard rows.first?.id.lowercased() == receipt.p_id else { throw CampusAPIError.invalidResponse }
        }
    }

    func createApprovedAccount(_ application: OwnRegistration, password: String) async throws {
        guard application.estado == "Aceptado" else { throw RegistrationError("La solicitud aún requiere aprobación.") }
        struct Signup: Encodable {
            let email: String
            let password: String
            let data: [String: String]
        }
        let form = application.datos
        let signup = Signup(email: form.correo, password: password, data: [
            "nombre": form.nombre, "apellido_paterno": form.apellido_paterno,
            "apellido_materno": form.apellido_materno, "boleta_o_empleado": form.boleta_o_empleado,
            "curp": form.curp, "escuela_cct": form.escuela_id
        ])
        let _: EmptyResponse = try await backend("/auth/v1/signup", method: "POST", body: JSONEncoder().encode(signup), authenticated: false)
    }

    func confirmRegistration(_ application: OwnRegistration, code: String) async throws {
        let token = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard application.estado == "Aceptado",
              token.range(of: #"^[0-9]{6,10}$"#, options: .regularExpression) != nil else {
            throw RegistrationError("Escribe el código numérico completo.")
        }
        struct Confirmation: Decodable {
            struct User: Decodable { let email: String?; let email_confirmed_at: String? }
            let access_token: String?
            let user: User?
        }
        let values = ["email": application.datos.correo, "token": token, "type": "email"]
        let result: Confirmation = try await backend("/auth/v1/verify", method: "POST",
            body: JSONEncoder().encode(values), authenticated: false)
        if let accessToken = result.access_token {
            _ = try? await recoveryRequest("logout?scope=local", method: "POST", body: [:], token: accessToken)
        }
        guard result.user?.email_confirmed_at != nil,
              result.user?.email?.lowercased() == application.datos.correo.lowercased() else {
            throw RegistrationError("No se pudo confirmar el correo.")
        }
    }

    func resendRegistration(_ application: OwnRegistration) async throws {
        guard application.estado == "Aceptado" else { throw RegistrationError("La solicitud aún requiere aprobación.") }
        let values = ["type": "signup", "email": application.datos.correo]
        let _: EmptyResponse = try await backend("/auth/v1/resend", method: "POST",
            body: JSONEncoder().encode(values), authenticated: false)
    }

    func currentAccountID() async throws -> String {
        guard let client else { throw AppError.notConfigured }
        return try await client.auth.session.user.id.uuidString.lowercased()
    }

    private static func serverMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["message"] as? String ?? json["mensaje"] as? String ?? json["error"] as? String
    }
}

struct EmptyResponse: Decodable {}

enum AppError: LocalizedError {
    case notConfigured
    case studentRequired

    var errorDescription: String? {
        switch self {
        case .studentRequired:
            return "El alta autónoma de materias está disponible para cuentas de alumno."
        case .notConfigured:
            return "Configura la URL y la llave pública de Supabase en los ajustes de compilación de Xcode."
        }
    }
}

enum CampusAPIError: LocalizedError {
    case invalidSession
    case sessionStart
    case invalidURL
    case invalidResponse
    case accountChanged
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidSession: return "La sesión no contiene un identificador válido para Campus. Vuelve a iniciar sesión."
        case .sessionStart: return "No se pudo iniciar una sesión segura en Campus."
        case .invalidURL: return "La ruta de Campus no es válida."
        case .invalidResponse: return "Campus devolvió una respuesta no válida."
        case .accountChanged: return "La cuenta cambió durante la consulta. Vuelve a cargar esta pantalla."
        case let .http(_, message): return message
        }
    }
}

private extension Data {
    init?(base64URL value: String) {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        self.init(base64Encoded: base64)
    }
}


private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
