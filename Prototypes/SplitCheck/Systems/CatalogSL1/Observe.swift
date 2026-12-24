import SwiftTLA
import SwiftTLATesting
import Testing

// Runs one check, whatever it finds, and prints a one-line summary for CATALOG-STATUS.md. The tests pin each
// verdict with `#expect` after the call.
func observe(_ label: String, _ check: () async throws -> SwiftTLATesting.CheckReport) async -> SwiftTLATesting.CheckReport? {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("catalog row: the verdict is pinned below", isIntermittent: true) {
        found = try await check()
    }
    guard let report = found else {
        print("SUMMARY \(label) no report")
        return nil
    }
    let claims = report.claims.keys.sorted().map { "\($0)=\(report.claims[$0]!.rawValue)" }.joined(separator: " ")
    let trace = report.trace.map { " trace=\($0.steps.count)" } ?? ""
    print("SUMMARY \(label) outcome=\(report.outcome) states=\(report.distinctStates.map(String.init) ?? "nil") "
        + "keys=\(report.exploredKeys.map(String.init) ?? "nil")\(trace) \(claims)")
    print("REPORT \(label)\n\(report)\nENDREPORT \(label)")
    return report
}
