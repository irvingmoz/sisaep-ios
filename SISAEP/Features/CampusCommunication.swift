import SwiftUI

struct CampusChat: Decodable, Identifiable {
    let id: UUID
    let titulo: String?
    let ultimo: String?
    let pendientes: Int?
    let cerrada_en: String?
    let tipo: String?
    let creador: UUID?
    let academico: Bool?

    var title: String { titulo ?? "Conversación" }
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
                    CampusChatView(chat: chat)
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
                CampusChatView(chat: selection)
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
                               ultimo: nil, pendientes: nil, cerrada_en: response.cerrada_en,
                               tipo: response.tipo, creador: response.creador, academico: response.academico))
        } catch { self.error = error.localizedDescription }
    }
}

struct CampusChatView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var offline: OfflineActions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let id: UUID
    let title: String
    let info: CampusChat?
    let courseTeacher: Bool
    @State private var closed: Bool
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
    @State private var transition: String?
    @State private var editingMembers = false

    init(id: UUID, title: String, closed: Bool = false, courseTeacher: Bool = false) {
        self.id = id
        self.title = title
        self.info = nil
        self.courseTeacher = courseTeacher
        _closed = State(initialValue: closed)
    }

    init(chat: CampusChat) {
        id = chat.id
        title = chat.title
        info = chat
        courseTeacher = false
        _closed = State(initialValue: chat.cerrada_en != nil)
    }

    private var creator: Bool {
        guard let creator = info?.creador else { return false }
        return creator == auth.currentUserID
    }

    private var canManage: Bool { creator && info?.tipo == "GRUPO" && info?.academico != true && !closed }
    private var canClose: Bool { !closed && ((creator && info?.tipo == "GRUPO") || courseTeacher) }
    private var canLeave: Bool { !creator && info?.tipo == "GRUPO" && info?.academico != true }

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
            if canClose || canLeave {
                Menu("Administrar grupo", systemImage: "ellipsis.circle") {
                    if canClose { Button("Cerrar conversación", role: .destructive) { transition = "close" } }
                    if canLeave { Button("Salir del grupo", role: .destructive) { transition = "leave" } }
                }
            }
        }
        .sheet(isPresented: $showPeople) {
            NavigationStack {
                List {
                    ForEach(people) { person in
                        if canManage && person.id != auth.currentUserID {
                            HStack {
                                Text(person.nombre)
                                Spacer()
                                Button("Retirar", role: .destructive) { transition = person.id.uuidString }
                            }
                        } else {
                            Text(person.nombre)
                        }
                    }
                    if canManage { Button("Añadir participante") { editingMembers = true } }
                }
                .navigationTitle("Participantes")
                .toolbar { Button("Cerrar") { showPeople = false } }
                .sheet(isPresented: $editingMembers) { CampusAddParticipantView(chat: id) { await loadPeople() } }
                .confirmationDialog("¿Retirar a este participante?", isPresented: Binding(
                    get: { transition.flatMap(UUID.init(uuidString:)) != nil },
                    set: { if !$0 { transition = nil } }
                ), titleVisibility: .visible) {
                    Button("Retirar", role: .destructive) { runTransition() }
                }
                if let error { Text(error).foregroundStyle(.red).padding() }
            }
        }
        .confirmationDialog(transition == "leave" ? "¿Salir del grupo?" : "¿Cerrar la conversación?", isPresented: Binding(
            get: { transition == "leave" || transition == "close" },
            set: { if !$0 { transition = nil } }
        ), titleVisibility: .visible) {
            Button("Confirmar", role: .destructive) { runTransition() }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await load()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
                await loadNewMessages()
            }
        }
        .refreshable { await load() }
    }

    private func loadPeople() async {
        do { people = try await auth.campusGET(path + "/members") }
        catch { self.error = error.localizedDescription }
    }

    private func runTransition() {
        guard let transition else { return }
        self.transition = nil
        Task {
            do {
                if let user = UUID(uuidString: transition) {
                    let _: EmptyResponse = try await auth.campusPOST(path + "/remove", body: ["usuario": user])
                    await loadPeople()
                } else {
                    let _: EmptyResponse = try await auth.campusPOST(path + "/" + transition, body: [String: String]())
                    if transition == "leave" { dismiss() }
                    else { closed = true }
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func loadNewMessages() async {
        guard !loading, !sending else { return }
        guard let cursor = messages.compactMap({ $0.secuencia.flatMap(Int64.init) }).max() else {
            await load()
            return
        }
        do {
            let rows: [CampusMessage] = try await auth.campusGET(path + "/messages?after=" + String(cursor))
            guard !Task.isCancelled else { return }
            let existing = Set(messages.map(\.id))
            messages.append(contentsOf: rows.filter { !existing.contains($0.id) })
        } catch is CancellationError { }
        catch { }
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

private struct CampusAddParticipantView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    let chat: UUID
    let added: () async -> Void

    @State private var query = ""
    @State private var results: [CampusPerson] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Buscar en tu plantel", text: $query).onSubmit { Task { await search() } }
                Button("Buscar") { Task { await search() } }.disabled(busy || query.count < 2)
                ForEach(results) { person in
                    Button("Añadir a " + person.nombre) { Task { await add(person) } }.disabled(busy)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Añadir participante")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(busy) }
        }
    }

    private func search() async {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2, let term = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        busy = true
        defer { busy = false }
        do { results = try await auth.campusGET("/api/users?q=" + term); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func add(_ person: CampusPerson) async {
        busy = true
        defer { busy = false }
        do {
            let _: EmptyResponse = try await auth.campusPOST("/api/chats/\(chat.uuidString.lowercased())/members", body: ["usuarios": [person.id]])
            await added()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
