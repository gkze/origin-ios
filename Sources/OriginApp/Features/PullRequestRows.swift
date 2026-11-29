import Foundation
import OriginFeatures
import OriginKit
import SwiftUI

struct PullRequestRow: View {
    let pull: PullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pull.title).font(.headline).lineLimit(2)
            HStack(spacing: 6) {
                Image(systemName: pull.state.systemImage)
                    .foregroundStyle(pull.state.tint)
                    .accessibilityLabel(pull.state.title)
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

struct CheckSummaryRow: View {
    let summary: CheckSummary

    var body: some View {
        HStack {
            Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            Text("\(summary.succeeded)/\(summary.total) passed").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var title: String {
        switch summary.overall {
        case .noChecks: "No checks"
        case .pending: "\(summary.pending) pending"
        case .success: "All checks passed"
        case .failure: "\(summary.failed) failing"
        }
    }

    private var icon: String {
        switch summary.overall {
        case .noChecks: "circle"
        case .pending: "clock.fill"
        case .success: "checkmark.seal.fill"
        case .failure: "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch summary.overall {
        case .noChecks: .secondary
        case .pending: .orange
        case .success: .green
        case .failure: .red
        }
    }
}

struct CheckRunRow: View {
    let run: CheckRun

    var body: some View {
        if let url = run.detailsURL {
            Link(destination: url) { label }.foregroundStyle(.primary)
        } else {
            label
        }
    }

    private var label: some View {
        HStack {
            Image(systemName: run.outcome.systemImage)
                .foregroundStyle(run.outcome.tint)
                .accessibilityLabel(run.outcome.title)
            VStack(alignment: .leading) {
                Text(run.name)
                if let summary = run.summary {
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

struct ReviewRow: View {
    let review: Review

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
                Text(review.author?.displayName ?? "Someone").font(.subheadline.weight(.semibold))
                Text(verdictText).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let submitted = review.submittedAt {
                    Text(submitted, format: .relative(presentation: .numeric))
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                Text(comment.line.map { line in "\(path):\(line)" } ?? path)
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
            form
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

    private var form: some View {
        Form {
            Picker("Verdict", selection: $verdict) {
                Text("Approve").tag(ReviewVerdict.approve)
                Text("Request Changes").tag(ReviewVerdict.requestChanges)
                Text("Comment").tag(ReviewVerdict.comment)
            }
            .pickerStyle(.inline)
            .labelsHidden()

            Section {
                TextField(
                    verdict == .approve ? "Optional summary" : "Summary (required)",
                    text: $reviewBody,
                    axis: .vertical
                )
                .lineLimit(4...12)
            } footer: {
                if needsBody { Text("Add a summary to request changes or comment.").foregroundStyle(.red) }
            }
        }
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
