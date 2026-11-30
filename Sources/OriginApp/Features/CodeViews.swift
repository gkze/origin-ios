import Foundation
import OriginFeatures
import OriginKit
import SwiftUI

struct ChangedFilesView: View {
    @State private var list: PagedList<ChangedFile>

    init(client: any OriginClient, repo: RepoRef, number: Int) {
        _list = State(initialValue: .changedFiles(client, repo: repo, number: number))
    }

    var body: some View {
        PagedListView(
            list: list,
            emptyTitle: "No Changes",
            emptySystemImage: "doc",
            emptyDescription: "This pull request doesn't change any files."
        ) { file in
            NavigationLink(value: Route.fileDiff(file)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.path).font(.callout.monospaced()).lineLimit(2).truncationMode(.head)
                    HStack(spacing: 8) {
                        Text(statusText(file.status))
                        Text("+\(file.additions)").foregroundStyle(.green)
                        Text("−\(file.deletions)").foregroundStyle(.red)
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Files Changed")
    }

    private func statusText(_ status: ChangedFile.Status) -> String {
        switch status {
        case .added: "added"
        case .removed: "removed"
        case .modified: "modified"
        case .renamed: "renamed"
        case .copied: "copied"
        case .other(let raw): raw
        }
    }
}

struct FileDiffView: View {
    let file: ChangedFile

    var body: some View {
        Group {
            switch file.hunks {
            case nil:
                ContentUnavailableView(
                    "No Diff",
                    systemImage: "doc.questionmark",
                    description: Text(
                        "Cursor Origin didn't include a text diff, usually because the file is binary or very large."
                    )
                )
            case .success(let hunks):
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(hunks.enumerated()), id: \.offset) { _, hunk in
                            DiffHunkView(hunk: hunk)
                        }
                    }
                }
            case .failure:
                rawPatch
            }
        }
        .navigationTitle(fileName(file.path))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var rawPatch: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Showing the raw patch: it couldn't be parsed.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(file.patch ?? "").font(.caption.monospaced()).textSelection(.enabled)
            }
            .padding()
        }
    }
}

struct DiffHunkView: View {
    let hunk: DiffHunk

    var body: some View {
        Text("@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@ \(hunk.section)")
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.blue.opacity(0.08))
        ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
            DiffLineRow(line: line)
        }
    }
}

/// The last path component of a repository path.
func fileName(_ path: String) -> String {
    path.split(separator: "/").last.map(String.init) ?? path
}

struct DiffLineRow: View {
    let line: DiffLine

    var body: some View {
        HStack(spacing: 0) {
            number(line.oldLine)
            number(line.newLine)
            Text(marker + line.text)
                .font(.caption.monospaced())
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, 6)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .font(.caption2.monospaced())
            .foregroundStyle(.tertiary)
            .frame(width: 40, alignment: .trailing)
    }

    private var marker: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "-"
        case .context: " "
        case .noNewlineMarker: "\\"
        }
    }

    private var background: Color {
        switch line.kind {
        case .addition: .green.opacity(0.15)
        case .deletion: .red.opacity(0.15)
        case .context, .noNewlineMarker: .clear
        }
    }
}

struct FileBrowserView: View {
    @State private var model: FileBrowserModel

    init(client: any OriginClient, repo: RepoRef, path: String, gitRef: String?) {
        _model = State(initialValue: FileBrowserModel(client: client, repo: repo, path: path, gitRef: gitRef))
    }

    var body: some View {
        LoadableView(state: model.content, reload: model.load) { content in
            switch content {
            case .directory(let entries):
                if entries.isEmpty {
                    ContentUnavailableView("Empty Directory", systemImage: "folder")
                } else {
                    List(entries) { entry in
                        switch entry.kind {
                        case .file, .directory:
                            NavigationLink(value: Route.browse(model.repo, path: entry.path, gitRef: model.gitRef)) {
                                Label(entry.name, systemImage: entry.kind == .directory ? "folder.fill" : "doc.text")
                            }
                        case .other(let kind):
                            Label("\(entry.name) (\(kind))", systemImage: "link").foregroundStyle(.secondary)
                        }
                    }
                }
            case .file(let file):
                FileContentView(file: file)
            }
        }
        .navigationTitle(model.path.isEmpty ? model.repo.name : fileName(model.path))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let gitRef = model.gitRef {
                ToolbarItem(placement: .status) {
                    Label(gitRef, systemImage: "arrow.branch").labelStyle(.titleAndIcon).font(.caption)
                }
            }
        }
        .task { if model.content.value == nil { await model.load() } }
    }
}

struct FileContentView: View {
    let file: RepoFile

    var body: some View {
        if let text = file.text {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding()
            }
        } else {
            ContentUnavailableView(
                "Binary File",
                systemImage: "doc.zipper",
                description: Text(Int64(file.data.count).formatted(.byteCount(style: .file)))
            )
        }
    }
}
