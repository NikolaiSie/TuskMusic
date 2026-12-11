import SwiftUI

/// Google, or an email and password for signing in or creating an account. Shown as a sheet:
/// an account is optional, and only adds a backup.
struct SignInView: View {
    let login: Login
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var isCreating = false
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Continue with Google", systemImage: "person.crop.circle") {
                        run(login.signInWithGoogle)
                    }
                    .disabled(isWorking)
                } header: {
                    Text("Sign in to back up your captures and get them back on a new phone. "
                         + "Tusk works the same without an account.")
                        .textCase(nil)
                }
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(isCreating ? .newPassword : .password)
                } footer: {
                    if let message { Text(message) }
                }
                Section {
                    Button(isCreating ? "Create Account" : "Sign In") { run(submit) }
                        .disabled(email.isEmpty || password.isEmpty || isWorking)
                    Button(isCreating ? "I Already Have an Account" : "Create an Account") {
                        isCreating.toggle()
                        message = nil
                    }
                    if !isCreating {
                        Button("Forgot Password") { run(reset) }
                            .disabled(email.isEmpty || isWorking)
                    }
                } footer: {
                    HStack(spacing: 16) {
                        Link("Privacy Policy", destination: APIConfig.privacyPolicy)
                        Link("Support", destination: APIConfig.support)
                    }
                    .font(.footnote)
                    .padding(.top, 8)
                }
            }
            .navigationTitle(isCreating ? "Create Account" : "Sign In")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func submit() async throws {
        if isCreating {
            try await login.createAccount(email: email, password: password)
        } else {
            try await login.signIn(email: email, password: password)
        }
    }

    private func reset() async throws {
        try await login.sendPasswordReset(email: email)
        message = "Check your email for a link to reset your password."
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isWorking = true
        message = nil
        Task {
            defer { isWorking = false }
            do {
                try await action()
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
