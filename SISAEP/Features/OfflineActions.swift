import Network
import SwiftUI

@MainActor
final class OfflineActions: ObservableObject {
    struct Entry: Codable, Identifiable {
        enum Kind: Codable {
            case message(UUID)
            case event
        }

        let id: UUID
        let kind: Kind
        let account: UUID
        let body: Data
        let date: Date
        var rejection: String?

        var title: String {
            switch kind {
            case .message: "Mensaje de Campus"
            case .event: "Evento personal"
            }
        }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var isSending = false
    private var owner: UUID?
    private var sendingOwners: Set<UUID> = []

    func monitor(auth: AuthStore) async {
        guard let email = auth.email else {
            owner = nil
            entries = []
            return
        }
        let account = auth.currentUserID
        update(account: account)
        let monitor = NWPathMonitor()
        let states = AsyncStream<Bool>(bufferingPolicy: .bufferingNewest(1)) { state in
            monitor.pathUpdateHandler = { state.yield($0.status == .satisfied) }
            state.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "org.sisaep.ios.network"))
        }
        for await connected in states {
            guard !Task.isCancelled, auth.email == email, auth.currentUserID == account else { break }
            if connected { await sync(with: auth) }
        }
    }

    func enqueue<Body: Encodable>(id: UUID, kind: Entry.Kind, body: Body, auth: AuthStore) async throws -> Bool {
        guard let account = auth.currentUserID else { throw CampusAPIError.invalidSession }
        let encoded = try JSONEncoder().encode(body)
        var rows = try read(account)
        if let existing = rows.first(where: { $0.id == id }) {
            if let error = existing.rejection { throw RegistrationError(error) }
        } else {
            rows.append(Entry(id: id, kind: kind, account: account, body: encoded, date: .now))
            try write(rows, account: account)
        }
        update(account: account)
        await sync(with: auth)
        if let existing = try read(account).first(where: { $0.id == id }) {
            if let error = existing.rejection { throw RegistrationError(error) }
            return false
        }
        return true
    }

    func sync(with auth: AuthStore) async {
        guard let account = auth.currentUserID,
              sendingOwners.insert(account).inserted else { return }
        isSending = true
        defer {
            sendingOwners.remove(account)
            isSending = !sendingOwners.isEmpty
            if owner == account { update(account: account) }
        }

        do {
            for entry in try read(account) where entry.rejection == nil {
                guard !Task.isCancelled, auth.currentUserID == account, entry.account == account else { return }
                guard try read(account).contains(where: { $0.id == entry.id && $0.rejection == nil }) else { continue }
                do {
                    switch entry.kind {
                    case .message(let id):
                        _ = try await auth.campusData("/api/chats/\(id.uuidString.lowercased())/messages",
                            method: "POST", body: entry.body, expectedOwner: account)
                    case .event:
                        let _: CampusProfile = try await auth.campusGET("/api/me")
                        let _: AgendaEvent = try await auth.backend("/rest/v1/rpc/sisaep_guardar_evento_offline",
                            method: "POST", body: entry.body, expectedOwner: account)
                    }
                    try remove(entry.id, account: account)
                } catch let CampusAPIError.http(code, description) where (400..<500).contains(code) &&
                    ![401, 408, 425, 429].contains(code) {
                    var rows = try read(account)
                    if let index = rows.firstIndex(where: { $0.id == entry.id }) {
                        rows[index].rejection = description
                        try write(rows, account: account)
                    }
                } catch { return }
            }
        } catch { return }
    }

    func discard(_ item: Entry, account: UUID?) throws {
        guard account == item.account else { throw CampusAPIError.accountChanged }
        try remove(item.id, account: item.account)
        update(account: account)
    }

    private func update(account: UUID?) {
        owner = account
        entries = account.flatMap { try? read($0) } ?? []
    }

    private func remove(_ id: UUID, account: UUID) throws {
        try write(read(account).filter { $0.id != id }, account: account)
    }

    private func file(for account: UUID) throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = support.appending(path: "Outbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)
        return folder.appending(path: account.uuidString.lowercased() + ".json")
    }

    private func read(_ account: UUID) throws -> [Entry] {
        let url = try file(for: account)
        do { return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    private func write(_ entries: [Entry], account: UUID) throws {
        try JSONEncoder().encode(entries).write(to: file(for: account), options: [.atomic, .completeFileProtection])
    }
}

struct OfflineActionsView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var offline: OfflineActions
    @State private var selected: OfflineActions.Entry?
    @State private var error: String?

    var body: some View {
        List {
            if offline.isSending { ProgressView("Sincronizando…") }
            if offline.entries.isEmpty { Text("No hay mensajes ni eventos pendientes.").foregroundStyle(.secondary) }
            ForEach(offline.entries) { item in
                VStack(alignment: .leading) {
                    Text(item.title).font(.headline)
                    Text(item.date, style: .date)
                    Text(item.rejection ?? "Pendiente de envío").foregroundStyle(.secondary)
                    Button("Descartar", role: .destructive) { selected = item }
                        .buttonStyle(.borderless).disabled(offline.isSending)
                }
            }
            NavigationLink("Capturas pendientes de asistencia") { AttendanceView() }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Sincronización")
        .toolbar {
            Button("Sincronizar", systemImage: "arrow.clockwise") {
                Task { await offline.sync(with: auth) }
            }
            .disabled(offline.isSending || offline.entries.isEmpty)
        }
        .confirmationDialog("¿Descartar la operación guardada?", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), titleVisibility: .visible) {
            Button("Descartar", role: .destructive) {
                if let selected {
                    do { try offline.discard(selected, account: auth.currentUserID) }
                    catch { self.error = error.localizedDescription }
                }
                selected = nil
            }
        }
    }
}
