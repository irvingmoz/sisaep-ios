import Foundation
import Combine
import Supabase

struct AvailableGroup: Decodable, Identifiable {
    let id: String
    let nombre: String
    let secuencia: String
    let periodo: String
    let codigoMateria: String
    let versionID: String
    let libre: Bool
    var inscrita: Bool

    enum CodingKeys: String, CodingKey {
        case id, nombre, secuencia, periodo, libre, inscrita
        case codigoMateria = "codigo_materia"
        case versionID = "version_id"
    }
}

struct CampusCourse: Decodable, Identifiable {
    let id: String
    let nombre: String
    let secuencia: String
    let periodo: String
    let profesor: String
    let chat: String
    let esProfesor: Bool
    let grupoID: String?

    enum CodingKeys: String, CodingKey {
        case id, nombre, secuencia, periodo, profesor, chat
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

    enum CodingKeys: String, CodingKey {
        case id, tipo, titulo, contenido, nombre
        case creadoEn = "creado_en"
        case venceEn = "vence_en"
    }
}

@MainActor
final class AuthStore: ObservableObject {
    @Published private(set) var email: String?
    @Published private(set) var isRestoring = true
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?
    @Published var successMessage: String?

    let client: SupabaseClient?
    let configurationIsValid: Bool
    private var openedCampusSessionID: String?

    init(bundle: Bundle = .main) {
        let rawURL = bundle.object(forInfoDictionaryKey: "SUPABASE_URL") as? String ?? ""
        let rawKey = bundle.object(forInfoDictionaryKey: "SUPABASE_PUBLISHABLE_KEY") as? String ?? ""
        let url = URL(string: rawURL)
        let validURL = url?.scheme == "https" && url?.host?.hasSuffix(".supabase.co") == true
        let validKey = !rawKey.isEmpty && !rawKey.contains("$(") && !rawKey.localizedCaseInsensitiveContains("service_role")
        let isValid = validURL && validKey
        configurationIsValid = isValid
        client = isValid ? SupabaseClient(supabaseURL: url!, supabaseKey: rawKey) : nil

        guard configurationIsValid else {
            isRestoring = false
            return
        }
        Task { await restoreSession() }
    }

    private func restoreSession() async {
        defer { isRestoring = false }
        guard let client else { return }
        do {
            let session = try await client.auth.session
            email = session.user.email
        } catch {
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
        do {
            try await client.auth.signOut()
            email = nil
            openedCampusSessionID = nil
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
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
        guard let client else { return }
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
        do {
            try await client.auth.verifyOTP(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                token: code.trimmingCharacters(in: .whitespacesAndNewlines),
                type: .recovery
            )
            try await client.auth.update(user: UserAttributes(password: cleanPassword))
            try? await client.auth.signOut()
            self.email = nil
            successMessage = "Contraseña actualizada. Ya puedes iniciar sesión."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func availableGroups() async throws -> [AvailableGroup] {
        guard let client else { throw AppError.notConfigured }
        return try await client.database
            .rpc("sisaep_grupos_para_alta")
            .execute()
            .value
    }

    func enroll(_ group: AvailableGroup) async throws -> String {
        guard let client else { throw AppError.notConfigured }
        let result: String = try await client.database
            .rpc("sisaep_alta_materia_alumno", params: [
                "p_grupo": group.id,
                "p_version": group.versionID
            ])
            .execute()
            .value
        return result
    }

    func campusGET<Response: Decodable>(_ path: String, as type: Response.Type = Response.self) async throws -> Response {
        guard let client,
              let rawBase = Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String,
              let baseURL = URL(string: rawBase.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/functions/v1/sisaep-campus") else {
            throw AppError.notConfigured
        }
        let session = try await client.auth.session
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
            start.setValue(session.accessToken, forHTTPHeaderField: "Authorization")
            start.setValue(sessionID, forHTTPHeaderField: "X-Campus-Session")
            start.setValue((Bundle.main.object(forInfoDictionaryKey: "SUPABASE_PUBLISHABLE_KEY") as? String) ?? "", forHTTPHeaderField: "apikey")
            let (_, startResponse) = try await URLSession.shared.data(for: start)
            guard let startHTTP = startResponse as? HTTPURLResponse,
                  (200..<300).contains(startHTTP.statusCode) else {
                throw CampusAPIError.sessionStart
            }
            openedCampusSessionID = sessionID
        }

        guard let url = URL(string: baseURL.absoluteString + path) else { throw CampusAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(session.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(sessionID, forHTTPHeaderField: "X-Campus-Session")
        request.setValue((Bundle.main.object(forInfoDictionaryKey: "SUPABASE_PUBLISHABLE_KEY") as? String) ?? "", forHTTPHeaderField: "apikey")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CampusAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw CampusAPIError.http(http.statusCode, Self.serverMessage(data) ?? "Campus rechazó la consulta.")
        }
        let current = try await client.auth.session
        guard current.user.id == session.user.id else { throw CampusAPIError.accountChanged }
        let decoder = JSONDecoder()
        return try decoder.decode(Response.self, from: data)
    }

    private static func serverMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["message"] as? String ?? json["error"] as? String
    }
}

enum AppError: LocalizedError {
    case notConfigured

    var errorDescription: String? {
        switch self {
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
