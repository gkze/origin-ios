import Foundation
import OriginFeatures
import OriginKit
import SafariServices
import SwiftUI

struct SignInView: View {
    @State private var model: SignInModel
    let credentialError: AuthError?

    init(model: SignInModel, credentialError: AuthError?) {
        _model = State(initialValue: model)
        self.credentialError = credentialError
    }

    var body: some View {
        NavigationStack {
            Form {
                header
                browserSection
                apiKeySection
                if let message = failureMessage {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Sign In")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: browserSheetPresented) {
            if case .awaitingBrowser(let url) = model.status {
                SafariView(url: url).ignoresSafeArea()
            }
        }
    }

    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(AppBrand.name).font(.largeTitle.bold())
                Text("Review pull requests, follow CI, and browse code on Cursor Origin.")
                    .foregroundStyle(.secondary)
                Text(AppBrand.disclaimer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        }
    }

    private var browserSection: some View {
        Section {
            Button {
                model.startBrowserSignIn()
            } label: {
                Label("Sign In with Cursor", systemImage: "safari").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .listRowInsets(EdgeInsets())
        } footer: {
            Text("Opens cursor.com. Return here after you approve the sign-in.")
        }
    }

    private var apiKeySection: some View {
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
                """
                Create a personal user key at [cursor.com/dashboard/api](https://cursor.com/dashboard/api). \
                It's stored only in this device's Keychain.
                """
            )
        }
    }

    private var failureMessage: String? {
        if case .failed(let message) = model.status { return message }
        return credentialError?.localizedDescription
    }

    private var browserSheetPresented: Binding<Bool> {
        Binding(
            get: {
                if case .awaitingBrowser = model.status { return true }
                return false
            },
            set: { presented in
                if !presented { model.cancelBrowserSignIn() }
            }
        )
    }
}

/// In-app Safari keeps the app in the foreground, so polling for the completed sign-in keeps
/// running while the user signs in.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context _: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}
