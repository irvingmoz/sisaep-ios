import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct CampusFile: Decodable, Identifiable {
    let id: UUID
    let nombre: String
    let mime: String
    let sha256: String
}

struct CampusUpload: Identifiable {
    let id = UUID()
    let name: String
    let mime: String
    let bytes: Data

    init(url: URL) throws {
        let max = 10 * 1024 * 1024
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let filename = url.lastPathComponent
        guard !filename.isEmpty, filename.count <= 180 else {
            throw RegistrationError("El nombre del archivo debe tener entre 1 y 180 caracteres.")
        }
        let knownTypes = [
            "doc": "application/msword", "xls": "application/vnd.ms-excel", "ppt": "application/vnd.ms-powerpoint",
            "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
            "odt": "application/vnd.oasis.opendocument.text", "ods": "application/vnd.oasis.opendocument.spreadsheet",
            "odp": "application/vnd.oasis.opendocument.presentation", "m4a": "audio/mp4",
            "csv": "text/csv", "zip": "application/zip"
        ]
        let ext = url.pathExtension.lowercased()
        guard let contentType = knownTypes[ext] ?? UTType(filenameExtension: ext)?.preferredMIMEType else {
            throw RegistrationError("El formato del archivo no es compatible.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: max + 1), !data.isEmpty, data.count <= max else {
            throw RegistrationError("Selecciona un archivo de hasta 10 MB.")
        }
        name = filename
        mime = contentType
        bytes = data
    }

    @MainActor func send(to course: UUID, authenticatedBy auth: AuthStore, privateFile: Bool) async throws -> CampusFile {
        guard let filename = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw CampusAPIError.invalidURL
        }
        let route = "/api/courses/\(course.uuidString.lowercased())/files?nombre=\(filename)&privado=\(privateFile)"
        let data = try await auth.campusData(route, method: "POST", body: bytes, contentType: mime, idempotencyKey: id)
        return try JSONDecoder().decode(CampusFile.self, from: data)
    }
}

private struct LocalExport: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct CampusAttachmentView: View {
    @EnvironmentObject private var auth: AuthStore
    let id: UUID
    @State private var metadata: CampusFile?
    @State private var document: LocalExport?
    @State private var exporting = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            if let metadata {
                Label(metadata.nombre, systemImage: "doc")
                Button("Guardar en Archivos", systemImage: "square.and.arrow.down") {
                    Task { await download(metadata) }
                }.disabled(busy)
            } else if error == nil { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Adjunto")
        .task {
            do { metadata = try await auth.campusGET("/api/files/\(id.uuidString.lowercased())/info") }
            catch { self.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: document,
            contentType: metadata.flatMap { UTType(mimeType: $0.mime) } ?? .data, defaultFilename: metadata?.nombre) { result in
            document = nil
            if case .failure(let error) = result { self.error = error.localizedDescription }
        }
    }

    private func download(_ file: CampusFile) async {
        busy = true
        defer { busy = false }
        do {
            let data = try await auth.campusData("/api/files/\(id.uuidString.lowercased())")
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard hash == file.sha256.lowercased() else {
                throw RegistrationError("No se pudo comprobar la integridad del archivo.")
            }
            document = LocalExport(bytes: data)
            exporting = true
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct CampusCourseFilesView: View {
    @EnvironmentObject private var auth: AuthStore
    let id: UUID
    @State private var rows: [CampusFile] = []
    @State private var error: String?
    @State private var busy = true

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if !busy && rows.isEmpty && error == nil { Text("Sin archivos compartidos").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                NavigationLink(row.nombre) { CampusAttachmentView(id: row.id) }
            }
        }
        .navigationTitle("Archivos del curso")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do { rows = try await auth.campusGET("/api/courses/\(id.uuidString.lowercased())/files"); error = nil }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}
