import SwiftUI

struct AuthenticationView: View {
    @State private var email = ""
    @State private var password = ""
    @State private var showingRecovery = false
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SISAEP").font(.largeTitle.bold())
                        Text("Sistema de seguimiento académico")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                }
                Section("Iniciar sesión") {
                    TextField("Correo institucional", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Contraseña", text: $password)
                        .textContentType(.password)
                    Button {
                        Task { await auth.signIn(email: email, password: password) }
                    } label: {
                        HStack {
                            Spacer()
                            if auth.isWorking { ProgressView() }
                            Text("Entrar")
                            Spacer()
                        }
                    }
                    .disabled(auth.isWorking || email.isEmpty || password.isEmpty)
                }
                if let error = auth.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button("Recuperar contraseña") { showingRecovery = true }
                    NavigationLink("Prerregistro y activación") {
                        FeatureDetailView(feature: .registration)
                    }
                }
            }
            .navigationTitle("Acceso")
            .sheet(isPresented: $showingRecovery) { RecoveryView() }
        }
    }
}

private struct RecoveryView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var requested = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Recuperar contraseña") {
                    TextField("Correo de la cuenta", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if requested {
                        TextField("Código recibido por correo", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        SecureField("Nueva contraseña", text: $password)
                            .textContentType(.newPassword)
                        SecureField("Confirmar contraseña", text: $confirmation)
                            .textContentType(.newPassword)
                        Button("Actualizar contraseña") {
                            Task {
                                await auth.completeRecovery(email: email, code: code, newPassword: password, confirmation: confirmation)
                                if auth.successMessage?.hasPrefix("Contraseña actualizada") == true { dismiss() }
                            }
                        }
                        .disabled(auth.isWorking || code.isEmpty || password.isEmpty || confirmation.isEmpty)
                    } else {
                        Button("Enviar código") {
                            Task {
                                await auth.requestRecovery(email: email)
                                if auth.errorMessage == nil { requested = true }
                            }
                        }
                        .disabled(auth.isWorking || email.isEmpty)
                    }
                }
                if let message = auth.successMessage {
                    Section { Text(message).foregroundStyle(.green) }
                }
                if let error = auth.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Recuperación")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cerrar") { dismiss() } } }
        }
    }
}
