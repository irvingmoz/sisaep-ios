import SwiftUI

struct CampusChat: Decodable, Identifiable {
    let id: UUID
    let titulo: String?
    let ultimo: String?
    let pendientes: Int?
    let cerrada_en: String?

    var title: String { titulo ?? "Conversación" }
    var path: String { "/api/chats/" + id.uuidString.lowercased() }
}

struct CampusPerson: Decodable, Identifiable {
    let id: UUID
    let nombre: String
}

struct CampusMessage: Decodable, Identifiable {
    let id: UUID
    let contenido: String
    let creado_en: String?
    let nombre: String?
    let secuencia: String?
    let destinatario: Bool?
    let leidos: Int?
}

struct CampusMessageDraft: Codable {
    let id: UUID
    let contenido: String
}

struct CampusReceipt: Encodable {
    let mensajes: [UUID]
    let leido: Bool
}

struct CampusChatsView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var items: [CampusChat] = []
    @State private var error: String?
    @State private var busy = true
    @State private var newChat = false
    @State private var selection: CampusChat?
    @State private var chatCreated = false

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if !busy && items.isEmpty && error == nil { Text("Sin conversaciones").foregroundStyle(.secondary) }
            ForEach(items) { chat in
                NavigationLink {
                    CampusChatView(id: chat.id, title: chat.title, closed: chat.cerrada_en != nil)
                } label: {
                    VStack(alignment: .leading) {
                        Text(chat.title).font(.headline)
                        if let latest = chat.ultimo { Text(latest).lineLimit(1).foregroundStyle(.secondary) }
                        if let unread = chat.pendientes, unread > 0 { Text("\(unread) sin leer").font(.caption) }
                    }
                }
            }
        }
        .navigationTitle("Chats")
        .navigationDestination(isPresented: $chatCreated) {
            if let selection {
                CampusChatView(id: selection.id, title: selection.title, closed: selection.cerrada_en != nil)
            }
        }
        .toolbar { Button("Nueva conversación", systemImage: "square.and.pencil") { newChat = true } }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $newChat, onDismiss: {
            if selection != nil { chatCreated = true }
        }) {
            NewCampusChatView { chat in
                selection = chat
                newChat = false
                Task { await load() }
            }
        }
        .onChange(of: chatCreated) { _, showing in
            if !showing { selection = nil }
        }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            items = try await auth.campusGET("/api/chats")
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

private struct NewCampusChatView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var group = false
    @State private var title = ""
    @State private var results: [CampusPerson] = []
    @State private var selected: [CampusPerson] = []
    @State private var id = UUID()
    @State private var error: String?
    @State private var sending = false
    let created: (CampusChat) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Conversación de grupo", isOn: $group)
                    .onChange(of: group) { _, _ in selected = []; id = UUID() }
                if group { TextField("Nombre del grupo", text: $title) }
                TextField("Buscar por nombre", text: $query)
                    .onSubmit { Task { await search() } }
                Button("Buscar") { Task { await search() } }.disabled(query.count < 2)
                if !selected.isEmpty {
                    Section("Participantes") {
                        ForEach(selected) { person in
                            Button {
                                selected.removeAll { $0.id == person.id }
                                id = UUID()
                            } label: {
                                Label(person.nombre, systemImage: "minus.circle")
                            }
                        }
                    }
                }
                ForEach(results) { person in
                    Button(person.nombre) {
                        if !group { selected = [person] }
                        else if !selected.contains(where: { $0.id == person.id }) { selected.append(person) }
                        id = UUID()
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Abrir conversación") { Task { await send() } }
                    .disabled(sending || selected.isEmpty || (group && (title.isEmpty || title.count > 150)))
            }
            .navigationTitle("Nueva conversación")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(sending) }
            .interactiveDismissDisabled(sending)
        }
    }

    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2,
              let encoded = term.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        do {
            let found: [CampusPerson] = try await auth.campusGET("/api/users?q=" + encoded)
            guard query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
            results = found
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        struct Request: Encodable { let id: UUID; let tipo: String; let titulo: String; let usuarios: [UUID] }
        do {
            let response: CampusChat = try await auth.campusPOST("/api/chats", body: Request(
                id: id, tipo: group ? "GRUPO" : "DIRECTO", titulo: title, usuarios: selected.map(\.id)
            ))
            created(CampusChat(id: response.id, titulo: group ? title : selected.first?.nombre,
                               ultimo: nil, pendientes: nil, cerrada_en: response.cerrada_en))
        } catch { self.error = error.localizedDescription }
    }
}

struct CampusChatView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var offline: OfflineActions
    let id: UUID
    let title: String
    var closed = false
    @State private var messages: [CampusMessage] = []
    @State private var people: [CampusPerson] = []
    @State private var showPeople = false
    @State private var draft = ""
    @State private var attempt: CampusMessageDraft?
    @State private var error: String?
    @State private var sending = false
    @State private var loading = false
    @State private var hasOlder = false
    @State private var recorded: Set<UUID> = []

    private var path: String { "/api/chats/" + id.uuidString.lowercased() }

    var body: some View {
        List {
            if loading && messages.isEmpty { ProgressView() }
            if hasOlder {
                Button("Cargar mensajes anteriores") { Task { await load(older: true) } }.disabled(loading)
            }
            ForEach(messages) { message in
                VStack(alignment: .leading, spacing: 4) {
                    Text(message.nombre ?? "Participante").font(.headline)
                    Text(message.contenido)
                    if let time = message.creado_en {
                        Text(SchoolDate.display(time)).font(.caption).foregroundStyle(.secondary)
                    }
                    if let count = message.leidos, count > 0 { Text("Leído por \(count)").font(.caption) }
                }
                .task(id: message.id) { await recordRead(message) }
            }
            ForEach(offline.entries.filter { entry in
                if case let .message(chat) = entry.kind { return chat == id }
                return false
            }) { entry in
                if let message = try? JSONDecoder().decode(CampusMessageDraft.self, from: entry.body) {
                    VStack(alignment: .leading) {
                        Text(message.contenido)
                        Text(entry.rejection ?? "Pendiente de envío").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .safeAreaInset(edge: .bottom) {
            if !closed {
                HStack {
                    TextField("Mensaje", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder).disabled(sending)
                    Button("Enviar", systemImage: "paperplane") { Task { await send() } }
                        .labelStyle(.iconOnly)
                        .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 20_000)
                }
                .padding().background(.bar)
            }
        }
        .navigationTitle(title)
        .toolbar {
            Button("Participantes", systemImage: "person.2") {
                Task {
                    do {
                        people = try await auth.campusGET(path + "/members")
                        showPeople = true
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        .sheet(isPresented: $showPeople) {
            NavigationStack { List(people) { Text($0.nombre) }.navigationTitle("Participantes") }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load(older: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            var query = ""
            if older, let first = messages.first?.secuencia, Int64(first) != nil { query = "?before=" + first }
            let rows: [CampusMessage] = try await auth.campusGET(path + "/messages" + query)
            if older {
                let existing = Set(messages.map(\.id))
                messages = rows.filter { !existing.contains($0.id) } + messages
            } else { messages = rows }
            hasOlder = rows.count == 50
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = attempt.flatMap { $0.contenido == value ? $0 : nil } ?? CampusMessageDraft(id: UUID(), contenido: value)
        attempt = message
        do {
            let sent = try await offline.enqueue(id: message.id, kind: .message(id), body: message, auth: auth)
            draft = ""
            attempt = nil
            if sent { await load() }
        } catch { self.error = error.localizedDescription }
    }

    private func recordRead(_ message: CampusMessage) async {
        guard message.destinatario == true, !recorded.contains(message.id) else { return }
        recorded.insert(message.id)
        do {
            let _: EmptyResponse = try await auth.campusPOST(path + "/receipts",
                body: CampusReceipt(mensajes: [message.id], leido: true))
        } catch { recorded.remove(message.id) }
    }
}

struct CampusNotification: Decodable, Identifiable {
    let id: UUID
    let titulo: String
    let cuerpo: String?
    let creada_en: String
    let chat: UUID?
    let curso: UUID?
    let tarea: UUID?
    var vista: Bool
}

struct CampusNotificationsView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var rows: [CampusNotification] = []
    @State private var error: String?
    @State private var busy = true

    var body: some View {
        List {
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
            if !busy && rows.isEmpty && error == nil { Text("Sin notificaciones").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                NavigationLink {
                    notification(row)
                        .task { await markSeen(row) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(row.titulo).fontWeight(row.vista ? .regular : .semibold)
                        Text(SchoolDate.display(row.creada_en)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Notificaciones")
        .task { await load() }
        .refreshable { await load() }
    }

    private func notification(_ row: CampusNotification) -> some View {
        List {
            Text(SchoolDate.display(row.creada_en))
            if let text = row.cuerpo, !text.isEmpty { Text(text) }
            if let task = row.tarea {
                NavigationLink("Ver tarea") { CampusTaskView(id: task, title: row.titulo, teacher: auth.isTeacher, course: row.curso) }
            }
            if let chat = row.chat {
                NavigationLink("Abrir conversación") { CampusChatView(id: chat, title: row.titulo) }
            }
            if row.curso != nil {
                NavigationLink("Ver clases") { CampusCoursesView() }
            }
        }
        .navigationTitle(row.titulo)
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            rows = try await auth.campusGET("/api/notifications?recientes=true")
            error = nil
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func markSeen(_ row: CampusNotification) async {
        guard !row.vista else { return }
        do {
            let _: EmptyResponse = try await auth.campusPOST("/api/notifications/seen", body: ["ids": [row.id]])
            if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index].vista = true }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}
