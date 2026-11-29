import Foundation
import Testing

@testable import OriginKit

struct CheckSummaryTests {
    func run(_ outcome: CheckOutcome, _ id: String = UUID().uuidString) -> CheckRun {
        CheckRun(id: id, name: id, outcome: outcome, summary: nil, detailsURL: nil, completedAt: nil)
    }

    @Test func anyFailureFailsTheCommit() {
        let summary = CheckSummary([run(.success), run(.pending), run(.failure)])
        #expect(summary.overall == .failure)
        #expect((summary.total, summary.succeeded, summary.failed, summary.pending) == (3, 1, 1, 1))
    }

    @Test func unfinishedChecksKeepItPending() {
        #expect(CheckSummary([run(.success), run(.pending)]).overall == .pending)
    }

    @Test func neutralChecksDoNotBlockSuccess() {
        #expect(CheckSummary([run(.success), run(.neutral)]).overall == .success)
    }

    @Test func noChecksIsDistinctFromSuccess() {
        #expect(CheckSummary([]).overall == .noChecks)
    }
}

struct ProtobufTimestampTranscoderTests {
    let transcoder = ProtobufTimestampTranscoder()

    @Test(arguments: [
        ("2026-08-01T09:30:00Z", 1_785_576_600.0),
        ("2026-08-01T09:30:00.5Z", 1_785_576_600.5),
        ("2026-08-01T09:30:00.123Z", 1_785_576_600.123),
        ("2026-08-01T09:30:00.123456Z", 1_785_576_600.123),
        ("2026-08-01T09:30:00.123456789Z", 1_785_576_600.123),
    ])
    func decodesEveryProtobufPrecision(input: String, expected: TimeInterval) throws {
        #expect(abs(try transcoder.decode(input).timeIntervalSince1970 - expected) < 0.0005)
    }

    @Test func rejectsNonTimestamps() {
        #expect(throws: (any Error).self) { try transcoder.decode("yesterday") }
    }

    @Test func truncationOnlyTouchesTheFraction() {
        #expect(
            ProtobufTimestampTranscoder.truncatingToMilliseconds("2026-08-01T09:30:00.123456+02:00")
                == "2026-08-01T09:30:00.123+02:00"
        )
    }
}
