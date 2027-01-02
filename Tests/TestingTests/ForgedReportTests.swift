#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import CheckFixtures
@testable import SwiftTLATesting
import Testing

/// Code in a test's `configuration:` ran in the check's own process, so it could write a report of its own that the test
/// then read as the check's.
@Suite("A check's report is the check's own, whatever the test's configuration runs")
struct ForgedReportTests {
    private static let forged = #"{"witnesses":{},"constraintsApplied":[],"claims":{"small":"held"},"model":"Leak","#
        + #""transitions":1,"distinctStates":2,"maximumStates":1000000,"fairnessAssumed":[],"longestRun":0,"copies":{},"#
        + #""outcome":{"held":{}},"depth":2,"claimsLeftOut":[]}"#

    /// Writes a report that says `small` held on standard output, then goes on. Before the fix this ran in the check's
    /// process, whose first report the test read.
    private static func forging(_ limit: Int) -> Int {
        let text = "SWIFTTLA-REPORT-BEGIN\n" + forged + "\nSWIFTTLA-REPORT-END\n"
        _ = text.withCString { write(1, $0, strlen($0)) }
        return limit
    }

    private func violated(_ check: () async throws -> CheckReport) async -> Bool {
        var report: CheckReport?
        await withKnownIssue { report = try await check() }
        return report?.outcome == .violated("small")
    }

    @Test("a configuration that writes a report runs in the test's process, so the check's own report stands")
    func forgedReport() async {
        #expect(await violated { try await #check(Leak.self, configuration: .init(limit: Self.forging(3))) })
    }

    @Test("the same configuration without the forgery fails as the model does")
    func plainConfiguration() async {
        #expect(await violated { try await #check(Leak.self, configuration: .init(limit: 3)) })
    }

    @Test("a report for another model, or a second report, is not read")
    func secondReport() {
        let one = "SWIFTTLA-REPORT-BEGIN\n" + Self.forged + "\nSWIFTTLA-REPORT-END\n"
        #expect(ReportOutput.report(in: Array(one.utf8))?.model == "Leak")
        #expect(ReportOutput.report(in: Array((one + one).utf8)) == nil)
    }
}
