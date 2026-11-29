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
        Binding { model.filter } set: { filter in Task { await model.select(filter) } }
    }
}

struct PullRequestRow: View {
    let pull: PullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pull.title).font(.headline).lineLimit(2)
            HStack(spacing: 6) {
                Image(systemName: pull.state.systemImage).foregroundStyle(pull.state.tint)
                Text("#\(pull.number)")
                if let author = pull.author { Text(author.displayName).lineLimit(1) }
                Spacer()
                if let updated = pull.updatedAt { Text(updated, format: .relative(presentation: .numeric)) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

struct PullRequestDetailView: View {
    @State private var model: PullRequestDetailModel
    @State private var composingReview = false
    @State private var commentDraft = ""
    @State private var validationMessage: String?

    init(client: any OriginClient, repo: RepoRef, number: Int) {
        _model = State(initialValue: PullRequestDetailModel(client: client, repo: repo, number: number))
    }

    var body: some View {
        LoadableView(state: model.pullRequest, reload: model.load) { pull in
            List {
                header(pull)
                checksSection
                Section {
                    NavigationLink(value: Route.changedFiles(model.repo, number: model.number)) {
                        Label("Files Changed", systemImage: "doc.on.doc")
                            .badge(pull.changedFiles)
                    }
                }
                reviewsSection
                commentsSection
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
            if case let .failed(error) = model.action { Text(error.localizedDescription) }
        }
        .task { if model.pullRequest.value == nil { await model.load() } }
    }

    private var actionFailed: Binding<Bool> {
        Binding {
            if case .failed = model.action { return true }
            return false
        } set: { if !$0 { model.dismissActionError() } }
    }

    @ViewBuilder
    private func header(_ pull: PullRequest) -> some View {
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
                HStack(spacing: 12) {
                    Text("+\(pull.additions)").foregroundStyle(.green)
                    Text("−\(pull.deletions)").foregroundStyle(.red)
                    ForEach(pull.labels, id: \.self) { label in
                        Text(label).font(.caption).padding(.horizontal, 6).background(.quaternary, in: Capsule())
                    }
                }
                .font(.caption.monospaced())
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

    @ViewBuilder private var checksSection: some View {
        Section("Checks") {
            switch model.checks {
            case .idle, .loading:
                ProgressView()
            case let .failed(error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            case let .loaded(checks):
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

    @ViewBuilder private var reviewsSection: some View {
        Section("Reviews") {
            switch model.reviews {
            case .idle, .loading:
                ProgressView()
            case let .failed(error):
                Text(error.localizedDescription).foregroundStyle(.secondary)
            case let .loaded(reviews):
                if reviews.isEmpty {
                    Text("No reviews yet.").foregroundStyle(.secondary)
                }
                ForEach(reviews) { review in ReviewRow(review: review) }
            }
        }
    }

    @ViewBuilder private var commentsSection: some View {
        Section("Comments") {
            switch model.comments {
            case .idle, .loading:
                ProgressView()
            case let .failed(error):
                Text(error.localizedDescription).foregroundStyle(.secondary)
            case let .loaded(comments):
                ForEach(comments) { comment in CommentRow(comment: comment) }
            }
            HStack(alignment: .bottom) {
                TextField("Add a comment", text: $commentDraft, axis: .vertical)
                    .lineLimit(1...6)
                Button("Send", systemImage: "paperplane.fill") {
                    Task {
                        do {
                            try await model.addComment(commentDraft)
                            validationMessage = nil
                            if model.action == .idle { commentDraft = "" }
                        } catch {
                            validationMessage = "Write a comment first."
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .disabled(commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.action == .submitting)
            }
            if let validationMessage {
                Text(validationMessage).font(.footnote).foregroundStyle(.red)
            }
        }
    }
}

struct CheckSummaryRow: View {
    let summary: CheckSummary

    var body: some View {
        HStack {
            Image(systemName: icon).foregroundStyle(tint)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            Text("\(summary.succeeded)/\(summary.total) passed").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var title: String {
        switch summary.overall {
        case .none: "No checks"
        case .pending: "\(summary.pending) pending"
        case .success: "All checks passed"
        case .failure: "\(summary.failed) failing"
        }
    }

    private var icon: String {
        switch summary.overall {
        case .none: "circle"
        case .pending: "clock.fill"
        case .success: "checkmark.seal.fill"
        case .failure: "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch summary.overall {
        case .none: .secondary
        case .pending: .orange
        case .success: .green
        case .failure: .red
        }
    }
}

struct CheckRunRow: View {
    let run: CheckRun

    var body: some View {
        let label = HStack {
            Image(systemName: run.outcome.systemImage).foregroundStyle(run.outcome.tint)
            VStack(alignment: .leading) {
                Text(run.name)
                if let summary = run.summary {
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        if let url = run.detailsURL {
            Link(destination: url) { label }.foregroundStyle(.primary)
        } else {
            label
        }
    }
}

struct ReviewRow: View {
    let review: Review

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).foregroundStyle(tint)
                Text(review.author?.displayName ?? "Someone").font(.subheadline.weight(.semibold))
                Text(verdictText).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let submitted = review.submittedAt {
                    Text(submitted, format: .relative(presentation: .numeric)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !review.body.isEmpty { Text(LocalizedStringKey(review.body)).font(.callout) }
        }
        .opacity(review.isDismissed ? 0.5 : 1)
    }

    private var verdictText: String {
        switch review.verdict {
        case .approve: "approved"
        case .requestChanges: "requested changes"
        case .comment: "commented"
        case nil: "reviewed"
        }
    }

    private var icon: String {
        switch review.verdict {
        case .approve: "checkmark.circle.fill"
        case .requestChanges: "exclamationmark.circle.fill"
        case .comment, nil: "text.bubble"
        }
    }

    private var tint: Color {
        switch review.verdict {
        case .approve: .green
        case .requestChanges: .orange
        case .comment, nil: .secondary
        }
    }
}

struct CommentRow: View {
    let comment: ReviewComment

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(comment.author?.displayName ?? "Someone").font(.subheadline.weight(.semibold))
                Spacer()
                if let created = comment.createdAt {
                    Text(created, format: .relative(presentation: .numeric)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let path = comment.path {
                Text(comment.line.map { "\(path):\($0)" } ?? path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Text(LocalizedStringKey(comment.body)).font(.callout).textSelection(.enabled)
        }
    }
}

struct ReviewComposerView: View {
    let model: PullRequestDetailModel
    @Environment(\.dismiss) private var dismiss
    @State private var verdict = ReviewVerdict.approve
    @State private var reviewBody = ""
    @State private var needsBody = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Verdict", selection: $verdict) {
                    Text("Approve").tag(ReviewVerdict.approve)
                    Text("Request Changes").tag(ReviewVerdict.requestChanges)
                    Text("Comment").tag(ReviewVerdict.comment)
                }
                .pickerStyle(.inline)
                .labelsHidden()

                Section {
                    TextField(verdict == .approve ? "Optional summary" : "Summary (required)", text: $reviewBody, axis: .vertical)
                        .lineLimit(4...12)
                } footer: {
                    if needsBody { Text("Add a summary to request changes or comment.").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Review #\(model.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if model.action == .submitting {
                        ProgressView()
                    } else {
                        Button("Submit") { Task { await submit() } }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() async {
        do {
            try await model.submitReview(verdict: verdict, body: reviewBody)
            dismiss()
        } catch {
            needsBody = true
        }
    }
}
