import Foundation
import OriginFeatures
import OriginKit
import SwiftUI

import enum OriginAPI.OriginAPISpecPin

struct NamespaceListView: View {
    @State private var list: PagedList<OriginNamespace>
    @State private var showingAccount = false

    init(client: any OriginClient) {
        _list = State(initialValue: .namespaces(client))
    }

    var body: some View {
        PagedListView(
            list: list,
            emptyTitle: "No Namespaces",
            emptySystemImage: "person.2",
            emptyDescription: "You aren't a member of any Cursor Origin namespace yet."
        ) { namespace in
            NavigationLink(value: Route.namespace(namespace.slug)) {
                Label(namespace.slug, systemImage: namespace.kind == .team ? "person.3" : "person")
            }
        }
        .navigationTitle("Namespaces")
        .toolbar {
            Button("Account", systemImage: "person.crop.circle") { showingAccount = true }
        }
        .sheet(isPresented: $showingAccount) { AccountView() }
    }
}

struct AccountView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Signed in as") {
                    Text(app.accountEmail ?? "Cursor account")
                }
                Section {
                    Button("Sign Out", role: .destructive) {
                        Task {
                            await app.signOut()
                            dismiss()
                        }
                    }
                }
                Section("Cursor Origin API") {
                    LabeledContent("Spec", value: OriginAPISpecPin.source)
                    LabeledContent("SHA-256", value: String(OriginAPISpecPin.sha256.prefix(12)))
                }
                Section {
                    LabeledContent("App", value: AppBrand.name)
                } header: {
                    Text("About")
                } footer: {
                    Text(AppBrand.disclaimer)
                }
            }
            .navigationTitle("Account")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct RepositoryListView: View {
    let owner: String
    @State private var list: PagedList<Repository>

    init(client: any OriginClient, owner: String) {
        self.owner = owner
        _list = State(initialValue: .repositories(client, owner: owner))
    }

    var body: some View {
        PagedListView(
            list: list,
            emptyTitle: "No Repositories",
            emptySystemImage: "shippingbox",
            emptyDescription: "\(owner) has no repositories you can see."
        ) { repo in
            NavigationLink(value: Route.repository(repo.ref)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.ref.name).font(.headline)
                    HStack(spacing: 6) {
                        if repo.isMirror { Label("Mirror", systemImage: "arrow.triangle.2.circlepath") }
                        if let updated = repo.updatedAt { Text(updated, format: .relative(presentation: .named)) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(owner)
    }
}

struct RepositoryView: View {
    @State private var model: RepositoryModel

    init(client: any OriginClient, ref: RepoRef) {
        _model = State(initialValue: RepositoryModel(client: client, ref: ref))
    }

    var body: some View {
        LoadableView(state: model.repository, reload: model.load) { repo in
            List {
                Section {
                    NavigationLink(value: Route.pullRequests(repo.ref)) {
                        Label("Pull Requests", systemImage: "arrow.triangle.pull")
                    }
                    NavigationLink(value: Route.browse(repo.ref, path: "", gitRef: repo.defaultBranch)) {
                        Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
                            .badge(repo.defaultBranch.map { Text(verbatim: $0) })
                    }
                    NavigationLink(value: Route.branches(repo.ref)) {
                        Label("Branches", systemImage: "arrow.branch")
                    }
                }
                if let url = repo.webURL {
                    Section {
                        Link(destination: url) { Label("Open on cursor.com", systemImage: "safari") }
                        ShareLink(item: url)
                    }
                }
            }
        }
        .navigationTitle(model.ref.name)
        .task { if model.repository.value == nil { await model.load() } }
        .refreshable { await model.load() }
    }
}

struct BranchListView: View {
    let repo: RepoRef
    @State private var list: PagedList<Branch>

    init(client: any OriginClient, repo: RepoRef) {
        self.repo = repo
        _list = State(initialValue: .branches(client, repo: repo))
    }

    var body: some View {
        PagedListView(
            list: list,
            emptyTitle: "No Branches",
            emptySystemImage: "arrow.branch",
            emptyDescription: "This repository has no branches yet."
        ) { branch in
            NavigationLink(value: Route.browse(repo, path: "", gitRef: branch.name)) {
                VStack(alignment: .leading) {
                    Text(branch.name)
                    if let sha = branch.headSHA {
                        Text(sha.prefix(7)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Branches")
    }
}
