import SwiftUI
import VisionKit
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins

struct StudentQR: Codable {
    let id: UUID
    let rol: String
    let hora: String
    let boleta: String
    let tipo: String
    let credencial_id: UUID
    let token: String
    let modo: String
    let escuela_cct: String
    let vence_en: String?

    func isValid(at time: Date) -> Bool {
        guard rol == "ALUMNO", boleta.range(of: #"^[0-9]{10}$"#, options: .regularExpression) != nil,
              validQRToken(token), let issued = SchoolDate.parse(hora), time >= issued.addingTimeInterval(-30) else {
            return false
        }
        if tipo == "ALUMNO_FIJO_V1", modo == "FIJO" { return true }
        guard tipo == "ALUMNO_DINAMICO_V1", modo == "DINAMICO",
              let end = vence_en.flatMap(SchoolDate.parse) else { return false }
        return abs(end.timeIntervalSince(issued) - 120) < 1 && time < end
    }
}

struct SubjectQR: Codable {
    let tipo: String
    let materia_id: UUID
    let sesion_id: UUID
    let token: String
    let id_profesor: UUID
    let rua_profesor: String
    let escuela_cct: String
    let codigo_materia: String
    let nombre_materia: String
    let secuencia: String
    let periodo: String
    let emitido_en: String
    let vence_en: String
    let grupo_id: UUID?
    let modo: String

    func isValid(at time: Date) -> Bool {
        guard tipo == "MATERIA_V1", validQRToken(token), ["FIJO", "DINAMICO"].contains(modo),
              let issued = SchoolDate.parse(emitido_en), let expires = SchoolDate.parse(vence_en),
              issued < expires, time >= issued.addingTimeInterval(-30) else { return false }
        return modo == "FIJO" ? time < expires : time <= expires.addingTimeInterval(30)
    }
}

private func validQRToken(_ token: String) -> Bool {
    token.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil
}

struct TeacherSubject: Decodable, Identifiable {
    let id: UUID
    let id_profesor: UUID
    let nombre_materia: String
    let secuencia: String
    let periodo: String
    let habilitada: Bool?
    let archivada: Bool?
    let eliminada: Bool?
}

struct AttendanceEvent: Codable, Identifiable {
    let id: UUID
    let id_alumno: UUID
    let registrado_por: UUID
    let boleta: String
    let registrado_en: String
    let qr_generado_en: String
    let materia_id: UUID
    let metodo: String
    let qr_materia: SubjectQR?
    let qr_alumno: StudentQR?
}

struct AttendanceRecord: Decodable, Identifiable {
    let id: UUID
    let nombre_alumno: String
    let registrado_en: String
    let nombre_materia: String?
    let secuencia: String?
    let duplicada: Bool?
}

private struct AttendanceQueue {
    let owner: UUID

    private func file() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = support.appending(path: "Attendance", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var directory = folder
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        return folder.appending(path: owner.uuidString.lowercased() + ".json")
    }

    func read() throws -> [AttendanceEvent] {
        let url = try file()
        do { return try JSONDecoder().decode([AttendanceEvent].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func write(_ rows: [AttendanceEvent]) throws {
        try JSONEncoder().encode(rows).write(to: file(), options: [.atomic, .completeFileProtection])
    }
}

struct AttendanceView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var owner: UUID?
    @State private var profile: AccountProfile?
    @State private var subjects: [TeacherSubject] = []
    @State private var subject: UUID?
    @State private var fixed = false
    @State private var generated: String?
    @State private var expires: String?
    @State private var lastTeacherQR: SubjectQR?
    @State private var pending: [AttendanceEvent] = []
    @State private var scanning = false
    @State private var payload = ""
    @State private var busy = false
    @State private var message: String?
    @State private var error: String?
    @State private var drop: AttendanceEvent?

    var body: some View {
        List {
            if profile?.id_tipo_usuario == 2 || profile?.id_tipo_usuario == 3 || profile?.id_tipo_usuario == 4 {
                Section("Materia para el QR y la captura") {
                    Picker("Materia", selection: $subject) {
                        Text("Selecciona una materia").tag(nil as UUID?)
                        ForEach(subjects.filter { $0.habilitada != false }) { row in
                            Text(row.nombre_materia + " · " + row.secuencia).tag(Optional(row.id))
                        }
                    }
                    .onChange(of: subject) { _, _ in clearQR() }
                }
            }
            if profile?.id_tipo_usuario == 1 || profile?.id_tipo_usuario == 2 {
                Section("Mostrar código") {
                    Toggle("QR fijo", isOn: $fixed).onChange(of: fixed) { _, _ in clearQR() }
                    Button("Generar código QR") { run { try await generate() } }
                        .disabled(busy || (auth.isTeacher && subject == nil))
                    if let generated {
                        AttendanceQRImage(value: generated)
                        if let expires { Text("Vence " + SchoolDate.display(expires)).foregroundStyle(.secondary) }
                    }
                    if fixed, let old = lastTeacherQR, old.modo == "FIJO", old.materia_id == subject {
                        Button("Reemplazar QR fijo") { run { try await generate(replacing: old.sesion_id) } }.disabled(busy)
                    }
                }
            }
            Section("Registrar asistencia") {
                if ScannerViewController.available {
                    Button("Escanear QR", systemImage: "qrcode.viewfinder") { scanning = true }
                        .disabled(busy || profile == nil || (!auth.isStudent && subject == nil))
                }
                TextField("Pegar contenido del código", text: $payload, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Registrar código") { run { try await capture(payload) } }
                    .disabled(busy || profile == nil || payload.isEmpty || (!auth.isStudent && subject == nil))
            }
            if !pending.isEmpty {
                Section("Capturas guardadas") {
                    Button("Enviar pendientes") { run { try await sync() } }.disabled(busy)
                    ForEach(pending) { item in
                        HStack {
                            Text(SchoolDate.display(item.registrado_en))
                            Spacer()
                            Button("Descartar", role: .destructive) { drop = item }.disabled(busy)
                        }
                    }
                }
            }
            NavigationLink("Reporte de asistencias") { AttendanceReportView() }
            if busy { ProgressView() }
            if let message { Text(message).foregroundStyle(.secondary) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("QR y asistencia")
        .task { await perform { try await load() } }
        .refreshable { await perform { try await load() } }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScannerViewController { code in
                    scanning = false
                    run { try await capture(code) }
                }.navigationTitle("Escanear QR")
                    .toolbar { Button("Cerrar") { scanning = false } }
            }
        }
        .confirmationDialog("¿Descartar esta captura?", isPresented: Binding(
            get: { drop != nil }, set: { if !$0 { drop = nil } }
        ), titleVisibility: .visible) {
            Button("Descartar", role: .destructive) {
                guard let selection = drop else { return }
                run {
                    guard let owner else { return }
                    let queue = AttendanceQueue(owner: owner)
                    let rows = try queue.read().filter { $0.id != selection.id }
                    try queue.write(rows)
                    pending = rows
                }
                drop = nil
            }
        }
    }

    private func clearQR() { generated = nil; expires = nil }

    private func run(_ action: @escaping () async throws -> Void) { Task { await perform(action) } }

    private func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        message = nil
        defer { busy = false }
        do { try await action() }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func load() async throws {
        let id = try await auth.currentAccountID()
        guard let uuid = UUID(uuidString: id) else { throw CampusAPIError.invalidSession }
        owner = uuid
        pending = try AttendanceQueue(owner: uuid).read()
        let _: CampusProfile = try await auth.campusGET("/api/me")
        let rows: [AccountProfile] = try await auth.backend("/rest/v1/sic_usuarios", query: [
            URLQueryItem(name: "id_usuario", value: "eq." + id)
        ])
        profile = rows.first
        if let role = profile?.id_tipo_usuario, (2...4).contains(role) {
            subjects = try await auth.rpc("sisaep_mis_materias", body: [String: String]())
        }
    }

    private func generate(replacing: UUID? = nil) async throws {
        clearQR()
        guard let owner else { throw CampusAPIError.invalidSession }
        let _: CampusProfile = try await auth.campusGET("/api/me")
        if profile?.id_tipo_usuario == 1 {
            let qr: StudentQR = try await auth.rpc(fixed ? "sisaep_qr_alumno_fijo" : "sisaep_qr_alumno_dinamico",
                                                  body: [String: String]())
            guard qr.id == owner, qr.isValid(at: .now) else { throw CampusAPIError.invalidResponse }
            generated = String(decoding: try JSONEncoder().encode(qr), as: UTF8.self)
            expires = qr.vence_en
        } else if let subject {
            var params = ["p_materia": subject.uuidString.lowercased()]
            if let replacing { params["p_sesion_anterior"] = replacing.uuidString.lowercased() }
            let rpc = replacing != nil ? "sisaep_rotar_qr_materia_fijo" : (fixed ? "sisaep_qr_materia_fijo" : "sisaep_qr_materia")
            let qr: SubjectQR = try await auth.rpc(rpc, body: params)
            guard qr.materia_id == subject, qr.id_profesor == owner, qr.isValid(at: .now) else { throw CampusAPIError.invalidResponse }
            lastTeacherQR = qr
            generated = String(decoding: try JSONEncoder().encode(qr), as: UTF8.self)
            expires = qr.vence_en
        }
    }

    private func capture(_ text: String) async throws {
        guard let owner, let profile, (1...4).contains(profile.id_tipo_usuario),
              text.utf8.count <= 4096 else { throw RegistrationError("No se pudo leer un QR válido de SISAEP.") }
        let data = Data(text.utf8)
        let now = Date()
        let entry: AttendanceEvent
        if profile.id_tipo_usuario == 1 {
            guard let qr = try? JSONDecoder().decode(SubjectQR.self, from: data),
                  qr.isValid(at: now), qr.escuela_cct.trimmingCharacters(in: .whitespaces) == profile.escuela_cct.trimmingCharacters(in: .whitespaces) else {
                throw RegistrationError("Escanea un QR vigente de una materia de tu plantel.")
            }
            entry = AttendanceEvent(id: UUID(), id_alumno: owner, registrado_por: owner, boleta: profile.boleta_o_empleado,
                registrado_en: now.ISO8601Format(), qr_generado_en: qr.emitido_en, materia_id: qr.materia_id,
                metodo: "ALUMNO_ESCANEA_PROFESOR", qr_materia: qr, qr_alumno: nil)
        } else {
            guard let subject, subjects.contains(where: { $0.id == subject && $0.habilitada != false }),
                  let qr = try? JSONDecoder().decode(StudentQR.self, from: data), qr.id != owner, qr.isValid(at: now) else {
                throw RegistrationError("Selecciona una materia vigente y escanea un QR de alumno válido.")
            }
            entry = AttendanceEvent(id: UUID(), id_alumno: qr.id, registrado_por: owner, boleta: qr.boleta,
                registrado_en: now.ISO8601Format(), qr_generado_en: qr.hora, materia_id: subject,
                metodo: "PROFESOR_ESCANEA_ALUMNO", qr_materia: nil, qr_alumno: qr)
        }

        let queue = AttendanceQueue(owner: owner)
        let rows = try queue.read() + [entry]
        try queue.write(rows)
        pending = rows
        payload = ""
        message = "Captura guardada en el dispositivo."
        try await sync()
    }

    private func sync() async throws {
        guard let owner, try await auth.currentAccountID() == owner.uuidString.lowercased() else {
            throw CampusAPIError.accountChanged
        }
        let _: CampusProfile = try await auth.campusGET("/api/me")
        let queue = AttendanceQueue(owner: owner)
        for entry in try queue.read() {
            guard try await auth.currentAccountID() == owner.uuidString.lowercased() else { throw CampusAPIError.accountChanged }
            let record: AttendanceRecord = try await auth.rpc("sisaep_registrar_asistencia", body: ["p_evento": entry], expectedOwner: owner)
            let rows = try queue.read().filter { $0.id != entry.id }
            try queue.write(rows)
            pending = rows
            message = record.duplicada == true ? "La asistencia ya estaba registrada." : "Asistencia confirmada por el servidor."
        }
    }
}

private struct AttendanceQRImage: View {
    let value: String

    var body: some View {
        if let image = qrImage() {
            Image(uiImage: image)
                .interpolation(.none).resizable().scaledToFit()
                .frame(maxWidth: 310, maxHeight: 310)
                .padding(16).background(.white)
                .accessibilityLabel("Código QR de asistencia")
        }
    }

    private func qrImage() -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct ScannerViewController: UIViewControllerRepresentable {
    let completion: (String) -> Void
    static var available: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {
        if !uiViewController.isScanning { try? uiViewController.startScanning() }
    }

    static func dismantleUIViewController(_ uiViewController: DataScannerViewController, coordinator: Coordinator) {
        uiViewController.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let completion: (String) -> Void
        private var finished = false

        init(completion: @escaping (String) -> Void) { self.completion = completion }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case let .barcode(code) = item, let value = code.payloadStringValue {
                    finished = true
                    dataScanner.stopScanning()
                    completion(value)
                    return
                }
            }
        }
    }
}

private struct AttendanceReportView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var from = Date()
    @State private var to = Date()
    @State private var rows: [AttendanceRecord] = []
    @State private var error: String?
    @State private var busy = false
    @State private var loaded = false
    @State private var exporting = false

    var body: some View {
        List {
            DatePicker("Desde", selection: $from, displayedComponents: .date)
            DatePicker("Hasta", selection: $to, displayedComponents: .date)
            Button("Consultar") { Task { await load() } }
                .disabled(busy || SchoolDate.day(from) > SchoolDate.day(to))
            if !rows.isEmpty && !busy {
                Button("Exportar CSV", systemImage: "square.and.arrow.up") { exporting = true }
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if loaded && rows.isEmpty && error == nil { Text("Sin asistencias para esas fechas.") }
            ForEach(rows) { row in
                VStack(alignment: .leading) {
                    Text(row.nombre_alumno).font(.headline)
                    if let subject = row.nombre_materia { Text(subject + (row.secuencia.map { " · " + $0 } ?? "")) }
                    Text(SchoolDate.display(row.registrado_en)).foregroundStyle(.secondary)
                }
            }
        }
        .environment(\.timeZone, SchoolDate.timeZone)
        .navigationTitle("Reporte de asistencias")
        .fileExporter(isPresented: $exporting, document: LocalExport(bytes: csv()),
                      contentType: .commaSeparatedText, defaultFilename: "Asistencias.csv") { result in
            if case .failure(let error) = result { self.error = error.localizedDescription }
        }
    }

    private func csv() -> Data {
        let header = ["Alumno", "Materia", "Secuencia", "Registro"]
        let values = rows.map { [$0.nombre_alumno, $0.nombre_materia ?? "", $0.secuencia ?? "", $0.registrado_en] }
        let lines = ([header] + values).map { row in
            row.map { field -> String in
                let initial = field.trimmingCharacters(in: .whitespacesAndNewlines).first
                let escaped = initial.map { "=+-@".contains($0) } == true ? "'" + field : field
                return "\"" + escaped.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n")).utf8)
    }

    private func load() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let _: CampusProfile = try await auth.campusGET("/api/me")
            struct DateRange: Encodable { let p_desde: String; let p_hasta: String; let p_offset: Int }
            let start = SchoolDate.day(from), end = SchoolDate.day(to)
            var result: [AttendanceRecord] = []
            var batch: [AttendanceRecord]
            repeat {
                batch = try await auth.rpc("sisaep_reporte_asistencias",
                    body: DateRange(p_desde: start, p_hasta: end, p_offset: result.count))
                result.append(contentsOf: batch)
            } while batch.count == 300
            rows = result
            loaded = true
        } catch { self.error = error.localizedDescription }
    }
}
