import SwiftUI

struct CampusReview: Decodable, Identifiable {
    let id: UUID
    let comentario: String
    let calificacion: Grade?
}

struct Grade: Decodable {
    let text: String
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let number = try? value.decode(Double.self) { text = number.formatted() }
        else { text = try value.decode(String.self) }
    }
}

struct CampusSubmission: Decodable, Identifiable {
    let id: UUID
    let contenido: String
    let nombre: String?
    let entregado_en: String
    let fuera_de_plazo: Bool?
    let archivo: UUID?
    let revisiones: [CampusReview]?
}

struct CampusTaskView: View {
    @EnvironmentObject private var auth: AuthStore
    let id: UUID
    let title: String
    let teacher: Bool
    var description: String? = nil
    var course: UUID? = nil

    @State private var submissions: [CampusSubmission] = []
    @State private var busy = false
    @State private var error: String?
    @State private var content = ""
    @State private var attempt: SubmissionDraft?
    @State private var grading: CampusSubmission?
    @State private var selectingFile = false
    @State private var attachment: CampusUpload?

    private struct SubmissionDraft: Encodable {
        let id: UUID
        let contenido: String
        let archivo: UUID?
    }

    private var path: String { "/api/posts/\(id.uuidString.lowercased())/submissions" }

    var body: some View {
        List {
            if let description, !description.isEmpty { Text(description) }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            Section(teacher ? "Entregas" : "Mis entregas") {
                if submissions.isEmpty && !busy { Text("Aún no hay entregas").foregroundStyle(.secondary) }
                ForEach(submissions) { submission in
                    VStack(alignment: .leading, spacing: 6) {
                        if teacher, let name = submission.nombre { Text(name).font(.headline) }
                        Text(submission.contenido)
                        if let file = submission.archivo {
                            NavigationLink("Ver adjunto") { CampusAttachmentView(id: file) }
                        }
                        Text(SchoolDate.display(submission.entregado_en)).font(.caption)
                        if submission.fuera_de_plazo == true { Text("Fuera de plazo").foregroundStyle(.secondary) }
                        ForEach(submission.revisiones ?? []) { review in
                            if let grade = review.calificacion {
                                Label(grade.text + " / 100", systemImage: "checkmark.seal")
                            }
                            if !review.comentario.isEmpty { Text(review.comentario).foregroundStyle(.secondary) }
                        }
                        if teacher { Button("Revisar entrega") { grading = submission } }
                    }
                }
            }
            if !teacher {
                Section("Entregar tarea") {
                    TextField("Escribe tu entrega", text: $content, axis: .vertical)
                    if course != nil {
                        Button(attachment?.name ?? "Adjuntar archivo", systemImage: "paperclip") { selectingFile = true }
                        if attachment != nil { Button("Quitar adjunto", role: .destructive) { attachment = nil } }
                    }
                    Button("Enviar entrega") { Task { await submit() } }
                        .disabled(busy || (attachment == nil && content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || content.count > 20000)
                }
            }
        }
        .navigationTitle(title)
        .task { await load() }
        .refreshable { await load() }
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.item]) { selection in
            do { attachment = try CampusUpload(url: selection.get()); error = nil }
            catch { self.error = error.localizedDescription }
        }
        .sheet(item: $grading) { selected in
            CampusReviewView(id: selected.id) { await load() }
        }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do { submissions = try await auth.campusGET(path); error = nil }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            var file: UUID?
            if let attachment, let course { file = try await attachment.send(to: course, authenticatedBy: auth, privateFile: true).id }
            let entry = attempt.flatMap { $0.contenido == content && $0.archivo == file ? $0 : nil }
                ?? SubmissionDraft(id: UUID(), contenido: content, archivo: file)
            attempt = entry
            let _: EmptyResponse = try await auth.campusPOST(path, body: entry)
            content = ""
            attachment = nil
            attempt = nil
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct CampusReviewView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    let saved: () async -> Void
    @State private var grade = ""
    @State private var comment = ""
    @State private var error: String?
    @State private var busy = false
    @State private var attempt: ReviewDraft?

    private struct ReviewDraft: Encodable {
        let id: UUID
        let comentario: String
        let calificacion: Double?
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Calificación de 0 a 100", text: $grade).keyboardType(.decimalPad)
                TextField("Comentario", text: $comment, axis: .vertical)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Guardar revisión") { Task { await save() } }
                    .disabled(busy || (grade.isEmpty && comment.isEmpty) || comment.count > 10_000)
            }
            .navigationTitle("Revisión")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }

    private func save() async {
        let number = Double(grade.replacingOccurrences(of: ",", with: "."))
        guard grade.isEmpty || number.map({ (0...100).contains($0) }) == true else {
            error = "La calificación debe estar entre 0 y 100."
            return
        }
        let entry = attempt.flatMap { $0.comentario == comment && $0.calificacion == number ? $0 : nil }
            ?? ReviewDraft(id: UUID(), comentario: comment, calificacion: number)
        attempt = entry
        busy = true
        defer { busy = false }
        do {
            let _: EmptyResponse = try await auth.campusPOST("/api/submissions/\(id.uuidString.lowercased())/reviews", body: entry)
            await saved()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct CampusGradebookView: View {
    @EnvironmentObject private var auth: AuthStore
    let id: UUID
    @State private var rows: [Row] = []
    @State private var error: String?
    @State private var busy = true

    private struct Row: Decodable, Identifiable {
        let alumno: UUID
        let tarea: UUID
        let nombre: String
        let titulo: String
        let estado: String
        let calificacion: Grade?
        let comentario: String?
        var id: String { alumno.uuidString + tarea.uuidString }
    }

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if !busy && error == nil && rows.isEmpty { Text("Sin calificaciones").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.nombre).font(.headline)
                    Text(row.titulo)
                    Text(row.calificacion.map { $0.text + " / 100" } ?? row.estado.replacingOccurrences(of: "_", with: " "))
                        .foregroundStyle(.secondary)
                    if let text = row.comentario, !text.isEmpty { Text(text) }
                }
            }
        }
        .navigationTitle("Calificaciones")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do { rows = try await auth.campusGET("/api/courses/\(id.uuidString.lowercased())/gradebook"); error = nil }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

struct CampusPostEditor: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    let course: UUID
    let published: () async -> Void
    @State private var kind = "AVISO"
    @State private var title = ""
    @State private var message = ""
    @State private var hasDueDate = false
    @State private var date = Date()
    @State private var busy = false
    @State private var error: String?
    @State private var attempt: Draft?
    @State private var selectingFile = false
    @State private var attachment: CampusUpload?

    private struct Draft: Encodable, Equatable {
        let id: UUID
        let tipo: String
        let titulo: String
        let contenido: String
        let vence_en: String?
        let archivo: UUID?
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Tipo", selection: $kind) {
                    Text("Aviso").tag("AVISO")
                    Text("Tarea").tag("TAREA")
                    Text("Archivo").tag("ARCHIVO")
                }
                TextField("Título", text: $title)
                TextField("Contenido", text: $message, axis: .vertical)
                if kind == "TAREA" {
                    Toggle("Fecha límite", isOn: $hasDueDate)
                    if hasDueDate { DatePicker("Entrega", selection: $date) }
                }
                Button(attachment?.name ?? "Adjuntar archivo", systemImage: "paperclip") { selectingFile = true }
                if attachment != nil { Button("Quitar adjunto", role: .destructive) { attachment = nil } }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Publicar") { Task { await send() } }
                    .disabled(busy || title.isEmpty || title.count > 200 || message.count > 20000 || (kind == "ARCHIVO" && attachment == nil))
            }
            .navigationTitle("Nueva publicación")
            .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.item]) { selection in
                do { attachment = try CampusUpload(url: selection.get()); error = nil }
                catch { self.error = error.localizedDescription }
            }
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }

    private func send() async {
        busy = true
        defer { busy = false }
        do {
            let file = try await attachment?.send(to: course, authenticatedBy: auth, privateFile: false).id
            let due = kind == "TAREA" && hasDueDate ? date.ISO8601Format() : nil
            let next = Draft(id: attempt?.id ?? UUID(), tipo: kind, titulo: title, contenido: message, vence_en: due, archivo: file)
            let entry = next == attempt ? next : Draft(id: UUID(), tipo: kind, titulo: title, contenido: message, vence_en: due, archivo: file)
            attempt = entry
            let _: EmptyResponse = try await auth.campusPOST("/api/courses/\(course.uuidString.lowercased())/posts", body: entry)
            await published()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct CampusClassEventEditor: View {
    @EnvironmentObject private var auth: AuthStore
    let course: UUID
    @State private var action = "CONFIRMAR"
    @State private var date = Date()
    @State private var title = ""
    @State private var message = ""
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    @State private var pending: Request?

    private struct Request: Encodable, Equatable {
        let id: UUID
        let fecha: String
        let accion: String
        let titulo: String?
        let contenido: String?
        let capturado_en: String

        func matches(day: String, action: String, title: String?, message: String?) -> Bool {
            fecha == day && accion == action && titulo == title && contenido == message
        }
    }

    var body: some View {
        Form {
            DatePicker("Fecha de clase", selection: $date, displayedComponents: .date)
            Picker("Acción", selection: $action) {
                Text("Confirmar clase").tag("CONFIRMAR")
                Text("Publicar aviso").tag("AVISO")
            }
            if action == "AVISO" {
                TextField("Título", text: $title)
                TextField("Aviso", text: $message, axis: .vertical)
            }
            Button("Guardar") { Task { await save() } }
                .disabled(busy || (action == "AVISO" && (title.isEmpty || title.count > 200 || message.isEmpty || message.count > 20000)))
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .environment(\.timeZone, SchoolDate.timeZone)
        .navigationTitle("Actividad de clase")
    }

    private func save() async {
        busy = true
        error = nil
        defer { busy = false }
        let day = SchoolDate.day(date)
        let heading = action == "AVISO" ? title : nil
        let content = action == "AVISO" ? message : nil
        let entry = pending.flatMap { $0.matches(day: day, action: action, title: heading, message: content) ? $0 : nil }
            ?? Request(id: UUID(), fecha: day, accion: action, titulo: heading, contenido: content, capturado_en: Date().ISO8601Format())
        pending = entry
        do {
            let _: EmptyResponse = try await auth.campusPOST("/api/courses/\(course.uuidString.lowercased())/class-events", body: entry)
            notice = action == "AVISO" ? "Aviso publicado." : "Clase confirmada."
            title = ""
            message = ""
        } catch { self.error = error.localizedDescription }
    }
}
