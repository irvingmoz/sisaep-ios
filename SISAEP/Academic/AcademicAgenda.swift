import SwiftUI

enum SchoolDate {
    static let timeZone = TimeZone(identifier: "America/Mexico_City") ?? .gmt

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        if let value = formatter.date(from: text) { return value }
        formatter.formatOptions.remove(.withFractionalSeconds)
        return formatter.date(from: text)
    }

    static func display(_ text: String) -> String {
        guard let date = parse(text) else { return text }
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = timeZone
        return date.formatted(style)
    }
}

struct SchoolDay: Decodable {
    let descripcion_actividad: String
}

struct ScheduledClass: Decodable {
    let id_secuencia: String
    let id_asignatura: String
    let asignatura_descripcion: String?
    let id_dia_num: String?
    let ini_horas: String?
    let fin_horas: String?
    let numero_salon: String?
    let edificio_nombre: String?
    let vigencia_desde: String?
    let vigencia_hasta: String?
    let fechas_sin_clase: [String]?

    func occurs(on date: Date) -> Bool {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = SchoolDate.timeZone
        let weekday = (calendar.component(.weekday, from: date) + 5) % 7 + 1
        let day = SchoolDate.day(date)
        return id_dia_num == String(weekday)
            && (vigencia_desde.map { $0 <= day } ?? true)
            && (vigencia_hasta.map { day <= $0 } ?? true)
            && !(fechas_sin_clase?.contains(day) ?? false)
    }
}

struct AgendaEvent: Decodable, Identifiable {
    let id_evento: Int
    let titulo: String
    let lugar: String?
    let notas: String?
    let hora_inicio: String
    let hora_fin: String
    var id: Int { id_evento }
}

struct CampusClassEvent: Decodable, Identifiable {
    struct Notice: Decodable, Identifiable {
        let id: String
        let titulo: String
        let contenido: String
    }

    let curso: UUID
    let fecha: String
    let curso_nombre: String
    let confirmada: Bool
    let avisos: [Notice]
    var id: String { curso.uuidString + fecha }
}

struct AgendaDraft: Encodable {
    let p_id: UUID
    let p_evento: [String: String]
}

struct SchoolCalendarView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var date = Date()
    @State private var description: String?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        List {
            DatePicker("Fecha", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
            Section("Calendario escolar") {
                if busy { ProgressView() }
                else if let error { Text(error).foregroundStyle(.red) }
                else { Text(description ?? "No hay actividades registradas para esta fecha.") }
            }
        }
        .environment(\.timeZone, SchoolDate.timeZone)
        .navigationTitle("Calendario")
        .task(id: SchoolDate.day(date)) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let day = SchoolDate.day(date)
        busy = true
        error = nil
        defer { if day == SchoolDate.day(date) { busy = false } }
        do {
            let result: [SchoolDay] = try await auth.rpc("consultar_fecha_agenda_v2", body: ["fecha_buscada": day])
            try Task.checkCancellation()
            guard day == SchoolDate.day(date) else { return }
            description = result.first?.descripcion_actividad
        } catch is CancellationError { }
        catch { if day == SchoolDate.day(date) { self.error = error.localizedDescription } }
    }
}

struct AcademicAgendaView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var date = Date()
    @State private var classes: [ScheduledClass] = []
    @State private var events: [AgendaEvent] = []
    @State private var activity: [CampusClassEvent] = []
    @State private var error: String?
    @State private var campusError: String?
    @State private var busy = false
    @State private var addEvent = false

    var body: some View {
        List {
            DatePicker("Fecha", selection: $date, displayedComponents: .date)
            if busy { ProgressView("Consultando agenda…") }
            if let error { Text(error).foregroundStyle(.red) }
            Section("Horario") {
                if classes.isEmpty && !busy { Text("Sin clases programadas").foregroundStyle(.secondary) }
                ForEach(Array(classes.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading) {
                        Text(row.asignatura_descripcion ?? row.id_asignatura).font(.headline)
                        Text([row.id_secuencia, row.numero_salon, row.edificio_nombre].compactMap { $0 }.joined(separator: " · "))
                        if let start = row.ini_horas, let end = row.fin_horas {
                            Text("\(start.prefix(5)) – \(end.prefix(5))").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Eventos personales") {
                if events.isEmpty && !busy { Text("Sin eventos").foregroundStyle(.secondary) }
                ForEach(events) { event in
                    VStack(alignment: .leading) {
                        Text(event.titulo).font(.headline)
                        Text(SchoolDate.display(event.hora_inicio))
                        if let place = event.lugar, !place.isEmpty { Text(place) }
                        if let notes = event.notas, !notes.isEmpty { Text(notes).foregroundStyle(.secondary) }
                    }
                }
            }
            Section("Actividad de clase") {
                if let campusError { Text(campusError).foregroundStyle(.red) }
                else if activity.isEmpty && !busy { Text("Sin actividad registrada").foregroundStyle(.secondary) }
                ForEach(activity) { event in
                    VStack(alignment: .leading) {
                        Text(event.curso_nombre).font(.headline)
                        if event.confirmada { Label("Clase confirmada", systemImage: "checkmark.circle") }
                        ForEach(event.avisos) { notice in
                            Text(notice.titulo)
                            Text(notice.contenido).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            NavigationLink { CampusAgendaView() } label: { Label("Tareas de Campus", systemImage: "checklist") }
        }
        .environment(\.timeZone, SchoolDate.timeZone)
        .navigationTitle("Agenda")
        .toolbar {
            Button("Nuevo evento", systemImage: "plus") { addEvent = true }
        }
        .sheet(isPresented: $addEvent) {
            NewAgendaEventView(date: date) { await load() }
        }
        .task(id: SchoolDate.day(date)) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let selected = date
        let day = SchoolDate.day(selected)
        busy = true
        error = nil
        campusError = nil
        classes = []
        events = []
        activity = []
        defer { if day == SchoolDate.day(date) { busy = false } }
        do {
            let _: CampusProfile = try await auth.campusGET("/api/me")
            async let schedule: [ScheduledClass] = auth.rpc("sisaep_mi_horario", body: ["p_desde": day, "p_hasta": day])
            async let personal: [AgendaEvent] = auth.rpc("sisaep_eventos_personales", body: ["p_fecha": day])
            let (rows, ownEvents) = try await (schedule, personal)
            try Task.checkCancellation()
            guard day == SchoolDate.day(date) else { return }
            classes = rows.filter { $0.occurs(on: selected) }.sorted { ($0.ini_horas ?? "") < ($1.ini_horas ?? "") }
            events = ownEvents.sorted { $0.hora_inicio < $1.hora_inicio }
        } catch is CancellationError { return }
        catch { if day == SchoolDate.day(date) { self.error = error.localizedDescription } }
        do {
            let rows: [CampusClassEvent] = try await auth.campusGET("/api/class-events?fecha=" + day)
            try Task.checkCancellation()
            if day == SchoolDate.day(date) { activity = rows }
        } catch is CancellationError { }
        catch { if day == SchoolDate.day(date) { campusError = error.localizedDescription } }
    }
}

private struct NewAgendaEventView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var offline: OfflineActions
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var place = ""
    @State private var notes = ""
    @State private var start: Date
    @State private var end: Date
    @State private var error: String?
    @State private var busy = false
    @State private var attempt: AgendaDraft?
    let saved: () async -> Void

    init(date: Date, saved: @escaping () async -> Void) {
        _start = State(initialValue: date)
        _end = State(initialValue: date.addingTimeInterval(3600))
        self.saved = saved
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Título", text: $title)
                TextField("Lugar", text: $place)
                TextField("Notas", text: $notes)
                DatePicker("Inicio", selection: $start)
                DatePicker("Fin", selection: $end)
                if let error { Text(error).foregroundStyle(.red) }
                Button("Guardar") { Task { await save() } }
                    .disabled(busy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || title.count > 25 || place.count > 50 || notes.count > 50 || end <= start)
            }
            .environment(\.timeZone, SchoolDate.timeZone)
            .navigationTitle("Nuevo evento")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
        }
    }

    private func save() async {
        busy = true
        error = nil
        defer { busy = false }
        let values = [
            "titulo": title.trimmingCharacters(in: .whitespacesAndNewlines), "lugar": place, "notas": notes,
            "fecha_inicio": SchoolDate.day(start), "fecha_fin": SchoolDate.day(end),
            "hora_inicio": start.ISO8601Format(), "hora_fin": end.ISO8601Format()
        ]
        let draft = attempt.flatMap { $0.p_evento == values ? $0 : nil } ?? AgendaDraft(p_id: UUID(), p_evento: values)
        attempt = draft
        do {
            let sent = try await offline.enqueue(id: draft.p_id, kind: .event, body: draft, auth: auth)
            if sent { await saved() }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
