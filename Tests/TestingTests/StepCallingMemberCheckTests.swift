@testable import CheckFixtures
@testable import SwiftTLATesting
import Testing

/// A process step that calls or reads an `@Owned` member runs in place on the model's struct. Until `#check` explores
/// through the composer, it must refuse such a model, at any depth, rather than report on steps it never ran.
@Suite("#check refuses a model whose process steps call an owned member")
struct StepCallingMemberCheckTests {
    @Test("The holder whose own step calls its member", arguments: ["desk", "office"])
    func refused(_ which: String) async throws {
        try await withKnownIssue {
            switch which {
            case "desk": _ = try await #check(StepDesk.self)
            default: _ = try await #check(StepOffice.self)
            }
        } matching: { issue in
            issue.error is CheckReportUnavailable
                || issue.comments.contains { $0.rawValue.contains("StepDesk.tick call or read an @Owned member") }
        }
    }
}
