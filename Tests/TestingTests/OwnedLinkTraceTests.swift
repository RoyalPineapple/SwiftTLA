@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

struct OwnedLinkTraceTests {
    /// An owned member that holds a link: the checker finds the violation and explains it with a trace.
    @Test("A violation through an owned member that holds a link comes with its trace")
    func violationTrace() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(MiniDeli.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated firstInFirstOut") } }
        let report = try #require(finding)
        #expect(report.trace != nil, "\(report)")
    }
}
