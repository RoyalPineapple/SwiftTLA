import DeliMenu
import SwiftTLATesting
import Testing

@Test func lastReuben() async throws {
    var failure: CheckReport?
    try await withKnownIssue {
        failure = try await #check(StaleDeli.self, configuration: .init(menu: [.reuben]))
    } matching: { issue in
        issue.comments.contains { $0.rawValue.hasPrefix("StaleDeli violated kitchen.neverOversold.") }
    }
    let bad = try #require(failure)
    #expect(bad.outcome == .violated("kitchen.neverOversold"))
    #expect(bad.claims["kitchen.neverOversold"] == .violated)
    print("BEGIN stale")
    for line in String(describing: bad).split(separator: "\n", omittingEmptySubsequences: false) { print(line) }
    print("END stale")
}
