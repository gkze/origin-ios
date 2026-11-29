import OriginKit
import Testing

struct UnifiedDiffTests {
    @Test func numbersLinesOnBothSides() throws {
        let patch = """
            @@ -10,3 +10,4 @@ func launch() {
             let a = 1
            -let b = 2
            +let b = 3
            +let c = 4
             return a
            \\ No newline at end of file
            """

        let hunks = try UnifiedDiff.parse(patch)

        let hunk = try #require(hunks.first)
        #expect(hunks.count == 1)
        #expect(hunk.section == "func launch() {")
        #expect(
            hunk.lines == [
                DiffLine(kind: .context, oldLine: 10, newLine: 10, text: "let a = 1"),
                DiffLine(kind: .deletion, oldLine: 11, newLine: nil, text: "let b = 2"),
                DiffLine(kind: .addition, oldLine: nil, newLine: 11, text: "let b = 3"),
                DiffLine(kind: .addition, oldLine: nil, newLine: 12, text: "let c = 4"),
                DiffLine(kind: .context, oldLine: 12, newLine: 13, text: "return a"),
                DiffLine(kind: .noNewlineMarker, oldLine: nil, newLine: nil, text: " No newline at end of file"),
            ]
        )
    }

    @Test func parsesMultipleHunksAndOmittedCounts() throws {
        let patch = "@@ -1 +1 @@\n-old\n+new\n@@ -20,0 +21,1 @@\n+added\n"

        let hunks = try UnifiedDiff.parse(patch)

        #expect(hunks.map(\.oldStart) == [1, 20])
        #expect(hunks.map(\.newCount) == [1, 1])
        #expect(hunks[1].lines == [DiffLine(kind: .addition, oldLine: nil, newLine: 21, text: "added")])
    }

    @Test func skipsGitFileHeaders() throws {
        let patch = "diff --git a/x b/x\nindex 1..2 100644\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b"
        #expect(try UnifiedDiff.parse(patch).count == 1)
    }

    @Test func treatsABareEmptyLineAsEmptyContext() throws {
        let hunks = try UnifiedDiff.parse("@@ -1,2 +1,2 @@\n\n-x\n+y")
        #expect(hunks.first?.lines.first == DiffLine(kind: .context, oldLine: 1, newLine: 1, text: ""))
    }

    @Test func reportsTruncatedHunks() {
        #expect(throws: DiffParseError.truncatedHunk(line: 3)) {
            try UnifiedDiff.parse("@@ -12,6 +12,9 @@\n import a\n")
        }
    }

    @Test func rejectsLinesBeyondTheDeclaredRange() {
        #expect(throws: DiffParseError.unexpectedLine(line: 3)) {
            try UnifiedDiff.parse("@@ -1 +1 @@\n a\n+b")
        }
    }

    @Test func rejectsMalformedHeaders() {
        #expect(throws: DiffParseError.invalidHunkHeader(line: 1)) {
            try UnifiedDiff.parse("@@ nonsense @@\n")
        }
    }

    @Test func emptyPatchHasNoHunks() throws {
        #expect(try UnifiedDiff.parse("").isEmpty)
    }
}
