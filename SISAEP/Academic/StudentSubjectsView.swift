import SwiftUI

struct StudentSubjectsView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var groups: [AvailableGroup] = []
    @State private var isLoading = false
    @State private var busyGroup: String?
    @State private var errorMessage: String?
    @State private var resultMessage: String?
    @State private var requiresCertificate = false

    var body: some View {
        List {
            Section {
                Text("Puedes inscribir las materias que la escuela habilitó para alta libre. El servidor comprueba tu padrón y la vigencia del grupo antes de guardar.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section("Grupos vigentes") {
                if isLoading && groups.isEmpty {
                    ProgressView("Consultando grupos…")
                } else if groups.isEmpty {
                    ContentUnavailableView("No hay grupos disponibles", systemImage: "books.vertical")
                } else {
                    ForEach(groups) { group in
                        groupRow(group)
                    }
                }
            }
            if let resultMessage {
                Section { Text(resultMessage).foregroundStyle(requiresCertificate ? .orange : .green) }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Mis materias")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(isLoading)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func groupRow(_ group: AvailableGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.nombre).font(.headline)
            Text("\(group.codigoMateria) · Secuencia \(group.secuencia)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(group.periodo).font(.caption).foregroundStyle(.secondary)
            ForEach(Array((group.bloques ?? []).enumerated()), id: \.offset) { _, block in
                let days = ["Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom"]
                if (1...7).contains(block.dia) {
                    Text("\(days[block.dia - 1]) \(block.horaInicio.prefix(5))–\(block.horaFin.prefix(5))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Label(group.libre ? "Alta libre habilitada" : "Validación de padrón", systemImage: group.libre ? "person.badge.plus" : "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(group.libre ? .green : .secondary)
                Spacer()
                if group.inscrita {
                    Label("Inscrita", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Button {
                        Task { await enroll(group) }
                    } label: {
                        if busyGroup == group.id { ProgressView() } else { Text("Inscribirme") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busyGroup != nil)
                }
            }
        }
        .padding(.vertical, 5)
    }

    @MainActor
    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            groups = try await auth.availableGroups()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func enroll(_ group: AvailableGroup) async {
        busyGroup = group.id
        errorMessage = nil
        resultMessage = nil
        requiresCertificate = false
        defer { busyGroup = nil }
        do {
            let status = try await auth.enroll(group)
            switch status {
            case "INSCRITA":
                resultMessage = "Materia inscrita correctamente."
                await load()
            case "REQUIERE_CONSTANCIA":
                requiresCertificate = true
                resultMessage = "Este grupo requiere validar tu padrón o una constancia antes del alta."
            default:
                errorMessage = "El servidor devolvió un estado de inscripción desconocido."
            }
        } catch {
            if String(describing: error).contains("OFERTA_DESACTUALIZADA") {
                await load()
                errorMessage = "La oferta cambió. Revisa el horario actualizado antes de volver a inscribirte."
            } else {
                errorMessage = "No se pudo confirmar la inscripción. Actualiza la lista para verificar su estado."
            }
        }
    }
}
