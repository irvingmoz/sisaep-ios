import SwiftUI

struct CampusAgendaView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var tasks: [CampusTask] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading && tasks.isEmpty {
                ProgressView("Cargando tareas…")
            } else if tasks.isEmpty {
                ContentUnavailableView("No hay tareas pendientes", systemImage: "checklist")
            } else {
                ForEach(tasks) { task in
                    VStack(alignment: .leading, spacing: 5) {
                        if let id = UUID(uuidString: task.id) {
                            NavigationLink(task.titulo) { CampusTaskView(id: id, title: task.titulo, teacher: task.esProfesor, course: UUID(uuidString: task.curso)) }
                                .font(.headline)
                        } else { Text(task.titulo).font(.headline) }
                        Text("\(task.cursoNombre) · Secuencia \(task.secuencia)")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(task.venceEn ?? "Sin fecha límite")
                            .font(.caption).foregroundStyle(.secondary)
                        Label(task.esProfesor ? task.estado : (task.entregada ? "Entregada" : task.estado), systemImage: task.entregada ? "checkmark.circle" : "clock")
                            .font(.caption)
                    }
                    .padding(.vertical, 4)
                }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
        }
        .navigationTitle("Agenda de Campus")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(isLoading)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @MainActor
    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do { tasks = try await auth.campusGET("/api/agenda") }
        catch { errorMessage = error.localizedDescription }
    }
}

struct CampusCoursesView: View {
    @EnvironmentObject private var auth: AuthStore
    @State private var courses: [CampusCourse] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if isLoading && courses.isEmpty {
                ProgressView("Cargando clases…")
            } else if courses.isEmpty {
                ContentUnavailableView("No hay cursos disponibles", systemImage: "books.vertical")
            } else {
                ForEach(courses) { course in
                    NavigationLink {
                        CampusCourseDetailView(course: course)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(course.nombre).font(.headline)
                            Text("Secuencia \(course.secuencia) · \(course.periodo)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
        }
        .navigationTitle("Clases de Campus")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(isLoading)
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @MainActor
    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do { courses = try await auth.campusGET("/api/courses") }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct CampusCourseDetailView: View {
    @EnvironmentObject private var auth: AuthStore
    let course: CampusCourse
    @State private var posts: [CampusPost] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var publishing = false

    var body: some View {
        List {
            Section("Curso") {
                LabeledContent("Secuencia", value: course.secuencia)
                LabeledContent("Periodo", value: course.periodo)
                if let chat = UUID(uuidString: course.chat) {
                    NavigationLink("Chat del grupo") { CampusChatView(id: chat, title: course.nombre, courseTeacher: course.esProfesor) }
                }
                if let id = UUID(uuidString: course.id) {
                    NavigationLink("Archivos del curso") { CampusCourseFilesView(id: id) }
                }
                if let id = UUID(uuidString: course.id), course.esProfesor {
                    NavigationLink("Calificaciones") { CampusGradebookView(id: id) }
                    NavigationLink("Confirmar clase o publicar aviso") { CampusClassEventEditor(course: id) }
                    Button("Publicar aviso o tarea") { publishing = true }
                }
            }
            Section("Tablón") {
                if isLoading && posts.isEmpty {
                    ProgressView("Cargando publicaciones…")
                } else if posts.isEmpty {
                    ContentUnavailableView("Aún no hay publicaciones", systemImage: "text.bubble")
                } else {
                    ForEach(posts) { post in
                        VStack(alignment: .leading, spacing: 6) {
                            if post.tipo == "TAREA", let id = UUID(uuidString: post.id) {
                                NavigationLink(post.titulo) {
                                    CampusTaskView(id: id, title: post.titulo, teacher: course.esProfesor, description: post.contenido, course: UUID(uuidString: course.id))
                                }
                                .font(.headline)
                            } else {
                                Text(post.titulo).font(.headline)
                            }
                            Text(post.tipo).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(post.contenido).font(.body)
                            if let file = post.archivo {
                                NavigationLink("Ver adjunto") { CampusAttachmentView(id: file) }
                            }
                            Text("\(post.nombre) · \(post.creadoEn)").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
        }
        .navigationTitle(course.nombre)
        .sheet(isPresented: $publishing) {
            if let id = UUID(uuidString: course.id) {
                CampusPostEditor(course: id) { await load() }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @MainActor
    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            guard let id = UUID(uuidString: course.id) else { throw CampusAPIError.invalidURL }
            posts = try await auth.campusGET("/api/courses/\(id.uuidString.lowercased())/posts")
        }
        catch { errorMessage = error.localizedDescription }
    }
}
