import SwiftUI

struct PublishedSchedule: Decodable, Identifiable {
    let id: UUID
    let revision: Int
    let id_cicloesc: Int
    let nombre: String
    let secuencia: String
    let codigo: String?
    let bloques: [GroupBlock]
    let habilitada: Bool
}

struct TeachingPeriod: Decodable, Identifiable {
    let id: Int
    let descripcion: String
}

struct PublishedScheduleCatalog: Decodable {
    let periodos: [TeachingPeriod]
    let ofertas: [PublishedSchedule]
}

struct TeachingPlan: Decodable, Identifiable, Hashable {
    let id_plan: Int
    let id_carrera: Int
    let descripcion: String
    var id: String { "\(id_plan)/\(id_carrera)" }
}

struct TeachingCatalogSubject: Decodable, Identifiable {
    let codigo: String
    let nombre: String
    let id_plan: Int
    let id_carrera: Int
    var id: String { codigo }
}

struct TeachingCatalog: Decodable {
    let periodos: [TeachingPeriod]
    let planes: [TeachingPlan]
    let materias: [TeachingCatalogSubject]
}

struct TeacherSubjectsView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var rows: [TeacherSubject] = []
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?

    var body: some View {
        List {
            Section("Alta docente") {
                NavigationLink("Elegir del horario publicado") { TeacherPublishedScheduleView() }
                NavigationLink("Capturar horario desde el catálogo") { TeacherManualScheduleView() }
            }
            Section("Mis materias") {
                if busy { ProgressView() }
                if let error { Text(error).foregroundStyle(.red) }
                if let message { Text(message).foregroundStyle(.secondary) }
                ForEach(rows) { item in
                    VStack(alignment: .leading) {
                        Text(item.nombre_materia).font(.headline)
                        Text(item.secuencia + " · " + item.periodo)
                        if item.archivada == true { Text("Archivada").font(.caption) }
                        NavigationLink("Gestionar materia") { TeacherSubjectDetailView(subject: item) { await load() } }
                        Button(item.archivada == true ? "Restaurar" : "Archivar") {
                            Task { await archive(item) }
                        }
                        .buttonStyle(.borderless).disabled(busy)
                    }
                }
                if !busy && rows.isEmpty && error == nil { Text("Aún no tienes materias").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Alta docente y horarios")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let _: CampusProfile = try await auth.campusGET("/api/me")
            rows = try await auth.rpc("sisaep_mis_materias", body: [String: String]())
            rows = rows.filter { $0.eliminada != true }
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func archive(_ subject: TeacherSubject) async {
        busy = true
        defer { busy = false }
        struct Change: Encodable { let p_materia: UUID; let p_archivar: Bool }
        do {
            let _: TeacherSubject = try await auth.rpc("sisaep_archivar_materia",
                body: Change(p_materia: subject.id, p_archivar: subject.archivada != true))
            message = subject.archivada == true ? "Materia restaurada." : "Materia archivada."
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

private struct TeacherPublishedScheduleView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var catalog: PublishedScheduleCatalog?
    @State private var period: Int?
    @State private var query = ""
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    @State private var ids: [UUID: UUID] = [:]

    private var offers: [PublishedSchedule] {
        (catalog?.ofertas ?? []).filter { row in
            row.id_cicloesc == period &&
            (query.isEmpty || [row.nombre, row.secuencia, row.codigo ?? ""].contains { $0.localizedStandardContains(query) })
        }
    }

    var body: some View {
        List {
            if let catalog {
                Picker("Periodo", selection: $period) {
                    ForEach(catalog.periodos) { row in Text(row.descripcion).tag(Optional(row.id)) }
                }
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let message { Text(message).foregroundStyle(.secondary) }
            ForEach(offers) { offer in
                VStack(alignment: .leading, spacing: 5) {
                    Text(offer.nombre).font(.headline)
                    Text(offer.secuencia)
                    ForEach(Array(offer.bloques.enumerated()), id: \.offset) { _, block in
                        Text("\(dayName(block.dia)) · \(block.horaInicio.prefix(5)) – \(block.horaFin.prefix(5))")
                            .font(.caption)
                    }
                    Button("Dar de alta") { Task { await enroll(offer) } }
                        .disabled(busy || !offer.habilitada)
                        .buttonStyle(.borderless)
                }
            }
            if catalog != nil && offers.isEmpty && !busy { Text("Sin ofertas para esta selección.").foregroundStyle(.secondary) }
        }
        .searchable(text: $query, prompt: "Materia, clave o secuencia")
        .navigationTitle("Horario publicado")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let rows: PublishedScheduleCatalog = try await auth.rpc("sisaep_catalogo_oferta_horarios", body: [String: String]())
            catalog = rows
            if !rows.periodos.contains(where: { $0.id == period }) { period = rows.periodos.first?.id }
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func enroll(_ offer: PublishedSchedule) async {
        busy = true
        error = nil
        defer { busy = false }
        struct Selection: Encodable { let p_id: UUID; let p_oferta: UUID; let p_revision: Int }
        let id = ids[offer.id] ?? UUID()
        ids[offer.id] = id
        do {
            let _: TeacherSubject = try await auth.rpc("sisaep_crear_materia_desde_oferta",
                body: Selection(p_id: id, p_oferta: offer.id, p_revision: offer.revision))
            message = "Alta confirmada para " + offer.nombre + "."
        } catch { self.error = error.localizedDescription }
    }
}

private func dayName(_ day: Int) -> String {
    let days = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]
    return (1...7).contains(day) ? days[day - 1] : "Día \(day)"
}

private struct TeacherManualScheduleView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var catalog: TeachingCatalog?
    @State private var period: Int?
    @State private var plan: TeachingPlan?
    @State private var subject = ""
    @State private var sequence = ""
    @State private var blocks = [Block()]
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    @State private var attempt: Draft?

    private struct Block: Encodable, Equatable, Identifiable {
        var id = UUID()
        var dia = 1
        var hora_inicio = "08:00"
        var hora_fin = "09:30"
        var edificio = ""
        var salon = ""
        enum CodingKeys: String, CodingKey { case dia, hora_inicio, hora_fin, edificio, salon }
    }

    private struct Draft: Encodable, Equatable {
        let p_id: UUID
        let p_codigo: String
        let p_nombre: String
        let p_secuencia: String
        let p_ciclo: Int
        let p_plan: Int
        let p_carrera: Int
        let p_bloques: [Block]
    }

    private var options: [TeachingCatalogSubject] {
        (catalog?.materias ?? []).filter { $0.id_plan == plan?.id_plan && $0.id_carrera == plan?.id_carrera }
    }

    var body: some View {
        Form {
            if let catalog {
                Picker("Periodo", selection: $period) {
                    Text("Selecciona").tag(nil as Int?)
                    ForEach(catalog.periodos) { Text($0.descripcion).tag(Optional($0.id)) }
                }
                Picker("Plan", selection: $plan) {
                    Text("Selecciona").tag(nil as TeachingPlan?)
                    ForEach(catalog.planes) { Text($0.descripcion).tag(Optional($0)) }
                }
                .onChange(of: plan) { _, _ in subject = "" }
                Picker("Materia", selection: $subject) {
                    Text("Selecciona").tag("")
                    ForEach(options) { Text($0.nombre).tag($0.codigo) }
                }
                TextField("Secuencia", text: $sequence).textInputAutocapitalization(.characters)
                ForEach($blocks) { $block in
                    Section("Bloque de horario") {
                        Picker("Día", selection: $block.dia) {
                            ForEach(1...7, id: \.self) { Text(dayName($0)).tag($0) }
                        }
                        TextField("Inicio (HH:mm)", text: $block.hora_inicio)
                        TextField("Fin (HH:mm)", text: $block.hora_fin)
                        TextField("Edificio", text: $block.edificio)
                        TextField("Salón", text: $block.salon)
                    }
                }
                .onDelete { blocks.remove(atOffsets: $0) }
                Button("Añadir bloque", systemImage: "plus") { blocks.append(Block()) }
                Button("Dar de alta") { Task { await save() } }
                    .disabled(busy || period == nil || plan == nil || subject.isEmpty || sequence.isEmpty || blocks.isEmpty)
            }
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .navigationTitle("Horario manual")
        .toolbar { EditButton() }
        .task {
            busy = true
            defer { busy = false }
            do { catalog = try await auth.rpc("sisaep_catalogo_alta_materia", body: [String: String]()) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func save() async {
        guard let period, let plan, let row = options.first(where: { $0.codigo == subject }) else { return }
        busy = true
        defer { busy = false }
        error = nil
        let time = #"^(?:[01][0-9]|2[0-3]):[0-5][0-9]$"#
        guard blocks.allSatisfy({ block in
            block.hora_inicio.range(of: time, options: .regularExpression) != nil &&
            (block.hora_fin == "24:00" || block.hora_fin.range(of: time, options: .regularExpression) != nil) &&
            block.hora_inicio < block.hora_fin
        }) else { error = "Usa horas de 24 horas y selecciona un fin posterior al inicio."; return }
        let next = Draft(p_id: attempt?.p_id ?? UUID(), p_codigo: row.codigo, p_nombre: row.nombre,
                        p_secuencia: sequence, p_ciclo: period, p_plan: plan.id_plan, p_carrera: plan.id_carrera, p_bloques: blocks)
        let entry = next == attempt ? next : Draft(p_id: UUID(), p_codigo: next.p_codigo, p_nombre: next.p_nombre,
            p_secuencia: next.p_secuencia, p_ciclo: next.p_ciclo, p_plan: next.p_plan, p_carrera: next.p_carrera, p_bloques: next.p_bloques)
        attempt = entry
        do {
            let _: TeacherSubject = try await auth.rpc("sisaep_crear_materia_horario", body: entry)
            message = "Alta confirmada para " + row.nombre + "."
        } catch { self.error = error.localizedDescription }
    }
}

private struct TeacherSubjectDetailView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    let subject: TeacherSubject
    let updated: () async -> Void
    @State private var name = ""
    @State private var confirming = false
    @State private var confirmation = ""
    @State private var showRoster = false
    @State private var error: String?
    @State private var notice: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("Materia") {
                LabeledContent("Secuencia", value: subject.secuencia)
                LabeledContent("Periodo", value: subject.periodo)
                TextField("Nombre de la materia", text: $name)
                Button("Guardar nombre") { Task { await update() } }.disabled(busy || name.isEmpty || name == subject.nombre_materia)
            }
            Button("Ver alumnos", systemImage: "person.2") { showRoster = true }
            Section("Eliminar materia") {
                Toggle("Confirmo que quiero eliminarla", isOn: $confirming)
                if confirming {
                    TextField("Escribe confirmar", text: $confirmation)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Eliminar materia", role: .destructive) { Task { await delete() } }
                        .disabled(busy || confirmation != "confirmar")
                }
            }
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle(subject.nombre_materia)
        .onAppear { if name.isEmpty { name = subject.nombre_materia } }
        .sheet(isPresented: $showRoster) {
            NavigationStack {
                TeacherRosterView(id: subject.id)
                    .toolbar { Button("Cerrar") { showRoster = false } }
            }
        }
    }

    private func update() async {
        busy = true
        defer { busy = false }
        do {
            let _: TeacherSubject = try await auth.rpc("sisaep_editar_materia", body: [
                "p_materia": subject.id.uuidString.lowercased(), "p_nombre": name.trimmingCharacters(in: .whitespacesAndNewlines)
            ])
            await updated()
            notice = "Nombre actualizado."
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func delete() async {
        busy = true
        defer { busy = false }
        struct Request: Encodable { let p_materia: UUID; let p_seguro: Bool; let p_confirmacion: String }
        do {
            let _: EmptyResponse = try await auth.rpc("sisaep_eliminar_materia",
                body: Request(p_materia: subject.id, p_seguro: confirming, p_confirmacion: confirmation))
            await updated()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct TeacherRosterView: View {
    @EnvironmentObject private var auth: AuthStore
    let id: UUID
    @State private var roster: Roster?
    @State private var busy = true
    @State private var error: String?

    private struct Roster: Decodable {
        struct Student: Decodable, Identifiable {
            let id: UUID
            let nombre: String
            let boleta: String?
        }
        let alumnos: [Student]
        let nombre_materia: String
    }

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if let roster {
                ForEach(roster.alumnos) { student in
                    VStack(alignment: .leading) {
                        Text(student.nombre)
                        if let number = student.boleta { Text(number).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if roster.alumnos.isEmpty { Text("Sin alumnos inscritos").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(roster?.nombre_materia ?? "Alumnos")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do { roster = try await auth.campusGET("/api/materias/\(id.uuidString.lowercased())/alumnos"); error = nil }
        catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}
