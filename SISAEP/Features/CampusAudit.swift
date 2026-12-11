import SwiftUI

struct CampusAuditView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var category = Category.audit
    @State private var search = ""
    @State private var reason = ""
    @State private var rows: [Record] = []
    @State private var busy = false
    @State private var more = false
    @State private var error: String?

    private enum Category: String, CaseIterable, Identifiable {
        case audit, messages, sessions

        var id: Self { self }
        var title: String {
            switch self {
            case .audit: "Actividad"
            case .messages: "Mensajes"
            case .sessions: "Sesiones"
            }
        }
    }

    private struct Record: Decodable, Identifiable {
        let secuencia: String
        var id: String { secuencia }
        let nombre: String?
        let accion: String?
        let titulo: String?
        let contenido: String?
        let creado_en: String?
        let creada_en: String?
        let cerrada_en: String?
        let ultima_actividad: String?
        let registrado_en: String?
        let motivo_cierre: String?
    }

    var body: some View {
        Form {
            Picker("Consultar", selection: $category) {
                ForEach(Category.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: category) { _, _ in clearResults() }
            TextField("Buscar", text: $search)
                .onChange(of: search) { _, _ in clearResults() }
            if category == .messages {
                TextField("Motivo de la consulta", text: $reason, axis: .vertical)
                    .onChange(of: reason) { _, _ in clearResults() }
            }
            Button("Consultar") { Task { await load() } }
                .disabled(busy || (category == .messages && !(8...500).contains(reason.trimmingCharacters(in: .whitespacesAndNewlines).count)))
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            ForEach(rows) { record in
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.nombre ?? record.titulo ?? "Registro").font(.headline)
                    if let detail = record.contenido ?? record.accion ?? record.motivo_cierre { Text(detail) }
                    if let date = record.creado_en ?? record.creada_en ?? record.registrado_en {
                        Text(SchoolDate.display(date)).foregroundStyle(.secondary)
                    }
                    if let activity = record.ultima_actividad {
                        Text("Actividad " + SchoolDate.display(activity)).foregroundStyle(.secondary)
                    }
                    if let closed = record.cerrada_en {
                        Text("Cierre " + SchoolDate.display(closed)).foregroundStyle(.secondary)
                    }
                }
            }
            if more { Button("Cargar más") { Task { await load(append: true) } }.disabled(busy) }
        }
        .navigationTitle("Auditoría de Campus")
    }

    private func clearResults() {
        rows = []
        more = false
        error = nil
    }

    private func load(append: Bool = false) async {
        guard auth.isOperator else { return }
        busy = true
        defer { busy = false }
        let selected = category
        let term = search
        let motive = reason
        guard let query = String(term.prefix(100)).addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let justification = motive.trimmingCharacters(in: .whitespacesAndNewlines)
                .addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        let after = append ? (rows.last?.secuencia ?? "0") : "0"
        guard Int64(after) != nil else { return }
        do {
            let result: [Record] = try await auth.campusGET("/api/admin/\(selected.rawValue)?q=\(query)&after=\(after)&motivo=\(justification)")
            guard selected == category, term == search, motive == reason else { return }
            rows = append ? rows + result : result
            more = result.count == 200
            error = nil
        } catch is CancellationError { }
        catch { if selected == category && term == search && motive == reason { self.error = error.localizedDescription } }
    }
}
