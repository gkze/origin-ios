import Foundation
import OriginFeatures
import OriginKit
import SwiftUI

struct PullRequestListView: View {
    let repo: RepoRef
    @State private var model: PullRequestListModel

    init(client: any OriginClient, repo: RepoRef) {
        self.repo = repo
        _model = State(initialValue: PullRequestListModel(client: client, repo: repo))
    }

    var body: some View {
        PagedListView(
            list: model.list,
            emptyTitle: "No Pull Requests",
            emptySystemImage: "arrow.triangle.pull",
            emptyDescription: "Nothing matches this filter."
        ) { pull in
            NavigationLink(value: Route.pullRequest(repo, number: pull.number)) {
                PullRequestRow(pull: pull)
            }
        }
        .safeAreaInset(edge: .top) {
            Picker("State", selection: filterBinding) {
                ForEach(PullRequestListFilter.allCases, id: \.self) { filter in
                    Text(filter.rawValue.capitalized).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .background(.bar)
        }
        .navigationTitle("Pull Requests")
    }

    private var filterBinding: Binding<PullRequestListFilter> {
        Binding(
            get: { model.filter },
            set: { filter in Task { await model.select(filter) } }
        )
    }
}

struct PullRequestDetailView: View {
    @State private var model: PullRequestDetailModel
    @State private var composingReview = false

    init(client: any OriginClient, repo: RepoRef, number: Int) {
        _model = State(initialValue: PullRequestDetailModel(client: client, repo: repo, number: number))
    }

    var body: some View {
        LoadableView(state: model.pullRequest, reload: model.load) { pull in
            List {
                PullRequestHeader(pull: pull)
                ChecksSection(checks: model.checks)
                Section {
                    NavigationLink(value: Route.changedFiles(model.repo, number: model.number)) {
                        Label("Files Changed", systemImage: "doc.on.doc").badge(pull.changedFiles)
                    }
                }
                ReviewsSection(reviews: model.reviews)
                CommentsSection(model: model)
            }
            .refreshable { await model.load() }
        }
        .navigationTitle("#\(model.number)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Review", systemImage: "checkmark.bubble") { composingReview = true }
                .disabled(model.pullRequest.value == nil || model.action == .submitting)
        }
        .sheet(isPresented: $composingReview) { ReviewComposerView(model: model) }
        .alert("Couldn't Submit", isPresented: actionFailed) {
            Button("OK") { model.dismissActionError() }
        } message: {
            if case .failed(let error) = model.action { Text(error.localizedDescription) }
        }
        .task {
            if model.pullRequest.value == nil { await model.load() }
        }
    }

    private var actionFailed: Binding<Bool> {
        Binding(
            get: {
                if case .failed = model.action { return true }
                return false
            },
            set: { presented in
                if !presented { model.dismissActionError() }
            }
        )
    }
}

struct PullRequestHeader: View {
    let pull: PullRequest

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(pull.title).font(.title3.bold())
                HStack {
                    StateBadge(state: pull.state)
                    if let author = pull.author {
                        Label(author.displayName, systemImage: author.systemImage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let head = pull.headRef, let base = pull.baseRef {
                    Text("\(head) → \(base)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                stats
                if !pull.body.isEmpty {
                    Text(LocalizedStringKey(pull.body)).font(.body).textSelection(.enabled)
                }
                if let url = pull.webURL {
                    Link("Open on cursor.com", destination: url).font(.footnote)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var stats: some View {
        HStack(spacing: 12) {
            Text("+\(pull.additions)").foregroundStyle(.green)
            Text("−\(pull.deletions)").foregroundStyle(.red)
            ForEach(pull.labels, id: \.self) { label in
                Text(label).font(.caption).padding(.horizontal, 6).background(.quaternary, in: Capsule())
            }
        }
        .font(.caption.monospaced())
    }
}

struct ChecksSection: View {
    let checks: Loadable<PullRequestDetailModel.Checks>

    var body: some View {
        Section("Checks") {
            switch checks {
            case .idle, .loading:
                ProgressView()
            case .failed(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            case .loaded(let checks):
                if checks.runs.isEmpty {
                    Text("No checks reported for the head commit.").foregroundStyle(.secondary)
                } else {
                    CheckSummaryRow(summary: checks.summary)
                    ForEach(checks.runs) { run in CheckRunRow(run: run) }
                    if checks.isPartial {
                        Text("Showing the first page of checks.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct ReviewsSection: View {
    let reviews: Loadable<[Review]>

    var body: some View {
        Section("Reviews") {
            switch reviews {
            case .idle, .loading:
                ProgressView()
            case .failed(let error):
                Text(error.localizedDescription).foregroundStyle(.secondary)
            case .loaded(let reviews):
                if reviews.isEmpty {
                    Text("No reviews yet.").foregroundStyle(.secondary)
                }
                ForEach(reviews) { review in ReviewRow(review: review) }
            }
        }
    }
}

struct CommentsSection: View {
    let model: PullRequestDetailModel
    @State private var draft = ""
    @State private var validationMessage: String?

    var body: some View {
        Section("Comments") {
            switch model.comments {
            case .idle, .loading:
                ProgressView()
            case .failed(let error):
                Text(error.localizedDescription).foregroundStyle(.secondary)
            case .loaded(let comments):
                ForEach(comments) { comment in CommentRow(comment: comment) }
            }
            HStack(alignment: .bottom) {
                TextField("Add a comment", text: $draft, axis: .vertical).lineLimit(1...6)
                Button("Send", systemImage: "paperplane.fill") { Task { await send() } }
                    .labelStyle(.iconOnly)
                    .disabled(isDraftEmpty || model.action == .submitting)
            }
            if let validationMessage {
                Text(validationMessage).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var isDraftEmpty: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() async {
        do {
            try await model.addComment(draft)
            validationMessage = nil
            if model.action == .idle { draft = "" }
        } catch {
            validationMessage = "Write a comment first."
        }
    }
}
