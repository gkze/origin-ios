/// One line of a unified diff with its position on each side, which is what
/// an inline review comment anchors to (`left` = old, `right` = new).
public struct DiffLine: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case context, addition, deletion
        /// `\ No newline at end of file`, which belongs to the preceding line.
        case noNewlineMarker
    }

    public let kind: Kind
    public let oldLine: Int?
    public let newLine: Int?
    public let text: String

    public init(kind: Kind, oldLine: Int?, newLine: Int?, text: String) {
        self.kind = kind
        self.oldLine = oldLine
        self.newLine = newLine
        self.text = text
    }
}

public struct DiffHunk: Hashable, Sendable {
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    /// Text after the second `@@`, usually the enclosing function.
    public let section: String
    public let lines: [DiffLine]

    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, section: String, lines: [DiffLine]) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.section = section
        self.lines = lines
    }
}

public enum DiffParseError: Error, Equatable, Sendable {
    case invalidHunkHeader(line: Int)
    /// A line outside any hunk's declared range, or with an unknown prefix.
    case unexpectedLine(line: Int)
    /// The patch ended before a hunk's declared line counts were met.
    case truncatedHunk(line: Int)
}

/// Parses the `patch` field of a changed file: unified-diff hunks, optionally
/// preceded by `diff`/`---`/`+++` file headers, which are skipped.
public enum UnifiedDiff {
    public static func parse(_ patch: String) throws(DiffParseError) -> [DiffHunk] {
        var hunks: [DiffHunk] = []
        var current: HunkBuilder?
        var lines = patch.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }

        for (index, line) in lines.enumerated() {
            let lineNumber = index + 1
            if line.hasPrefix("@@") {
                if let finished = current {
                    hunks.append(try finished.build(endingBefore: lineNumber))
                }
                current = try HunkBuilder(header: line, lineNumber: lineNumber)
                continue
            }
            guard var builder = current else {
                if hunks.isEmpty, isFileHeader(line) { continue }
                throw .unexpectedLine(line: lineNumber)
            }
            try builder.append(line, lineNumber: lineNumber)
            current = builder
        }
        if let finished = current {
            hunks.append(try finished.build(endingBefore: lines.count + 1))
        }
        return hunks
    }

    private static func isFileHeader(_ line: String) -> Bool {
        ["diff ", "index ", "--- ", "+++ ", "new file", "deleted file", "similarity", "rename ", "old mode", "new mode"]
            .contains { line.hasPrefix($0) }
    }
}

private struct HunkBuilder {
    let oldStart: Int
    let oldCount: Int
    let newStart: Int
    let newCount: Int
    let section: String
    var lines: [DiffLine] = []
    var nextOld: Int
    var nextNew: Int
    var remainingOld: Int
    var remainingNew: Int

    init(header: String, lineNumber: Int) throws(DiffParseError) {
        let pattern = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$/
        guard let match = header.wholeMatch(of: pattern),
            let oldStart = Int(match.1),
            let newStart = Int(match.3)
        else { throw .invalidHunkHeader(line: lineNumber) }
        let oldCount = match.2.flatMap { Int($0) } ?? 1
        let newCount = match.4.flatMap { Int($0) } ?? 1
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        section = String(match.5)
        nextOld = oldStart
        nextNew = newStart
        remainingOld = oldCount
        remainingNew = newCount
    }

    mutating func append(_ line: String, lineNumber: Int) throws(DiffParseError) {
        if line.hasPrefix("\\") {
            guard !lines.isEmpty else { throw .unexpectedLine(line: lineNumber) }
            lines.append(DiffLine(kind: .noNewlineMarker, oldLine: nil, newLine: nil, text: String(line.dropFirst())))
            return
        }
        let text = String(line.dropFirst())
        switch line.first {
        case "+":
            guard remainingNew > 0 else { throw .unexpectedLine(line: lineNumber) }
            lines.append(DiffLine(kind: .addition, oldLine: nil, newLine: nextNew, text: text))
            nextNew += 1
            remainingNew -= 1
        case "-":
            guard remainingOld > 0 else { throw .unexpectedLine(line: lineNumber) }
            lines.append(DiffLine(kind: .deletion, oldLine: nextOld, newLine: nil, text: text))
            nextOld += 1
            remainingOld -= 1
        case " ", nil:
            guard remainingOld > 0, remainingNew > 0 else { throw .unexpectedLine(line: lineNumber) }
            lines.append(DiffLine(kind: .context, oldLine: nextOld, newLine: nextNew, text: text))
            nextOld += 1
            nextNew += 1
            remainingOld -= 1
            remainingNew -= 1
        default:
            throw .unexpectedLine(line: lineNumber)
        }
    }

    func build(endingBefore lineNumber: Int) throws(DiffParseError) -> DiffHunk {
        guard remainingOld == 0, remainingNew == 0 else { throw .truncatedHunk(line: lineNumber) }
        return DiffHunk(
            oldStart: oldStart,
            oldCount: oldCount,
            newStart: newStart,
            newCount: newCount,
            section: section,
            lines: lines
        )
    }
}

extension ChangedFile {
    /// The file's patch as hunks; `nil` when Origin sent no patch (binary or
    /// oversized), a failure when the patch doesn't parse.
    public var hunks: Result<[DiffHunk], DiffParseError>? {
        patch.map { patch in Result { () throws(DiffParseError) in try UnifiedDiff.parse(patch) } }
    }
}
