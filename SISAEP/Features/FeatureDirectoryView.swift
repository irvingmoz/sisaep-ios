import SwiftUI

enum SisaepFeature: String, CaseIterable, Identifiable {
    case registration = "Prerregistro y activación"
    case subjects = "Mis materias y alta libre"
    case teacherSchedule = "Alta docente y horarios"
    case attendance = "QR y asistencia"
    case certificates = "Constancias y revisión"
    case campus = "Campus y cursos"
    case messages = "Chats y mensajes"
    case tasks = "Tareas y calificaciones"
    case notices = "Noticias y avisos"
    case notifications = "Notificaciones de Campus"
    case profile = "Perfil, sesiones y privacidad"
    case offline = "Modo sin conexión"

    var id: String { rawValue }
}

struct FeatureDirectoryView: View {
    @EnvironmentObject private var auth: AuthStore
    var body: some View {
        List {
            Section("Académico") {
                if auth.isStudent {
                    NavigationLink { StudentSubjectsView() } label: {
                        Label(SisaepFeature.subjects.rawValue, systemImage: "person.badge.plus")
                    }
                }
                if auth.isTeacher { featureLink(.teacherSchedule, icon: "calendar.badge.clock") }
                featureLink(.attendance, icon: "qrcode.viewfinder")
                if auth.isStudent { featureLink(.certificates, icon: "doc.text.viewfinder") }
            }
            Section("Campus") {
                featureLink(.campus, icon: "building.2")
                featureLink(.messages, icon: "bubble.left.and.bubble.right")
                featureLink(.tasks, icon: "checklist")
                featureLink(.notices, icon: "newspaper")
                featureLink(.notifications, icon: "bell")
            }
            Section("Cuenta y sincronización") {
                featureLink(.registration, icon: "person.crop.circle.badge.plus")
                featureLink(.profile, icon: "person.crop.circle")
                featureLink(.offline, icon: "arrow.triangle.2.circlepath")
            }
        }
        .navigationTitle("Funciones")
    }

    private func featureLink(_ feature: SisaepFeature, icon: String) -> some View {
        NavigationLink {
            destination(for: feature)
        } label: {
            Label(feature.rawValue, systemImage: icon)
        }
    }

    @ViewBuilder
    private func destination(for feature: SisaepFeature) -> some View {
        switch feature {
        case .campus: CampusCoursesView()
        case .tasks: CampusAgendaView()
        case .registration: RegistrationView()
        case .notices: NoticeFeedView()
        case .notifications: CampusNotificationsView()
        case .profile: AccountView()
        case .messages: CampusChatsView()
        case .attendance: AttendanceView()
        case .teacherSchedule: TeacherSubjectsView()
        case .certificates: CertificatesView()
        default: FeatureDetailView(feature: feature)
        }
    }
}

struct FeatureDetailView: View {
    let feature: SisaepFeature

    var body: some View {
        ContentUnavailableView {
            Label(feature.rawValue, systemImage: "hammer")
        } description: {
            Text("La adaptación SwiftUI de esta función está pendiente. Se conectará al mismo backend y conservará las reglas actuales de Android.")
        }
        .navigationTitle(feature.rawValue)
    }
}
