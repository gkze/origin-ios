import Foundation
import OriginFeatures
import OriginKit
import SafariServices
import SwiftUI

struct SignInView: View {
    @State var model: SignInModel
    let credentialError: AuthError?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.largeTitle)
                            .foregroundStyle(.tint)
                        Text("Origin")
                            .font(.largeTitle.bold())
                        Text("Review pull requests, follow CI, and browse code on Cursor Origin.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }

                Section {
                    Button {
                        model.startBrowserSignIn()
                    } label: {
                        Label("Sign In with Cursor", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Opens cursor.com. Return here after you approve the sign-in.")
                }

                Section {
                    SecureField("crsr_…", text: $model.apiKey)
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { Task { await model.signInWithAPIKey() } }
                    Button {
                        Task { await model.signInWithAPIKey() }
                    } label: {
                        if model.status == .exchangingAPIKey {
                            ProgressView()
                        } else {
                            Text("Sign In with API Key")
                        }
                    }
                    .disabled(!model.canSubmitAPIKey)
                } header: {
                    Text("Personal API key")
                } footer: {
                    Text(
                        "Create a personal user key at [cursor.com/dashboard/api](https://cursor.com/dashboard/api). It's stored only in this device's Keychain."
                    )
                }

                if let message = failureMessage {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Sign In")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: browserSheetPresented) {
            if case let .awaitingBrowser(url) = model.status {
                SafariView(url: url).ignoresSafeArea()
            }
        }
    }

    private var failureMessage: String? {
        if case let .failed(message) = model.status { return message }
        return credentialError?.localizedDescription
    }

    private var browserSheetPresented: Binding<Bool> {
        Binding {
            if case .awaitingBrowser = model.status { return true }
            return false
        } set: { presented in
            if !presented { model.cancelBrowserSignIn() }
        }
    }
}

/// In-app Safari keeps the app in the foreground, so polling for the
/// completed sign-in keeps running while the user signs in.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context _: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}
