import Foundation
import OpenAPIURLSession
import OriginFeatures
import OriginKit
import SwiftUI

@main
struct OriginApp: App {
    @State private var model = Self.makeModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }

    /// Composition root: the only place concrete transports and stores are chosen.
    private static func makeModel() -> AppModel {
        let transport = URLSessionTransport()
        let authAPI = CursorAuthAPI(transport: transport)
        let session = AuthSession(
            store: KeychainCredentialStore(service: "com.gkze.origin-ios.credentials"),
            authAPI: authAPI
        )
        return AppModel(
            session: session,
            client: LiveOriginClient(transport: transport, session: session),
            loginPoller: LoginPoller(api: authAPI)
        )
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .launching:
                ProgressView()
            case .signedOut:
                SignInView(model: model.makeSignInModel(), credentialError: model.credentialError)
            case .signedIn:
                NavigationStack {
                    NamespaceListView(client: model.client)
                        .navigationDestination(for: Route.self) { route in
                            route.destination(client: model.client)
                        }
                }
            }
        }
        .task { await model.run() }
    }
}
