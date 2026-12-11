import CryptoKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

private struct CertificateRemote: Decodable, Identifiable {
    let id: UUID
    let estado: String
    let revision: Int?
    let archivo_guardado: Bool?
    let vista_desactualizada: Bool?
    let materias: [Subject]?
    let comparacion: Comparison?
    let reversiones_disponibles: [UUID]?
    let cambios_solicitados: [Change]?
    let revision_documental: DocumentReview?

    struct Subject: Decodable {
        let clave: String
        let nombre: String
        let secuencia: String
        let estado: String
        let grupo_id: UUID?
        let incidencia: String?
    }

    struct Comparison: Decodable {
        struct Removal: Decodable, Identifiable {
            let grupo_id: UUID
            let nombre: String
            let secuencia: String
            let solicitud: Change?
            var id: UUID { grupo_id }
        }
        let posibles_bajas: [Removal]
    }

    struct Change: Decodable, Identifiable {
        let id: UUID
        let estado: String
        let tipo: String?
        let motivo: String?
    }

    struct DocumentReview: Decodable {
        let estado: String
        let motivo: String?
    }

    var route: String { "/functions/v1/sisaep-constancias/importaciones/" + id.uuidString.lowercased() }
    var canApply: Bool {
        estado == "LISTA" && (revision ?? 0) > 0 && vista_desactualizada != true &&
        materias.map { !$0.isEmpty && $0.allSatisfy { $0.estado == "RESUELTA" } } == true
    }
}

private struct CertificateDraft: Encodable {
    struct Subject: Encodable, Identifiable {
        var id = UUID()
        var clave = ""
        var nombre = ""
        var secuencia = ""

        enum CodingKeys: String, CodingKey { case clave, nombre, secuencia }
    }

    let fuente = "BORRADOR_OCR"
    let cotejo_catalogo = true
    var completa = false
    var boleta: String?
    var escuela_cct: String?
    var periodo_externo: String?
    var materias = [Subject()]
}

struct CertificatesView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var history: [UUID] = []
    @State private var importer = false
    @State private var file: SourceDocument?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button("Importar PDF o imagen", systemImage: "doc.badge.plus") { importer = true }
            }
            Section("Importaciones de este dispositivo") {
                if history.isEmpty { Text("Aún no hay importaciones").foregroundStyle(.secondary) }
                ForEach(history, id: \.self) { id in
                    NavigationLink {
                        CertificateReviewView(id: id)
                    } label: {
                        Label("Solicitud " + id.uuidString.prefix(8).lowercased(), systemImage: "doc.text")
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Constancias")
        .fileImporter(isPresented: $importer, allowedContentTypes: [.pdf, .jpeg, .png]) { result in
            do {
                file = try SourceDocument(url: result.get())
                error = nil
            } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $file, onDismiss: { Task { await loadHistory() } }) { source in
            CertificateDraftView(source: source) { id in
                try await addToHistory(id)
            }
        }
        .task { await loadHistory() }
    }

    private func loadHistory() async {
        do { history = try await savedHistory() }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func savedHistory() async throws -> [UUID] {
        let setting = "certificateReceipts." + (try await auth.currentAccountID())
        return (UserDefaults.standard.stringArray(forKey: setting) ?? []).compactMap(UUID.init(uuidString:))
    }

    private func addToHistory(_ id: UUID) async throws {
        let owner = try await auth.currentAccountID()
        let setting = "certificateReceipts." + owner
        let saved = (UserDefaults.standard.stringArray(forKey: setting) ?? []).compactMap(UUID.init(uuidString:))
        if !saved.contains(id) { UserDefaults.standard.set(([id] + saved).map(\.uuidString), forKey: setting) }
        history = try await savedHistory()
    }
}

private struct SourceDocument: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let mime: String
    let bytes: Data

    init(url: URL) throws {
        let external = url.startAccessingSecurityScopedResource()
        defer { if external { url.stopAccessingSecurityScopedResource() } }
        let maxBytes = 10 * 1024 * 1024
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= maxBytes else { throw RegistrationError("Elige un archivo de hasta 10 MB.") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: maxBytes + 1), !data.isEmpty, data.count <= maxBytes else {
            throw RegistrationError("Elige un archivo de hasta 10 MB.")
        }
        if data.starts(with: Data("%PDF-".utf8)) { mime = "application/pdf" }
        else if data.starts(with: [0xff, 0xd8, 0xff]) { mime = "image/jpeg" }
        else if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { mime = "image/png" }
        else { throw RegistrationError("Selecciona una constancia en PDF, JPG o PNG.") }
        bytes = data
        name = url.lastPathComponent
    }

    func recognizedText() throws -> String {
        if mime == "application/pdf", let document = PDFDocument(data: bytes) {
            return try (0..<min(document.pageCount, 10)).compactMap { index in
                guard let page = document.page(at: index) else { return nil }
                if let embedded = page.string, !embedded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return embedded
                }
                guard let image = page.thumbnail(of: CGSize(width: 1500, height: 2100), for: .mediaBox).cgImage else {
                    return nil
                }
                return try Self.recognize(VNImageRequestHandler(cgImage: image))
            }.joined(separator: "\n\n")
        }
        return try Self.recognize(VNImageRequestHandler(data: bytes))
    }

    private static func recognize(_ handler: VNImageRequestHandler) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["es-MX", "en-US"]
        try handler.perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

private struct CertificateDraftView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    let source: SourceDocument
    let saved: (UUID) async throws -> Void
    @State private var draft = CertificateDraft()
    @State private var period = ""
    @State private var text = ""
    @State private var busy = false
    @State private var reading = false
    @State private var error: String?
    @State private var result: CertificateRemote?

    var body: some View {
        NavigationStack {
            if let result {
                CertificateReviewView(id: result.id)
                    .toolbar { Button("Cerrar") { dismiss() } }
            } else {
                Form {
                    Section("Original") {
                        Text(source.name)
                        if reading { ProgressView("Leyendo documento…") }
                        if !text.isEmpty {
                            DisclosureGroup("Texto leído en el dispositivo") { Text(text).textSelection(.enabled) }
                        }
                    }
                    TextField("Periodo indicado en la constancia", text: $period)
                    Toggle("Incluí todas las materias del documento", isOn: $draft.completa)
                    ForEach($draft.materias) { $item in
                        Section("Materia") {
                            TextField("Nombre en la constancia", text: $item.nombre)
                            TextField("Clave", text: $item.clave).textInputAutocapitalization(.characters)
                            TextField("Secuencia", text: $item.secuencia).textInputAutocapitalization(.characters)
                        }
                    }
                    .onDelete { draft.materias.remove(atOffsets: $0) }
                    Button("Añadir materia", systemImage: "plus") { draft.materias.append(.init()) }
                    Button("Enviar original y borrador") { Task { await send() } }
                        .disabled(busy || draft.materias.isEmpty || draft.materias.contains {
                            $0.nombre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.secuencia.isEmpty
                        })
                    if busy { ProgressView("Enviando a revisión…") }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .navigationTitle("Revisar constancia")
                .toolbar {
                    Button("Cerrar") { dismiss() }.disabled(busy)
                    EditButton()
                }
                .interactiveDismissDisabled(busy)
                .task {
                    reading = true
                    let document = source
                    let task = Task.detached(priority: .userInitiated) { try document.recognizedText() }
                    text = (try? await task.value) ?? ""
                    reading = false
                }
            }
        }
    }

    private func send() async {
        busy = true
        defer { busy = false }
        error = nil
        do {
            let account = try await auth.currentAccountID()
            guard let owner = UUID(uuidString: account) else { throw CampusAPIError.invalidSession }
            let _: CampusProfile = try await auth.campusGET("/api/me")
            let matches: [AccountProfile] = try await auth.backend("/rest/v1/sic_usuarios",
                query: [URLQueryItem(name: "id_usuario", value: "eq." + account)], expectedOwner: owner)
            guard let profile = matches.first, profile.id_tipo_usuario == 1 else {
                throw RegistrationError("Inicia sesión como alumno para importar una constancia.")
            }
            draft.boleta = profile.boleta_o_empleado
            draft.escuela_cct = profile.escuela_cct
            draft.periodo_externo = period.isEmpty ? nil : period
            struct Upload: Encodable { let id: UUID; let bytes: Int; let mime: String; let sha256: String }
            let checksum = SHA256.hash(data: source.bytes).map { String(format: "%02x", $0) }.joined()
            var remote: CertificateRemote = try await auth.backend("/functions/v1/sisaep-constancias/importaciones",
                method: "POST", body: JSONEncoder().encode(Upload(id: source.id, bytes: source.bytes.count, mime: source.mime, sha256: checksum)), expectedOwner: owner)
            guard auth.currentUserID == owner else { throw CampusAPIError.accountChanged }
            try await saved(remote.id)
            if remote.archivo_guardado != true {
                remote = try await auth.backend(remote.route + "/archivo", method: "PUT", body: source.bytes, contentType: source.mime, expectedOwner: owner)
            }
            if remote.estado != "LISTA" && remote.estado != "APLICADA" {
                remote = try await auth.backend(remote.route + "/borrador", method: "POST", body: JSONEncoder().encode(draft), expectedOwner: owner)
            }
            result = remote
        } catch { self.error = error.localizedDescription }
    }
}

private struct CertificateReviewView: View {
    @EnvironmentObject private var auth: AuthStore
    let id: UUID
    @State private var item: CertificateRemote?
    @State private var busy = true
    @State private var error: String?
    @State private var confirming = false
    @State private var confirmation: Confirmation?
    @State private var change: RequestedChange?

    private struct Confirmation: Encodable {
        let version: Int
        let clave_idempotencia: UUID
    }

    private struct RequestedChange: Identifiable {
        let id: UUID
        let title: String
        let kind: String
    }

    private var route: String { "/functions/v1/sisaep-constancias/importaciones/" + id.uuidString.lowercased() }

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let item {
                Section("Revisión") {
                    LabeledContent("Estado", value: item.estado.replacingOccurrences(of: "_", with: " "))
                    if let motive = item.revision_documental?.motivo { Text(motive) }
                    if item.canApply {
                        Button("Confirmar inscripción") { confirming = true }.disabled(busy)
                    }
                    if item.estado == "LISTA" {
                        Button("Actualizar vista del catálogo") { Task { await reload(refresh: true) } }.disabled(busy)
                    }
                }
                Section("Materias") {
                    ForEach(Array((item.materias ?? []).enumerated()), id: \.offset) { _, subject in
                        VStack(alignment: .leading) {
                            Text(subject.nombre).font(.headline)
                            Text(subject.clave + " · " + subject.secuencia)
                            Text(subject.incidencia ?? subject.estado).foregroundStyle(.secondary)
                            if let group = subject.grupo_id, item.reversiones_disponibles?.contains(group) == true {
                                Button("Solicitar reversión") {
                                    change = RequestedChange(id: group, title: subject.nombre, kind: "REVERSION")
                                }.buttonStyle(.borderless).disabled(busy)
                            }
                        }
                    }
                }
                if let removals = item.comparacion?.posibles_bajas, !removals.isEmpty {
                    Section("Posibles bajas") {
                        ForEach(removals) { row in
                            Text(row.nombre + " · " + row.secuencia)
                            if row.solicitud == nil {
                                Button("Solicitar baja de " + row.nombre) {
                                    change = RequestedChange(id: row.id, title: row.nombre, kind: "BAJA")
                                }.disabled(busy)
                            }
                        }
                    }
                }
                if let changes = item.cambios_solicitados, !changes.isEmpty {
                    Section("Cambios solicitados") {
                        ForEach(changes) { row in
                            Text([row.tipo, row.estado, row.motivo].compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                }
            }
        }
        .navigationTitle("Revisión de constancia")
        .task { await reload() }
        .refreshable { await reload() }
        .confirmationDialog("¿Confirmar las materias de esta constancia?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Confirmar inscripción") { Task { await apply() } }
        }
        .sheet(item: $change) { choice in
            CertificateChangeView(title: choice.title) { reason in
                guard let version = item?.revision else { return }
                struct Request: Encodable { let version: Int; let grupo_id: UUID; let motivo: String; let tipo: String }
                let _: EmptyResponse = try await auth.backend(route + "/solicitar-baja", method: "POST",
                    body: JSONEncoder().encode(Request(version: version, grupo_id: choice.id, motivo: reason, tipo: choice.kind)))
                await reload()
            }
        }
    }

    private func reload(refresh: Bool = false) async {
        busy = true
        defer { busy = false }
        do {
            item = try await auth.backend(refresh ? route + "/actualizar" : route,
                method: refresh ? "POST" : "GET", body: refresh ? Data("{}".utf8) : nil)
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func apply() async {
        guard let item, item.canApply, let version = item.revision else { return }
        busy = true
        defer { busy = false }
        let intent = confirmation.flatMap { $0.version == version ? $0 : nil }
            ?? Confirmation(version: version, clave_idempotencia: UUID())
        confirmation = intent
        do {
            let _: EmptyResponse = try await auth.backend(route + "/confirmar", method: "POST", body: JSONEncoder().encode(intent))
            await reload()
        } catch { self.error = error.localizedDescription }
    }
}

private struct CertificateChangeView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let send: (String) async throws -> Void
    @State private var reason = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Motivo de la solicitud", text: $reason, axis: .vertical)
                Button("Enviar a revisión") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do { try await send(reason); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(busy || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reason.count > 1000)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(title)
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }
}
